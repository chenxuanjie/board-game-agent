import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/app_activity.dart';
import '../../../core/models/connectivity_status.dart';
import '../../assistant/services/ai_error_presenter.dart';
import '../../assistant/state/ai_config_provider.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/asset_source_config.dart';
import 'library_source_provider.dart';
import 'library_updates_provider.dart';
import 'library_resources_provider.dart';
import '../../games/state/catalog_provider.dart';

typedef ServiceConnectivityState = ({
  ConnectivityStatus status,
  Map<String, ConnectivityStatus> sources,
  bool refreshing,
});

final serviceConnectivityProvider =
    NotifierProvider<ServiceConnectivity, ServiceConnectivityState>(
      ServiceConnectivity.new,
    );

final class ServiceConnectivity extends Notifier<ServiceConnectivityState> {
  late LibrarySource _source;
  Future<void>? _assetStatusRefreshFuture;
  int _assetStatusGeneration = 0;
  Completer<void>? _assetStatusAbort;
  Future<void>? _serviceStatusRefreshFuture;
  final _assetSourceStatuses = <String, ConnectivityStatus>{};
  @override
  ServiceConnectivityState build() {
    _source = ref.watch(librarySourceProvider);
    _assetSourceStatuses.addEntries(
      _source.sources.map(
        (s) => MapEntry(s.id, ConnectivityStatus.unknown('未检测')),
      ),
    );
    ref.onDispose(cancel);
    return (
      status: ConnectivityStatus.unknown('未检测'),
      sources: Map.unmodifiable(_assetSourceStatuses),
      refreshing: false,
    );
  }

  List<AssetSourceConfig> get assetSourceConfigs => _source.sources;
  ConnectivityStatus get assetConnectivityStatus => state.status;
  Map<String, ConnectivityStatus> get assetSourceStatuses => state.sources;
  bool get isRefreshingServiceStatuses => state.refreshing;

  void report(ConnectivityStatus status) {
    state = (
      status: status,
      sources: Map.unmodifiable(_assetSourceStatuses),
      refreshing: _serviceStatusRefreshFuture != null,
    );
  }

  Future<void> initializeLibrary() async {
    final source = _source;
    bool current() => ref.mounted && identical(_source, source);
    try {
      if (source.remote.usesPublishedLibrary) {
        await ref.read(catalogProvider.notifier).retryGameCatalog();
      }
      if (!current()) return;
      await refreshAssetAccessStatus();
      if (!current()) return;
      final resources = ref.read(libraryResourcesProvider.notifier);
      await resources.refreshLibraryResources();
      if (current()) await resources.prefetchHomeImages();
    } catch (error) {
      debugPrint('[updates] initial library check failed: $error');
    }
  }

  void cancel() {
    _assetStatusGeneration++;
    final abort = _assetStatusAbort;
    if (abort != null && !abort.isCompleted) abort.complete();
    _assetStatusAbort = null;
    _assetStatusRefreshFuture = null;
    _assetSourceStatuses.clear();
    _serviceStatusRefreshFuture = null;
  }

  Future<void> refreshAssetAccessStatus() {
    final active = _assetStatusRefreshFuture;
    if (active != null) return active;
    final generation = ++_assetStatusGeneration;
    final abort = Completer<void>();
    _assetStatusAbort = abort;
    final future = Future<void>.microtask(
      () => _refreshAssetAccessStatus(generation, abort),
    );
    _assetStatusRefreshFuture = future;
    future
        .whenComplete(() {
          if (!abort.isCompleted) abort.complete();
          if (identical(_assetStatusRefreshFuture, future)) {
            _assetStatusRefreshFuture = null;
            _assetStatusAbort = null;
          }
        })
        .catchError((Object _) {});
    return future;
  }

