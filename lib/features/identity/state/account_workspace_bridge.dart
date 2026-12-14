import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import 'package:app_client/app_client.dart';
import '../services/board_personal_store.dart';
import '../../assistant/services/conversation_store.dart';
import '../../settings/services/preferences_service.dart';
import '../../games/state/browsing_history_provider.dart';
import '../../games/state/rankings_provider.dart';
import '../../games/services/service_game_statistics.dart';
import '../../games/models/game_vote_record.dart';
import '../../community/state/game_comments_provider.dart';
import '../../community/state/public_sync_provider.dart';
import 'auth_session_provider.dart';
import 'user_profile_provider.dart';
import 'personal_sync_provider.dart';
import 'service_connection_provider.dart';

/// Narrow ports to the catalog and assistant domains until phases 3 and 4.
typedef WorkspacePorts = ({
  PreferencesService preferences,
  ConversationStore conversations,
  Future<void> Function(ActiveAccountScope) activate,
  VoidCallback changed,
  void Function(Uri) selectOrigin,
  Future<void> Function(int?) refreshLibrary,
  void Function(String?) accountChanged,
});
final workspacePortsProvider = Provider<WorkspacePorts?>((ref) => null);
final workspaceTransitionProvider = Provider((ref) => WorkspaceTransition(ref));

final class WorkspaceTransition {
  WorkspaceTransition(this.ref);
  final Ref ref;
  Future<void> switchIdentityScope(
    String? scopeKey, {
    String? userId,
    bool Function()? isCurrent,
    BoardPersonalStore? personalStore,
    Future<BoardPersonalStore> Function()? openStore,
    String? datasetId,
  }) async {
    PreferencesService.validateIdentityUserId(scopeKey);
    final workspace = ref.read(workspaceLifecycleProvider.notifier);
    final previous = ref.read(workspaceLifecycleProvider);
    final ports = ref.read(workspacePortsProvider);
    final initial = ref.read(initialAccountScopeProvider);
    if (previous.isReady &&
        openStore == null &&
        scopeKey == previous.scope.scopeKey &&
        identical(personalStore, previous.scope.personalStore)) {
      return;
    }
    try {
      await workspace.switchScope(
        targetUserId: userId ?? scopeKey,
        targetScopeKey: scopeKey,
        targetDatasetId: datasetId ?? personalStore?.datasetId,
        openNextScope: (epoch) async {
          final store = openStore == null ? personalStore : await openStore();
          try {
            return ActiveAccountScope(
              epoch: epoch,
              userId: userId ?? scopeKey,
              scopeKey: scopeKey,
              preferences: (ports?.preferences ?? initial.preferences)
                  .forIdentityScope(scopeKey, store: store),
              conversationStore:
                  (ports?.conversations ?? initial.conversationStore)
                      .forIdentityScope(scopeKey, store: store),
              personalStore: store,
            );
          } catch (_) {
            if (!identical(store, previous.scope.personalStore)) {
              await store?.close();
            }
            rethrow;
          }
        },
        isCurrent: isCurrent,
        activateScope: (scope) async {
          await ports?.activate(scope);
          if (ref.mounted &&
              ref.read(activeAccountScopeProvider) == scope &&
              ref.read(workspaceLifecycleProvider).isSwitching) {
            await ref
                .read(userProfileProvider.notifier)
                .restore(required: true);
          }
        },
      );
    } finally {
      ports?.changed();
    }

    if (ref.mounted && ref.read(workspaceLifecycleProvider).isReady) {
      await ref.read(dailyRecommendationsProvider.notifier).generate();
    }
  }
}

final class AccountWorkspaceBridge {
  AccountWorkspaceBridge(
    this.providers,
    this.changed,
    this._personalStoreFactory,
    this._switchScope,
  ) {
    rankings.configureAccountReactions(requireAccount: true);
  }
  final ProviderContainer providers;
  final VoidCallback changed;
  final Future<BoardPersonalStore> Function(String, String)
  _personalStoreFactory;
  final Future<void> Function(String?)? _switchScope;
  ProviderSubscription<bool>? _resumeSwitch;
  bool _disposed = false, _scopeChanging = false;
  String? _scopeError, _requestedScope, _appliedScope, _requestedDataset;
  final _scopeGeneration = WorkspaceGeneration();
  Future<void> _scopeQueue = Future.value();
  Future<void> get pending => _scopeQueue;
  bool get changing => _scopeChanging;
  bool get dataScopeReady => !_scopeChanging && _scopeError == null;
  String? get error => _scopeError;
  String get displayName => dataScopeReady && profile.nickname.isNotEmpty
      ? profile.nickname
      : auth.user?.displayName ?? '账号';
  late final auth = providers.read(authSessionProvider.notifier);
  UserProfile get profile => providers.read(userProfileProvider.notifier);
  Rankings get rankings => providers.read(rankingsProvider);
  PersonalSync get personalSync =>
      providers.read(personalSyncProvider.notifier);
  late final publicSync = providers.read(publicSyncProvider.notifier);
  late final commentController = providers.read(
    commentsControllerProvider.notifier,
  );
  String? get currentAccountScope => auth.snapshot.scopeKey;
  BoardPersonalStore? get _personalStore =>
      providers.read(activeAccountScopeProvider).personalStore;
  AppJsonClient? client;
  final _statisticsReaders = <String, ServiceGameStatistics>{};
  void retry() => _queueScope(_requestedScope);
  void reconcile({bool initial = false}) {
    if (_disposed || client == null) return;
    final target = currentAccountScope;
    final dataset = target == null ? null : auth.snapshot.datasetId;
    final differentDataset =
        target != null &&
        dataset != null &&
        dataset != _personalStore?.datasetId;
    if (target != _requestedScope ||
        dataset != _requestedDataset ||
        !_scopeChanging &&
            (target != _appliedScope ||
                differentDataset ||
                initial && commentController.service == null)) {
      _requestedScope = target;
      _requestedDataset = dataset;
      _queueScope(target);
    }
  }

