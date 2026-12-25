import 'package:board_game_agent/app/state/browse_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/games/models/game_catalog_manifest.dart';
import 'package:board_game_agent/features/games/models/game_metadata_text.dart';
import 'package:board_game_agent/ui/shared/game_play_facts.dart';
import 'support/catalog_fixture.dart';

void main() {
  Map<String, dynamic> edition() => catalogEditionFixture({
    'id': 'exploding-kittens',
    'slug': 'exploding_kittens',
    'supportedPlayers': [2, 3, 4, 5],
    'recommendedPlayer': 4,
    'locales': {
      'zhHans': {'title': '炸弹猫咪', 'learningDifficulty': '2/10'},
      'en': {'title': 'Exploding Kittens'},
    },
  });
  test('filters use the same taxonomy and minutes in either language', () {
    final data = edition();
    data['categories'] = ['strategy'];
    (data['locales']['en'] as Map<String, dynamic>).addAll(<String, String>{
      'play_time': '1 hour 30 minutes',
      'complexity': 'Heavy',
      'title': 'Card',
    });
    final manifest = GameManifest.fromCatalog(data);
    for (final language in AppLanguage.values) {
      final game = manifest.toGameInfo(language);
      final browse = LibraryBrowseState()
        ..duration = '60-120'
        ..weight = '重度'
        ..types.add('策略');
      expect(browse.filter([game]), [game]);
      browse.types
        ..clear()
        ..add('卡牌');
      expect(browse.filter([game]), isEmpty);
      browse.types.clear();
      browse.duration = '<30';
      expect(browse.filter([game]), isEmpty);
    }
  });
  test('legacy single recommendation and optional counts', () {
    final info = GameManifest.fromCatalog(
      edition(),
    ).toGameInfo(AppLanguage.zhHans);
    expect(info.playDetails.recommendedPlayers, [4]);
    expect(info.playDetails.cardSizes, isEmpty);
    for (final label in ['', '0 人评分', '目录评分 6.8', '—']) {
      expect(GameMetadataText.showRatingCount('6.8', label), isFalse);
    }
    expect(GameMetadataText.showRatingCount('6.8', '123 人评分'), isTrue);
    expect(GameMetadataText.showRatingCount('', '123 ratings'), isFalse);
  });
  testWidgets(
    'shows each fact once and hides unknown sleeves on a narrow screen',
    (tester) async {
      final json = edition()
        ..addAll({
          'recommended_players': [4, 5],
          'minimum_age': 8,
          'portability': 'portable',
          'table_space': 'small',
          'card_sizes': [
            {'width_mm': 63.0, 'height_mm': 88, 'count': 56},
          ],
          'components': [
            {
              'name': {'zhHans': '游戏卡牌', 'en': 'Cards'},
              'count': 56,
              'unit': 'card',
            },
          ],
        });
      Future<void> render() async {
        final game = GameManifest.fromCatalog(
          json,
        ).toGameInfo(AppLanguage.zhHans);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 280,
                  child: GamePlayFacts(
                    game: game,
                    copy: AppCopy(AppLanguage.zhHans),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await render();
      for (final fact in ['4–5 人', '8+', '方便携带', '小桌', '63 × 88 mm · 56 张']) {
        expect(find.text(fact), findsOneWidget);
      }
      expect(find.text('游戏卡牌'), findsNothing);
      expect(find.text('卡套规格'), findsNothing);
      json['recommended_players'] = [2, 4];
      json['card_sizes'] = [
        {
          'width_mm': 63,
          'height_mm': 88,
          'sleeve': {'specification': 'Standard'},
        },
      ];
      await render();
      expect(find.text('2、4 人'), findsOneWidget);
      expect(find.text('Standard'), findsOneWidget);
      expect(find.text('游戏卡牌'), findsOneWidget);
    },
  );
}