  void _aggregateAssetAccessStatus() {
    final copy = ref.read(appCopyProvider);
    final states = _assetSourceStatuses.values.map((status) => status.state);
    final state = states.contains(ConnectivityState.success)
        ? ConnectivityState.success
        : states.contains(ConnectivityState.loading)
        ? ConnectivityState.loading
        : states.isEmpty || states.contains(ConnectivityState.unknown)
        ? ConnectivityState.unknown
        : ConnectivityState.failure;
    report(
      ConnectivityStatus(
        state: state,
        message: switch (state) {
          ConnectivityState.success => copy.localized(
            '资源可用',
            'Resources available',
          ),
          ConnectivityState.loading => copy.localized(
            '正在检测入口',
            'Checking entrances',
          ),
          ConnectivityState.failure => copy.localized(
            '资源暂不可用',
            'Resources unavailable',
          ),
          _ => copy.localized('尚未检测', 'Not checked'),
        },
        checkedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _refreshAssetAccessStatus(
    int generation,
    Completer<void> abort,
  ) async {
    final sources = _source.sources;
    bool current() => ref.mounted && generation == _assetStatusGeneration;
    if (!current()) return;
    _assetSourceStatuses
      ..clear()
      ..addEntries(
        sources.map(
          (source) => MapEntry(
            source.id,
            ConnectivityStatus(
              state: ConnectivityState.loading,
              message: '正在检测',
              checkedAt: DateTime.now(),
            ),
          ),
        ),
      );
    _aggregateAssetAccessStatus();

    var quickStarted = false;
    await Future.wait(
      sources.map((source) async {
        ConnectivityStatus status;
        int? checkedRevision;
        try {
          final result = await Future.any<ConnectivityStatus?>([
            _source.remote.checkAccess(
              source,
              abort: abort,
              onRevision: (value) => checkedRevision = value,
            ),
            abort.future.then<ConnectivityStatus?>((_) => null),
          ]);
          if (result == null) return;
          status = result;
        } catch (_) {
          status = ConnectivityStatus(
            state: ConnectivityState.failure,
            message: '地址暂时无法访问',
            checkedAt: DateTime.now(),
          );
        }
        if (!current()) return;
        _assetSourceStatuses[source.id] = status;
        // Availability changes immediately; slower entrances keep settling only
        // for the optional detail view and never downgrade a successful device.
        _aggregateAssetAccessStatus();

        if (!quickStarted &&
            status.state == ConnectivityState.success &&
            checkedRevision != null) {
          quickStarted = true;
          final updates = ref.read(libraryUpdatesProvider.notifier);
          unawaited(
            updates.initialFullPending
                ? updates.checkForLibraryUpdates(knownRevision: checkedRevision)
                : updates.checkForLibraryUpdatesQuick(
                    knownRevision: checkedRevision,
                  ),
          );
        }
      }),
    );
  }

  /// Refreshes every user-visible service status from its real endpoint.
  ///
  /// Model discovery validates the AI endpoint even before a model is chosen.
  /// When a model is selected, a small completion request is also issued so
  /// the status reflects the actual chat path rather than only `/models`.
  Future<void> refreshServiceStatuses() {
    final Future<void>? active = _serviceStatusRefreshFuture;
    if (active != null) {
      return active;
    }
    final Future<void> future = _refreshServiceStatuses();
    _serviceStatusRefreshFuture = future;
    report(state.status);
    future
        .whenComplete(() {
          if (identical(_serviceStatusRefreshFuture, future)) {
            _serviceStatusRefreshFuture = null;
            if (ref.mounted) report(state.status);
          }
        })
        .catchError((Object _) {});
    return future;
  }

  Future<void> _refreshServiceStatuses() async {
    final record = ref.read(libraryActivityProvider)();
    final source = _source;
    final ai = ref.read(aiConfigProvider.notifier);
    final copy = ref.read(appCopyProvider);
    bool current() => ref.mounted && identical(source, _source);
    try {
      await Future.wait<void>(<Future<void>>[
        ai.refreshAiServiceStatus(),
        refreshAssetAccessStatus(),
      ]);
      if (current()) {
        record(
          kind: AppActivityKind.serviceRefresh,
          title: copy.activityServiceRefreshTitle,
          message: copy.activityServiceRefreshMessage(
            ai.aiConnectivityStatus.message,
            state.status.message,
          ),
        );
      }
    } catch (error) {
      if (current()) {
        record(
          kind: AppActivityKind.serviceRefresh,
          title: copy.activityServiceRefreshFailedTitle,
          message: AiErrorPresentation.from(
            error,
            language: ref.read(appLanguageProvider),
          ).message,
        );
      }
      rethrow;
    }
  }
}
