import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../library/state/library_source_provider.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/game_info.dart';
import '../services/game_manifest_service.dart';

final gameManifestServiceProvider = Provider((ref) => GameManifestService());

typedef CatalogState = ({
  List<GameInfo> games,
  LibraryLoadState phase,
  int revision,
  int? publishedRevision,
  bool failed,
  bool dismissed,
});

final catalogProvider = NotifierProvider<Catalog, CatalogState>(Catalog.new);
final catalogSnapshotProvider = Provider(
  (ref) => ref.watch(catalogProvider.select((s) => s.games)),
);
final selectedGameIdProvider = NotifierProvider<SelectedGameId, String>(
  SelectedGameId.new,
);
final selectedGameProvider = Provider((ref) {
  final games = ref.watch(catalogSnapshotProvider);
  if (games.isEmpty) return GameInfo.empty();
  final selected = ref.watch(selectedGameIdProvider);
  return games.firstWhere(
    (game) => game.id == selected,
    orElse: () => games.first,
  );
});

final class SelectedGameId extends Notifier<String> {
  @override
  String build() {
    ref.watch(librarySourceProvider);
    return 'puerto-rico';
  }

  void select(String id) => state = id;

  void selectForBrowsing(String id) {
    if (!ref.read(workspaceIdentityUnavailableProvider)) select(id);
  }
}

/// Reconcile dependent conversation metadata only after a successful reload.
final catalogReloadedProvider = Provider<Future<void> Function() Function()>(
  (ref) =>
      () => () async {},
);

/// Independent of account transitions. Never replace a known-good list on failure.
final class Catalog extends Notifier<CatalogState> {
  int _generation = 0;
  Completer<void>? _abort;
  Timer? _timer;
  Future<bool>? _pending;
  (String, int?)? _key;

  @override
  CatalogState build() {
    ref.watch(librarySourceProvider);
    ref.onDispose(cancel);
    return (
      games: const [],
      phase: LibraryLoadState.idle,
      revision: _generation,
      publishedRevision: null,
      failed: false,
      dismissed: false,
    );
  }

  void cancel() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
    _abort = null;
    _pending = null;
  }

  LibraryLoadState get gameCatalogLoadState => state.phase;
  int get gameCatalogRequestRevision => state.revision;
  bool get gameCatalogFailed => state.failed;
  bool get showGameCatalogNotice => state.failed && !state.dismissed;
  String get gameCatalogFailureMessage {
    final copy = ref.read(appCopyProvider);
    return state.games.isNotEmpty
        ? copy.localized('暂时无法刷新桌游资料。', 'Could not refresh game data.')
        : copy.localized('桌游资料暂时无法加载。', 'Game data is unavailable.');
  }

  void dismissGameCatalogNotice() {
    state = (
      games: state.games,
      phase: state.phase,
      revision: state.revision,
      publishedRevision: state.publishedRevision,
      failed: state.failed,
      dismissed: true,
    );
  }

  Future<void> retryGameCatalog() async {
    try {
      await reloadGames();
    } catch (_) {
      // Retry buttons and background callers consume failure through state.
    }
  }

  Future<void> restore() async {
    final source = ref.read(librarySourceProvider);
    final generation = _generation;
    await source.remote.restoreCatalog();
    if (!ref.mounted || generation != _generation) return;
    // A cold remote fetch must not block startup.
    if (source.remote.usesPublishedLibrary && source.remote.catalog == null) {
      return;
    }
    try {
      await _load();
    } catch (_) {
      // Preserve the failure for an explicit retry after startup.
    }
  }

  Future<void> reloadGames() async {
    final reconcile = ref.read(catalogReloadedProvider)();
    if (await _load() && ref.mounted) await reconcile();
  }

  Future<bool> _load() {
    final language = ref.read(appLanguageProvider);
    final source = ref.read(librarySourceProvider);
    final key = (language.name, source.remote.catalog?.revision);
    if (_pending != null && _key == key) return _pending!;
    cancel();
    final manifests = ref.read(gameManifestServiceProvider);
    final generation = _generation;
    final abort = _abort = Completer<void>();
    _key = key;
    bool current() =>
        ref.mounted &&
        generation == _generation &&
        language == ref.read(appLanguageProvider);
    final future = Future<bool>.microtask(() async {
      if (!current()) return false;
      final deadline = Completer<List<GameInfo>>();
      final timer = _timer = source.remote.usesPublishedLibrary
          ? Timer(const Duration(seconds: 65), () {
              deadline.completeError(
                TimeoutException('Catalog loading timed out'),
              );
            })
          : null;
      try {
        final games = await Future.any([
          manifests
              .loadEnabledGames(
                remoteAssetService: source.remote,
                sources: source.sources,
                preferRemote: false,
              )
              .then(
                (items) => List<GameInfo>.unmodifiable(
                  items.map((item) => item.toGameInfo(language)),
                ),
              ),
          deadline.future,
          abort.future.then<List<GameInfo>>(
            (_) => throw StateError('Catalog request cancelled'),
          ),
        ]);
        if (!current()) return false;
        state = (
          games: games,
          phase: games.isEmpty
              ? LibraryLoadState.empty
              : LibraryLoadState.success,
          revision: generation,
          publishedRevision: source.remote.catalog?.revision,
          failed: false,
          dismissed: false,
        );
        final id = ref.read(selectedGameIdProvider);
        if (games.isNotEmpty && !games.any((game) => game.id == id)) {
          ref.read(selectedGameIdProvider.notifier).select(games.first.id);
        }
        return true;
      } catch (error) {
        if (!current()) return false;
        state = (
          games: state.games,
          phase: LibraryLoadState.failure,
          revision: generation,
          publishedRevision: state.publishedRevision,
          failed: true,
          dismissed: state.dismissed,
        );
        debugPrint('[catalog] load failed (${error.runtimeType})');
        rethrow;
      } finally {
        timer?.cancel();
        if (identical(_abort, abort)) {
          _abort = null;
          _timer = null;
        }
      }
    });
    _pending = future;
    future.whenComplete(() {
      if (identical(_pending, future)) _pending = null;
    }).ignore();
    state = (
      games: state.games,
      phase: LibraryLoadState.loading,
      revision: generation,
      publishedRevision: state.publishedRevision,
      failed: state.failed,
      dismissed: false,
    );
    return future;
  }
}
