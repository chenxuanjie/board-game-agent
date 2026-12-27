import '../../../core/models/app_activity.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../identity/state/service_connection_provider.dart';
import '../models/asset_source_config.dart';
import '../services/remote_asset_service.dart';

enum LibraryLoadState { idle, loading, success, empty, failure }

/// A transport and its in-memory caches belong to one public origin. Replacing
/// the origin closes all old requests, including ones still awaiting headers.
final remoteAssetServiceProvider = Provider<RemoteAssetService>((ref) {
  final origin = ref.watch(serviceConnectionProvider.select((s) => s?.origin));
  final service = RemoteAssetService(serviceOrigin: () => origin);
  ref.onDispose(service.dispose);
  return service;
});

final librarySourceProvider = Provider((ref) {
  final remote = ref.watch(remoteAssetServiceProvider);
  final origin =
      ref.watch(serviceConnectionProvider.select((s) => s?.origin)) ??
      remote.serviceOrigin;
  return LibrarySource(remote, origin);
});

final class LibrarySource {
  LibrarySource(this.remote, Uri? origin)
    : sources = List.unmodifiable([
        if (origin != null)
          AssetSourceConfig(
            id: 'application_service',
            name: '公开资料',
            address: origin.origin,
            testUrl: origin
                .resolve('/v1/apps/board_game_agent/catalog/revision')
                .toString(),
          ),
      ]);
  final RemoteAssetService remote;
  final List<AssetSourceConfig> sources;
}

/// Capture the recipient at request start. Public I/O never watches personal state.
typedef LibraryActivityRecorder =
    void Function({
      required AppActivityKind kind,
      required String title,
      required String message,
      String? targetKey,
    });
final libraryActivityProvider = Provider<LibraryActivityRecorder Function()>(
  (ref) =>
      () => ({required kind, required title, required message, targetKey}) {},
);
