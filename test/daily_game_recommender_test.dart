import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/games/state/browsing_history_provider.dart';
import 'package:board_game_agent/features/games/state/catalog_provider.dart';
import 'package:board_game_agent/features/games/state/favorites_provider.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'support/riverpod_test_harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:board_game_agent/features/games/models/daily_recommendation_record.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/games/services/daily_game_recommender.dart';

void main() {
  const recommender = DailyGameRecommender();
  test(
    'reading either slate never writes and explicit generation runs once per local day',
    () async {
      final prefs = _SlateStore();
      final initialScope = initialAccountScopeProvider.overrideWithValue(
        ActiveAccountScope.guest(
          preferences: prefs,
          conversationStore: const ConversationStore(),
        ),
      );
      final container = createTestProviderContainer(
        overrides: [
          catalogSnapshotProvider.overrideWithValue(const []),
          initialScope,
        ],
      );
      final daily = container.read(dailyRecommendationsProvider.notifier);
      void replace(List<GameInfo> games) => container.updateOverrides([
        catalogSnapshotProvider.overrideWithValue(games),
        initialScope,
      ]);
      final today = DateTime(2026, 12, 14);
      await daily.generate(now: today);
      expect(prefs.writes, 0);
      replace(List.generate(12, _game));
      expect(container.read(dailyRecommendedGamesProvider), isEmpty);
      expect(prefs.writes, 0);
      await daily.generate(now: today);
      final slate = container.read(dailyRecommendedGamesProvider);
      expect(slate, hasLength(6));
      for (var i = 0; i < 20; i++) {
        expect(container.read(dailyRecommendedGamesProvider), same(slate));
        container.read(personalizedRecommendationsProvider);
      }
      await daily.generate(now: today.add(const Duration(hours: 18)));
      await daily.drainLocalWrites();
      expect(prefs.writes, 1);
      await daily.generate(now: DateTime(2026, 12, 15));
      expect(prefs.writes, 2);
      expect(
        container.read(dailyRecommendedGamesProvider).where(slate.contains),
        isEmpty,
      );
      replace([]);
      expect(container.read(dailyRecommendedGamesProvider), isEmpty);
      await daily.generate(now: DateTime(2026, 12, 16));
      expect(prefs.writes, 2);
    },
  );
  test(
    'recommendations hide the old scope during a switch and after failure',
    () async {
      final container = createTestProviderContainer(
        overrides: [
          catalogSnapshotProvider.overrideWithValue(List.generate(12, _game)),
          initialAccountScopeProvider.overrideWithValue(
            ActiveAccountScope.guest(
              preferences: _SlateStore(),
              conversationStore: const ConversationStore(),
            ),
          ),
        ],
      );

      await container.read(dailyRecommendationsProvider.notifier).generate();
      expect(container.read(dailyRecommendedGamesProvider), isNotEmpty);
      expect(container.read(personalizedRecommendationsProvider), isNotEmpty);
      final switching = container
          .read(workspaceLifecycleProvider.notifier)
          .switchScope(
            targetUserId: 'next',
            targetScopeKey: 'next',
            openNextScope: (_) async => throw StateError('unavailable'),
          );
      expect(container.read(dailyRecommendedGamesProvider), isEmpty);
      expect(container.read(personalizedRecommendationsProvider), isEmpty);
      await expectLater(switching, throwsStateError);
      expect(container.read(workspaceLifecycleProvider).hasFailure, isTrue);
      expect(container.read(dailyRecommendedGamesProvider), isEmpty);
      expect(container.read(personalizedRecommendationsProvider), isEmpty);
    },
  );

  test(
    'failed daily writes block installation until the same snapshot is durable',
    () async {
      final prefs = _SlateStore()..fail = true;
      final container = createTestProviderContainer(
        overrides: [
          catalogSnapshotProvider.overrideWithValue(List.generate(8, _game)),
          initialAccountScopeProvider.overrideWithValue(
            ActiveAccountScope.guest(
              preferences: prefs,
              conversationStore: const ConversationStore(),
            ),
          ),
        ],
      );

      await container.read(dailyRecommendationsProvider.notifier).generate();
      final workspace = container.read(workspaceLifecycleProvider.notifier);
      await expectLater(workspace.prepareForAppUpdate(), throwsStateError);
      prefs.fail = false;
      final release = await workspace.prepareForAppUpdate();
      release();
      expect(prefs.writes, 3);
      expect(container.read(workspaceLifecycleProvider).isReady, isTrue);
    },
  );

  test('30 games rotate without repeats across five consecutive days', () {
    final games = List<GameInfo>.generate(30, _game);
    var history = <DailyRecommendationRecord>[];
    final shown = <String>{};
    for (var day = 0; day < 5; day++) {
      final date = DateTime(2026, 9, 23 + day);
      history = recommender.update(
        now: date,
        games: games,
        history: history,
        favoriteSlugs: const <String>{},
        recentlyViewed: const [],
      );
      final slate = history.first.gameIds;
      expect(slate, hasLength(6));
      expect(slate.toSet(), hasLength(6));
      expect(slate.where(shown.contains), isEmpty);
      shown.addAll(slate);
    }
    expect(shown, hasLength(30));
  });

  test('same day remains stable when inputs change', () {
    final games = List<GameInfo>.generate(12, _game);
    final date = DateTime(2026, 9, 23);
    final first = recommender.update(
      now: date,
      games: games,
      history: const [],
      favoriteSlugs: const <String>{},
      recentlyViewed: const [],
    );
    final second = recommender.update(
      now: date.add(const Duration(hours: 8)),
      games: games.reversed.toList(),
      history: first,
      favoriteSlugs: {'game-11'},
      recentlyViewed: const [],
    );
    expect(second.first.gameIds, first.first.gameIds);
  });

  test('small catalogs show each game once and missing games are replaced', () {
    final games = List<GameInfo>.generate(8, _game);
    final date = DateTime(2026, 9, 23);
    final first = recommender.update(
      now: date,
      games: games,
      history: const [],
      favoriteSlugs: const <String>{},
      recentlyViewed: const [],
    );
    final removedId = first.first.gameIds.first;
    final changedCatalog = games.where((game) => game.id != removedId).toList();
    final updated = recommender.update(
      now: date,
      games: changedCatalog,
      history: first,
      favoriteSlugs: const <String>{},
      recentlyViewed: const [],
    );
    expect(updated.first.gameIds, hasLength(6));
    expect(updated.first.gameIds, isNot(contains(removedId)));

    final tiny = recommender.update(
      now: date,
      games: games.take(3).toList(),
      history: const [],
      favoriteSlugs: const <String>{},
      recentlyViewed: const [],
    );
    expect(tiny.first.gameIds.toSet(), {'game-0', 'game-1', 'game-2'});
  });
}

GameInfo _game(int index) => GameInfo(
  id: 'game-$index',
  slug: 'game-$index',
  title: 'Game $index',
  subtitle: 'Game $index',
  coverAssetPath: '',
  bannerAssetPath: '',
  cardAccent: 0,
  score: '8.0',
  scoreCountLabel: '',
  releaseYear: '',
  categoryLine: 'Category ${index % 5}',
  learningDifficulty: '',
  perPlayerTime: '',
  setupTime: '',
  languageRequirement: '',
  supportedPlayers: const [],
  recommendedPlayer: 0,
  rankBadges: const [],
  rulebookAssetPath: '',
  faqAssetPath: '',
  heroTagline: '',
  assistantIntro: '',
  summary: '',
  mentorPitch: '',
  playTime: '',
  playerCount: '',
  complexity: '',
  roundFlow: const [],
  assistantSkills: const [],
  quickPrompts: const [],
);

class _SlateStore extends PreferencesService {
  int writes = 0;
  bool fail = false;
  @override
  Future<void> saveDailyRecommendations(
    List<DailyRecommendationRecord> records,
  ) async {
    writes++;
    if (fail) throw StateError('disk full');
  }
}
