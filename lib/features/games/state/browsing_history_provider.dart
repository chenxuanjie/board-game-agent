import '../../library/state/update_history.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../app/state/personal_projection.dart';
import '../../settings/services/preferences_service.dart';
import '../models/game_info.dart';
import '../models/search_history_record.dart';
import '../models/recent_game_record.dart';
import '../models/daily_recommendation_record.dart';
import '../services/daily_game_recommender.dart';
import 'catalog_provider.dart';
import 'favorites_provider.dart';

final searchHistoryProvider =
    NotifierProvider<SearchHistory, List<SearchHistoryRecord>>(
      SearchHistory.new,
    );
final recentGamesProvider =
    NotifierProvider<RecentGames, List<RecentGameRecord>>(RecentGames.new);
typedef DailySlate = ({String? day, List<DailyRecommendationRecord> history});
final dailyRecommendationsProvider =
    NotifierProvider<DailyRecommendations, DailySlate>(
      DailyRecommendations.new,
    );

abstract class _History<T> extends PersonalProjection<List<T>> {
  Future<void>? _tail;
  int _revision = 0;
  List<T> _committed = const [];
  @override
  List<T> initial() {
    _revision++;
    return _committed = List<T>.empty();
  }

  Future<List<T>> load(PreferencesService preferences);
  Future<void> save(PreferencesService preferences, List<T> items);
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
    final rows = await load(scope.preferences.forProjection(staged.add));
    final next = List<T>.unmodifiable(rows);
    return () {
      for (final publish in staged) {
        publish();
      }
      state = _committed = next;
    };
  }

  Future<bool> replace(Iterable<T> Function() items) async {
    if (!allowed) {
      final epoch = scope.epoch;
      if (!await coordinator.awaitMutationsAllowed(epoch) ||
          !ref.mounted ||
          scope.epoch != epoch ||
          !allowed) {
        return false;
      }
    }
    final revision = ++_revision;
    final next = List<T>.unmodifiable(items());
    final prefs = preferences;
    state = next;
    final result = (_tail ?? Future<void>.value()).then((_) async {
      try {
        await save(prefs, next);
        _committed = next;
        return true;
      } catch (_) {
        if (ref.mounted && revision == _revision) state = _committed;
        return false;
      }
    });
    _tail = result.then<void>((_) {});
    return result;
  }
}

final class SearchHistory extends _History<SearchHistoryRecord> {
  @override
  String get participantId => 'search-history';
  @override
  Future<List<SearchHistoryRecord>> load(PreferencesService preferences) =>
      preferences.loadSearchHistory();
  @override
  Future<void> save(
    PreferencesService preferences,
    List<SearchHistoryRecord> items,
  ) => preferences.saveSearchHistory(items);
  List<SearchHistoryRecord> get items => state;
  Future<bool> recordSearch(String value) {
    final query = value.trim();
    if (query.isEmpty) return Future.value(false);
    return replace(
      () => [
        SearchHistoryRecord(query: query, searchedAt: DateTime.now().toUtc()),
        ...state.where((r) => r.normalizedQuery != query.toLowerCase()),
      ].take(PreferencesService.recentSearchesLimit),
    );
  }

  Future<bool> removeSearch(String query) {
    final key = query.trim().toLowerCase();
    if (key.isEmpty) return Future.value(false);
    return replace(() => state.where((r) => r.normalizedQuery != key));
  }

  Future<bool> clearSearchHistory() => replace(() => const []);
}

final class RecentGames extends _History<RecentGameRecord> {
  @override
  String get participantId => 'recent-games';
  @override
  Future<List<RecentGameRecord>> load(PreferencesService preferences) =>
      preferences.loadRecentGames();
  @override
  Future<void> save(
    PreferencesService preferences,
    List<RecentGameRecord> items,
  ) => preferences.saveRecentGames(items);
  List<RecentGameRecord> get items => state;
  List<GameInfo> get recentlyViewedGames {
    final bySlug = {
      for (final g in ref.read(catalogSnapshotProvider))
        g.slug.trim().toLowerCase(): g,
    };
    return List.unmodifiable(
      state.map((r) => bySlug[r.normalizedGameSlug]).whereType<GameInfo>(),
    );
  }

