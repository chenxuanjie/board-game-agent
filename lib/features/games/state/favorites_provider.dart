import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../app/state/personal_projection.dart';
import '../models/game_info.dart';
import '../services/personal_game_recommender.dart';
import '../models/favorite_game_record.dart';
import 'catalog_snapshot_provider.dart';

final favoritesProvider = NotifierProvider<Favorites, Map<String, DateTime>>(
  Favorites.new,
);
final personalizedRecommendationsProvider = Provider((ref) {
  if (ref.watch(workspaceIdentityUnavailableProvider)) {
    return const <GameInfo>[];
  }
  final games = ref.watch(catalogSnapshotProvider);
  final favorites = ref.watch(favoritesProvider);
  return List<GameInfo>.unmodifiable(
    const PersonalGameRecommender().recommend(
      catalog: games,
      favoriteSlugs: favorites.keys.toSet(),
    ),
  );
});

final class Favorites extends PersonalProjection<Map<String, DateTime>> {
  @override
  String get participantId => 'favorites';
  bool requireAccount = false;
  bool loaded = false;
  Set<String> committed = const {};
  VoidCallback? onCommitted;
  Future<void>? _tail;
  @override
  Map<String, DateTime> initial() {
    loaded = false;
    committed = const {};
    return const {};
  }

  bool get _visible => !requireAccount || scope.isSignedIn;
  int get favoriteCount => _visible ? state.length : 0;
  bool isFavorite(GameInfo game) =>
      _visible && state.containsKey(game.slug.trim());
  List<GameInfo> get favoriteGames {
    final result = ref.read(catalogSnapshotProvider).where(isFavorite).toList()
      ..sort((a, b) => state[b.slug.trim()]!.compareTo(state[a.slug.trim()]!));
    return List.unmodifiable(result);
  }

  @override
  Future<void> drainLocalWrites() async {
    await _tail;
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final staged = <VoidCallback>[];
    final rows = await scope.preferences
        .forProjection(staged.add)
        .loadFavoriteGames();
    final next = Map<String, DateTime>.unmodifiable({
      for (final r in rows) r.gameSlug: r.createdAt,
    });
    return () {
      for (final commit in staged) {
        commit();
      }
      committed = Set.unmodifiable(next.keys);
      loaded = true;
      state = next;
    };
  }

  Future<bool> _enqueue(Future<bool> Function() action) {
    final next = (_tail ?? Future<void>.value()).then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<bool> ensureLoaded() => _enqueue(() async {
    if (!loaded) await restore();
    return loaded;
  });
  Future<bool> toggleFavorite(GameInfo game) => _changeFavorite(game);

  Future<bool> setFavorite(
    GameInfo game,
    bool selected, {
    required bool Function() stillAllowed,
  }) => _changeFavorite(game, desired: selected, stillAllowed: stillAllowed);

  Future<bool> _changeFavorite(
    GameInfo game, {
    bool? desired,
    bool Function()? stillAllowed,
  }) async {
    if (!_visible) return false;
    final epoch = scope.epoch;
    if (coordinator.reloadWork != null) desired ??= !isFavorite(game);
    if (!allowed && !await coordinator.awaitMutationsAllowed(epoch)) {
      return false;
    }
    if (!allowed || epoch != scope.epoch) return false;
    return _enqueue(() async {
      final slug = game.slug.trim();
      if (slug.isEmpty) return false;
      if (!loaded) await restore();
      if (!loaded ||
          !ref.mounted ||
          epoch != scope.epoch ||
          !_visible ||
          (stillAllowed != null && !stillAllowed())) {
        return false;
      }
      final current = state.containsKey(slug);
      final selected = desired ?? !current;
      if (stillAllowed != null && selected == current) return true;
      final previous = state;
      final next = Map.of(previous);
      if (selected) {
        next[slug] = DateTime.now().toUtc();
      } else {
        next.remove(slug);
      }
      state = Map.unmodifiable(next);
      try {
        await preferences.saveFavoriteGames(
          next.entries.map(
            (entry) =>
                FavoriteGameRecord(gameSlug: entry.key, createdAt: entry.value),
          ),
        );
      } catch (_) {
        if (ref.mounted && scope.epoch == epoch) state = previous;
        return false;
      }
      if (ref.mounted && scope.epoch == epoch) {
        committed = Set.unmodifiable(next.keys);
        onCommitted?.call();
      }
      return true;
    });
  }
}
