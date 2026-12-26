import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:board_game_agent/features/games/models/recent_game_record.dart';
import 'package:board_game_agent/features/games/models/daily_recommendation_record.dart';
import 'package:board_game_agent/features/games/models/search_history_record.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';

void main() {
  test(
    'gallery selections merge concurrent games and isolate account reloads',
    () async {
      SharedPreferences.setMockInitialValues({});
      final a = PreferencesService(identityUserId: 'a');
      final b = PreferencesService(identityUserId: 'b');
      await Future.wait([
        a.saveGameGallerySelection('tulip_bubble', 'images/third.jpg'),
        a.saveGameGallerySelection('durian', 'images/second.jpg'),
        a.saveGameGallerySelection('tulip_bubble', 'images/fourth.jpg'),
        b.saveGameGallerySelection('tulip_bubble', 'images/first.jpg'),
      ]);
      expect(
        await PreferencesService(
          identityUserId: 'a',
        ).loadGameGallerySelections(),
        {'tulip_bubble': 'images/fourth.jpg', 'durian': 'images/second.jpg'},
      );
      expect(await b.loadGameGallerySelections(), {
        'tulip_bubble': 'images/first.jpg',
      });
      expect(await PreferencesService().loadGameGallerySelections(), isEmpty);
    },
  );
  test('invalid gallery storage falls back without blocking startup', () async {
    SharedPreferences.setMockInitialValues({
      'game_gallery_selections_v1': 'broken json',
    });
    expect(await PreferencesService().loadGameGallerySelections(), isEmpty);
  });
  test('daily recommendation slate survives a preferences reload', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final service = PreferencesService();
    const slate = DailyRecommendationRecord(
      date: '2026-09-23',
      gameIds: <String>['game-1', 'game-2'],
    );
    await service.saveDailyRecommendations(const <DailyRecommendationRecord>[
      slate,
    ]);

    final loaded = await PreferencesService().loadDailyRecommendations();
    expect(loaded.single.toMap(), slate.toMap());
  });

  test('recent searches are normalized, deduplicated, and capped', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'recent_searches_v1': <String>[
        ' 卡坦岛 ',
        '阿瓦隆',
        '卡坦岛',
        '',
        '璀璨宝石',
        '花砖物语',
        '波多黎各',
        '卡卡颂',
        '卡坦岛扩展',
        '诡镇奇谈',
      ],
    });

    final service = PreferencesService();
    expect(await service.loadRecentSearches(), <String>[
      '卡坦岛',
      '阿瓦隆',
      '璀璨宝石',
      '花砖物语',
      '波多黎各',
      '卡卡颂',
      '卡坦岛扩展',
      '诡镇奇谈',
    ]);

    await service.saveRecentSearches(<String>[' 新搜索 ', '新搜索', '']);
    expect(await service.loadRecentSearches(), <String>['新搜索']);
  });

  test(
    'recent visits are ranked before deduplication and the 20-row cap',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = PreferencesService();
      await prefs.saveRecentGames([
        for (var i = 0; i < 25; i++)
          RecentGameRecord(
            gameSlug: 'game$i',
            viewedAt: DateTime.utc(2026, 1, i + 1),
          ),
        RecentGameRecord(gameSlug: ' GAME0 ', viewedAt: DateTime.utc(2026, 2)),
      ]);
      final visits = await prefs.loadRecentGames();
      expect(visits, hasLength(20));
      expect(visits.first.gameSlug, 'GAME0');
      expect(visits[1].gameSlug, 'game24');
      expect(visits.last.gameSlug, 'game6');
    },
  );

  test('recent history records round trip as versioned JSON', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final service = PreferencesService();
    final searchedAt = DateTime.utc(2026, 9, 15, 8);
    final viewedAt = DateTime.utc(2026, 9, 15, 9);

    await service.saveSearchHistory(<SearchHistoryRecord>[
      SearchHistoryRecord(query: 'Catan', searchedAt: searchedAt),
    ]);
    await service.saveRecentGames(<RecentGameRecord>[
      RecentGameRecord(gameSlug: 'catan', viewedAt: viewedAt),
    ]);

    expect(
      (await service.loadSearchHistory()).single.toMap(),
      <String, dynamic>{
        'query': 'Catan',
        'searchedAt': searchedAt.toIso8601String(),
      },
    );
    expect((await service.loadRecentGames()).single.toMap(), <String, dynamic>{
      'gameSlug': 'catan',
      'viewedAt': viewedAt.toIso8601String(),
    });
  });
}