  Future<bool> recordRecentlyViewed(GameInfo game) {
    unawaited(ref.read(updateHistoryProvider.notifier).viewed(game.id));
    final slug = game.slug.trim();
    if (slug.isEmpty) return Future.value(false);
    return replace(
      () => [
        RecentGameRecord(gameSlug: slug, viewedAt: DateTime.now().toUtc()),
        ...state.where((r) => r.normalizedGameSlug != slug.toLowerCase()),
      ].take(PreferencesService.recentGamesLimit),
    );
  }

  Future<bool> removeRecentlyViewed(GameInfo game) {
    final key = game.slug.trim().toLowerCase();
    if (key.isEmpty) return Future.value(false);
    return replace(() => state.where((r) => r.normalizedGameSlug != key));
  }

  Future<bool> clearRecentlyViewed() => replace(() => const []);
}

final class DailyRecommendations extends PersonalProjection<DailySlate> {
  @override
  String get participantId => 'daily-recommendations';
  Future<void>? _tail;
  bool _dirty = false;
  @override
  DailySlate initial() {
    _dirty = false;
    return (day: null, history: const []);
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    // Local daily slates are not part of a PowerSync table invalidation.
    if (ref.read(workspaceLifecycleProvider).isReloading) return () {};
    final next = await scope.preferences.loadDailyRecommendations();
    return () {
      if (!_dirty) {
        state = (
          day: null,
          history: List<DailyRecommendationRecord>.unmodifiable(next),
        );
      }
    };
  }

  @override
  Future<void> drainLocalWrites() async {
    await _tail;
    if (_dirty) await _save();
  }

  Future<void> _save() {
    final snapshot = state;
    final prefs = preferences;
    _dirty = true;
    final write = (_tail ?? Future<void>.value()).then((_) async {
      await prefs.saveDailyRecommendations(snapshot.history);
      if (ref.mounted && identical(state, snapshot)) _dirty = false;
    });
    _tail = write.catchError((Object _) {
      debugPrint('[recommendations] save failed');
    });
    return write;
  }

  /// Call on catalog publication, workspace activation, resume and local midnight.
  Future<void> generate({DateTime? now}) async {
    final epoch = scope.epoch;
    if (!allowed && !await coordinator.awaitMutationsAllowed(epoch)) return;
    if (!allowed || scope.epoch != epoch) return;
    final games = ref.read(catalogSnapshotProvider);
    if (games.isEmpty) return;
    final date = now ?? DateTime.now();
    final key = DailyGameRecommender.localDateKey(date);
    final before = state.history.where((r) => r.date == key).firstOrNull;
    final next = const DailyGameRecommender().update(
      now: date,
      games: games,
      history: state.history,
      favoriteSlugs: ref.read(favoritesProvider).keys.toSet(),
      recentlyViewed: ref.read(recentGamesProvider),
    );
    final current = next.where((r) => r.date == key).firstOrNull;
    if (current == null) return;
    if (listEquals(before?.gameIds, current.gameIds)) {
      if (state.day != key) state = (day: key, history: state.history);
      return;
    }
    state = (
      day: key,
      history: List<DailyRecommendationRecord>.unmodifiable(next),
    );
    _save();
    await _tail;
  }
}

final dailyRecommendedGamesProvider = Provider((ref) {
  if (ref.watch(workspaceIdentityUnavailableProvider)) {
    return const <GameInfo>[];
  }
  final games = ref.watch(catalogSnapshotProvider);
  final records = ref.watch(dailyRecommendationsProvider);
  final current = records.history
      .where((r) => r.date == records.day)
      .firstOrNull;
  if (current == null) return const <GameInfo>[];
  final byId = {for (final game in games) game.id: game};
  return List<GameInfo>.unmodifiable(
    current.gameIds.map((id) => byId[id]).whereType<GameInfo>(),
  );
});