  void _queueScope(String? target) {
    final generation = _scopeGeneration.advance();

    _scopeChanging = true;
    _scopeError = null;

    rankings.configureAccountReactions(requireAccount: true);
    final config = providers.read(serviceConnectionProvider);
    final selectedUser = auth.user;
    final hasToken = auth.hasServiceToken;
    final requestedDataset = auth.snapshot.datasetId;
    _scopeQueue = _scopeQueue.catchError((Object _) {}).then((_) async {
      if (_disposed || !_scopeGeneration.isCurrent(generation)) return;
      try {
        if (_deferForUpdate()) return;
        _statisticsReaders.clear();
        await personalSync.stop();
        final client = this.client;
        String? dataset;
        Future<String>? access() => hasToken && selectedUser != null
            ? auth.accessToken(expectedUser: selectedUser.id)
            : null;
        if (target != null &&
            hasToken &&
            selectedUser != null &&
            client != null) {
          dataset = requestedDataset;
          if (dataset == null) {
            final result = await client.request(
              '/v1/datasets',
              get: true,
              token: await access(),
            );
            dataset =
                ((result['datasets'] as List).single as Map)['id'] as String;
          }
        }
        if (_disposed ||
            !_scopeGeneration.isCurrent(generation) ||
            _deferForUpdate()) {
          return;
        }
        if (_switchScope != null) {
          await commentController.drainLocalWrites();
          await _switchScope(target);
        } else {
          final datasetId = dataset;
          await providers
              .read(workspaceTransitionProvider)
              .switchIdentityScope(
                target,
                userId: selectedUser?.id,
                datasetId: datasetId,
                isCurrent: () =>
                    !_disposed && _scopeGeneration.isCurrent(generation),
                openStore: datasetId == null
                    ? null
                    : () => _personalStoreFactory(target!, datasetId),
              );
        }
        if (_disposed || !_scopeGeneration.isCurrent(generation)) return;
        _appliedScope = target;
        _scopeChanging = false;
        if (_switchScope == null) {
          providers.read(workspacePortsProvider)?.accountChanged(target);
        }
        bool active() =>
            !_disposed &&
            _scopeGeneration.isCurrent(generation) &&
            currentAccountScope == target &&
            !_scopeChanging;
        final token = target != null && hasToken && selectedUser != null
            ? () => auth.accessToken(expectedUser: selectedUser.id)
            : null;
        if (client != null && config != null) {
          final scope = target ?? 'public-${config.environmentId}';
          commentController.bind(
            client: client,
            scope: scope,
            userId: selectedUser?.id,
            token: token,
            active: active,
            displayName: () => displayName,
          );
          for (final namespace in [
            GameVoteBallot.favoritesNamespace,
            GameVoteBallot.campaign,
          ]) {
            _statisticsReaders[namespace] = ServiceGameStatistics(
              client: client,
              scope: scope,
              namespace: namespace,
              token: token,
              store: _personalStore,
              active: active,
              target: () => namespace == GameVoteBallot.favoritesNamespace
                  ? rankings.favoriteStatistics
                  : rankings.gameVotes,
            );
          }
          rankings.configureAccountReactions(
            scope: scope,
            error: () => publicSync.error,
            publicationError: () => personalSync.error,
            recoverRealtime: publicSync.retry,
            provider: (namespace) => _statisticsReaders[namespace]!,
          );
        }

        if (_personalStore != null &&
            token != null &&
            selectedUser != null &&
            client != null) {
          personalSync.start(
            client: client,
            token: token,
            userId: selectedUser.id,
            active: active,
          );
        }
      } catch (_) {
        if (!_disposed && _scopeGeneration.isCurrent(generation)) {
          _scopeError = '账号数据切换未完成，请重试';
        }
      }
      if (!_disposed) changed();
    });
  }

  bool _deferForUpdate() {
    if (!providers.read(workspaceLifecycleProvider).isPreparingUpdate) {
      return false;
    }
    _resumeSwitch ??= providers.listen(
      workspaceLifecycleProvider.select((s) => s.isPreparingUpdate),
      (_, locked) {
        if (locked) return;
        _resumeSwitch?.close();
        _resumeSwitch = null;
        if (!_disposed) _queueScope(_requestedScope);
      },
    );
    return true;
  }

  Future<void> refreshStatistics() async {
    final generation = _scopeGeneration.current;
    if (!dataScopeReady) throw StateError('Account changing');
    try {
      await Future.wait(
        _statisticsReaders.values.map((reader) => reader.synchronize()),
      );
    } catch (_) {
      if (!_disposed && _scopeGeneration.isCurrent(generation)) {
        rankings.favoriteStatistics.markPublicFailure();
        rankings.gameVotes.markPublicFailure();
      }
      rethrow;
    }
    if (_disposed || !_scopeGeneration.isCurrent(generation)) {
      throw StateError('Account changed');
    }
  }

  Future<void> disconnect({required bool dispose}) async {
    _disposed = dispose;
    _resumeSwitch?.close();
    _resumeSwitch = null;
    _scopeGeneration.advance();
    final old = client;
    client = null;
    try {
      await Future.wait([
        personalSync.stop(),
        commentController.disconnect(),
        publicSync.stop(),
        _scopeQueue,
      ]);
    } finally {
      old?.close();
      _statisticsReaders.clear();
    }
  }
}
