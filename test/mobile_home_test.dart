import 'package:board_game_agent/features/games/models/game_catalog_manifest.dart'
    as published;
import 'package:board_game_agent/ui/shared/game_expansion_details.dart';
import 'package:board_game_agent/ui/desktop/desktop_resolved_image.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'package:board_game_agent/features/assistant/state/ai_run_provider.dart';
import 'package:board_game_agent/features/assistant/state/assistant_domain.dart';
import 'package:board_game_agent/features/assistant/state/conversations_provider.dart';
import 'package:board_game_agent/features/assistant/state/voice_provider.dart';
import 'package:board_game_agent/features/settings/state/app_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'support/asset_fakes.dart';
import 'support/catalog_fixture.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

import 'package:flutter/foundation.dart'
    show kIsWeb, debugDefaultTargetPlatformOverride;
import 'package:app_ai_assistant/model_access.dart';
import 'package:app_core/settings_ui.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/models/app_activity.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/core/theme/ui_tokens.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_conversation.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/favorite_game_record.dart';
import 'package:board_game_agent/features/games/models/recent_game_record.dart';
import 'package:board_game_agent/features/games/services/related_game_recommender.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/models/cached_asset.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/national_day_page.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:board_game_agent/ui/mobile/game_cover.dart';
import 'package:board_game_agent/ui/mobile/game_detail_screen.dart';
import 'package:board_game_agent/ui/mobile/game_search_screen.dart';
import 'package:board_game_agent/ui/mobile/home_screen.dart';
import 'package:board_game_agent/ui/mobile/library_content.dart';
import 'package:board_game_agent/ui/mobile/national_day_screen.dart';
import 'package:board_game_agent/ui/mobile/rule_materials_screen.dart';
import 'package:board_game_agent/ui/mobile/settings_screen.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_presentation.dart';
import 'package:board_game_agent/ui/shared/content_cards.dart';
import 'package:board_game_agent/ui/shared/game_cover_motion.dart';
import 'package:board_game_agent/ui/shared/game_ranking_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'mobile/mobile_national_day_test_cases.dart';
part 'mobile/mobile_content_design_test_cases.dart';
part 'mobile/mobile_composer_test_cases.dart';

Future<void> _openMobileNotifications(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
  await tester.pumpAndSettle();
  final entry = find.byKey(const ValueKey('mobile-mine-service-0'));
  await tester.scrollUntilVisible(
    entry,
    250,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('mobile-mine-scroll')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

Future<void> _openMobileProfile(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
  await tester.pumpAndSettle();
  final entry = find.byKey(const ValueKey('mobile-mine-account-entry'));
  await tester.scrollUntilVisible(
    entry,
    -250,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('mobile-mine-scroll')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [320.0, 1440.0]) {
    testWidgets('Expansion assets stay isolated at $width', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final data = catalogEditionFixture(
        {
          'id': 'game',
          'slug': 'game',
          'coverAsset': 'cover.jpg',
          'galleryAssets': ['gallery.jpg'],
          'locales': {
            'zhHans': {'title': '基础版'},
          },
        },
        resourceManifest: {
          'resources': [
            for (final path in [
              'cover.jpg',
              'gallery.jpg',
              'extra.pdf',
              'extra.md',
            ])
              {
                'id': path,
                'path': path,
                'status': 'available',
                'enabled': true,
                'aiEnabled': true,
                'documentType': path.endsWith('jpg') ? 'cover' : 'rulebook',
                'language': 'cn',
              },
          ],
        },
      );
      for (final r in data['resources'] as List) {
        r['expansion_id'] = 'a';
      }
      data['expansions'] = [
        {
          'expansion_id': 'a',
          'titles': {'zhHans': '扩展 A', 'en': 'Expansion A'},
        },
      ];
      final game = published.GameManifest.fromCatalog(
        data,
      ).toGameInfo(AppLanguage.zhHans);
      expect(game.coverAssetPath, isEmpty);
      expect(game.galleryAssetPaths, isEmpty);
      expect(game.rulebookAssetPath, isEmpty);
      expect(game.knowledgeAssetPaths, isEmpty);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: Scaffold(
              body: SingleChildScrollView(
                child: GameExpansionDetails(game, compact: width < 760),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('dlc-a')));
      await tester.pumpAndSettle();
      expect(find.text('extra.pdf'), findsOneWidget);
      expect(find.text('extra.md'), findsOneWidget);
      expect(
        tester
            .widgetList<DesktopResolvedImage>(find.byType(DesktopResolvedImage))
            .map((w) => w.assetPath)
            .toSet(),
        {'assets/games/game/cover.jpg', 'assets/games/game/gallery.jpg'},
      );
      expect(tester.takeException(), isNull);
    });
  }

  TestWidgetsFlutterBinding.ensureInitialized();
  for (final width in [320.0, 390.0]) {
    testWidgets('scan placeholder appears only on mine at $width', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(Size(width, 844));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final tab in ['home', 'library', 'ai', 'mine']) {
        await tester.tap(find.byKey(ValueKey('mobile-tab-$tab')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('account-menu-button')),
          findsNothing,
          reason: tab,
        );
        final scan = find.byKey(const ValueKey('mobile-scan-placeholder'));
        if (tab != 'mine') {
          expect(scan, findsNothing, reason: tab);
          continue;
        }
        expect(scan, findsOneWidget, reason: tab);
        expect(
          find.descendant(of: scan, matching: find.byType(Image)),
          findsOneWidget,
        );
        expect(tester.widget<IconButton>(scan).onPressed, isNull, reason: tab);
        expect(tester.getSize(scan), const Size(48, 48));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'app update notification opens its action after the sheet closes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      var opened = false;
      controller.activityLog.recordAppUpdate(version: '9.0.0', build: 900);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: HomeScreen(
              onOpenAbout: () {},
              onCheckUpdates: () => opened = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _openMobileNotifications(tester);
      await tester.tap(find.text('发现新版本'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'library failure notification opens the library; unavailable AI session explains why',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = _ActivityPreferences();
      final controller = _controller(
        preferences: preferences,
        ttsService: UnavailableTts(),
      );
      addTearDown(controller.dispose);
      await tester.runAsync(controller.initialize);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> openNotifications() async {
        await _openMobileNotifications(tester);
      }

      await openNotifications();
      await tester.tap(find.text('资料加载失败测试'));
      await tester.pumpAndSettle();
      expect(find.byType(MobileLibraryContent), findsOneWidget);
      await openNotifications();
      await tester.tap(find.text('AI 会话测试'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text(controller.copy.activityConversationUnavailable),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final width in [320.0, 390.0]) {
    testWidgets('mine keeps notifications and profile accessible at $width', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      controller.activityLog.recordAppUpdate(version: '9.0.0', build: 900);
      await tester.binding.setSurfaceSize(Size(width, 844));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-home-activities')),
        findsNothing,
      );
      expect(controller.activityLog.unreadActivityCount, 1);
      await _openMobileNotifications(tester);
      expect(find.text('发现新版本'), findsOneWidget);
      expect(controller.activityLog.unreadActivityCount, 1);
      await tester.tap(find.text('全部已读'));
      await tester.pumpAndSettle();
      expect(controller.activityLog.unreadActivityCount, 0);
      Navigator.of(tester.element(find.text('发现新版本'))).pop();
      await tester.pumpAndSettle();
      await _openMobileProfile(tester);
      expect(find.text('编辑资料'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'mine ranking shortcut opens the shared ranking and returns from game details',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      addTearDown(rootBundle.clear);
      await tester.runAsync(controller.catalog.reloadGames);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(size: const Size(390, 844)),
              child: child!,
            ),
            routes: {
              GameRankingScreen.routeName: (context) => GameRankingScreen(
                onOpenGame: (game) => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => GameDetailScreen(game: game),
                  ),
                ),
              ),
            },
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
      await tester.pumpAndSettle();
      final rankingEntry = find.byKey(const ValueKey('mobile-mine-service-2'));
      await tester.scrollUntilVisible(
        rankingEntry,
        250,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('mobile-mine-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(rankingEntry);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('game-ranking-screen')), findsOneWidget);
      expect(find.text('排行'), findsOneWidget);
      final game = controller.rankings.favoriteRankings.first.game;
      await tester.tap(find.byKey(ValueKey('ranking-game-${game.slug}')));
      await tester.pumpAndSettle();
      expect(find.byType(GameDetailScreen), findsOneWidget);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('game-ranking-screen')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-home-root')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('empty model opens and highlights expanded mobile AI settings', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = _controller(ttsService: UnavailableTts());
    addTearDown(controller.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [320.0, 390.0]) {
      await tester.binding.setSurfaceSize(Size(width, 800));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            key: UniqueKey(),
            theme: AppTheme.buildTheme(controller.palette),
            routes: {
              '/settings/ai': (_) => MobileSettingsScreen(
                focusAiSettings: true,
                onOpenAbout: () {},
              ),
            },
            home: AssistantChatScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('assistant-draft')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('assistant-configure-ai')));
      await tester.pumpAndSettle();
      expect(find.byType(MobileSettingsScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mobile-settings-ai-page')),
        findsOneWidget,
      );
      expect(find.byType(TextField).hitTestable(), findsWidgets);
      final highlight = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey('ai-settings-highlight')),
      );
      expect(
        ((highlight.foregroundDecoration! as BoxDecoration).border! as Border)
            .top
            .color,
        isNot(Colors.transparent),
      );
      expect(tester.takeException(), isNull);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('mobile home and settings fit phone sizes', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = _controller(
      ttsService: UnavailableTts(),
      assets: _CachedImageAssetService(),
    );
    addTearDown(controller.dispose);
    await controller.catalog.reloadGames();
    final squareGame = controller.games.firstWhere(
      (game) => game.id == 'exploding-kittens',
    );
    final portraitGame = controller.games.firstWhere(
      (game) => game.id == 'castles_of_burgundy_2019',
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: controller,
        child: MaterialApp(
          key: UniqueKey(),
          home: Scaffold(
            body: SizedBox(
              height: 154,
              child: Row(
                children: [
                  ConstrainedBox(
                    key: const ValueKey('square-cover'),
                    constraints: const BoxConstraints(
                      maxWidth: 124,
                      maxHeight: 124,
                    ),
                    child: MobileGameCover(
                      game: squareGame,
                      fit: BoxFit.contain,
                    ),
                  ),
                  ConstrainedBox(
                    key: const ValueKey('portrait-cover'),
                    constraints: const BoxConstraints(
                      maxWidth: 124,
                      maxHeight: 124,
                    ),
                    child: MobileGameCover(
                      game: portraitGame,
                      fit: BoxFit.contain,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future.wait([
        precacheImage(
          FileImage(File(squareGame.coverAssetPath).absolute),
          tester.element(find.byKey(const ValueKey('square-cover'))),
        ),
        precacheImage(
          FileImage(File(portraitGame.coverAssetPath).absolute),
          tester.element(find.byKey(const ValueKey('portrait-cover'))),
        ),
      ]),
    );
    await tester.pumpAndSettle();
    final squareSize = tester.getSize(
      find.descendant(
        of: find.byKey(const ValueKey('square-cover')),
        matching: find.byType(Image),
      ),
    );
    final portraitSize = tester.getSize(
      find.descendant(
        of: find.byKey(const ValueKey('portrait-cover')),
        matching: find.byType(Image),
      ),
    );
    expect(squareSize.width, closeTo(124, 1));
    expect(squareSize.height, closeTo(124, 1));
    expect(portraitSize.width, closeTo(124 * 3 / 4, 1));
    expect(portraitSize.height, closeTo(124, 1));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in [const Size(390, 844), const Size(320, 640)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('mobile-home-root')), findsOneWidget);
      expect(find.text('桌游助手'), findsOneWidget);
      expect(find.text('桌游伙伴'), findsNothing);
      expect(find.text('最近AI对话'), findsOneWidget);
      expect(find.text('查看更多'), findsNothing);
      expect(
        find.text('向 AI 提一个问题'),
        controller.history.conversations.isEmpty
            ? findsOneWidget
            : findsNothing,
      );
      if (size.width == 390) {
        expect(find.text('推荐桌游'), findsOneWidget);
        expect(find.text('快速找到心仪桌游'), findsNothing);
        expect(find.text('图文视频一应俱全'), findsNothing);
      }
      expect(find.byKey(const ValueKey('mobile-tab-home')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-tab-library')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-tab-ai')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-tab-mine')), findsOneWidget);
      expect(find.text('社区'), findsNothing);
      expect(find.text('皮肤商店'), findsOneWidget);
      expect(find.text('排行榜'), findsNothing);
      expect(tester.takeException(), isNull);

      if (size.width == 390) {
        await _openMobileProfile(tester);
        expect(find.text('编辑资料'), findsOneWidget);
        expect(find.byType(MobileSettingsScreen), findsNothing);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mobile-tab-home')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('规则资料库'));
        await tester.pumpAndSettle();
        expect(find.byType(MobileRuleMaterialsScreen), findsOneWidget);
        expect(
          find.byKey(const ValueKey('mobile-rule-materials-root')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(ValueKey('mobile-rule-game-${controller.games.first.id}')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(
            const ValueKey(
              'mobile-rule-document-assets/games/puerto_rico/docs/official/rules/rulebook_en.pdf',
            ),
          ),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const ValueKey('mobile-tab-library')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-menu-button')), findsNothing);
      await _openMobileProfile(tester);
      expect(find.text('编辑资料'), findsOneWidget);
      expect(find.byType(MobileSettingsScreen), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-tab-library')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-library-grid')), findsOneWidget);
      expect(
        find.byKey(
          ValueKey('mobile-library-game-${controller.games.first.id}'),
        ),
        findsOneWidget,
      );
      if (size.width == 390) {
        expect(
          find.byKey(
            ValueKey('mobile-library-favorite-${controller.games.first.id}'),
          ),
          findsNothing,
        );
        await tester.enterText(
          find.byKey(const ValueKey('mobile-library-search')),
          'no-such-game-123',
        );
        await tester.pumpAndSettle();
        expect(find.text('没有找到桌游'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('mobile-library-search')),
          '',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('mobile-library-category-3')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(
            ValueKey('mobile-library-game-${controller.games.first.id}'),
          ),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const ValueKey('mobile-library-category-0')),
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find.byKey(
          ValueKey('mobile-library-game-${controller.games.first.id}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GameDetailScreen), findsOneWidget);
      final related = const RelatedGameRecommender().recommend(
        source: controller.games.first,
        catalog: controller.games,
      );
      expect(related, isNotEmpty);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('mobile-related-games-section')),
        300,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('mobile-game-detail-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('相关游戏'), findsOneWidget);
      final relatedSection = tester.getRect(
        find.byKey(const ValueKey('mobile-related-games-section')),
      );
      final commentsSection = tester.getRect(
        find.byKey(const ValueKey('mobile-game-comments-section')),
      );
      expect(commentsSection.top, greaterThanOrEqualTo(relatedSection.bottom));
      expect(commentsSection.width, closeTo(relatedSection.width, .01));
      final relatedCard = find.byKey(
        ValueKey('mobile-related-game-${related.first.game.id}'),
      );
      await tester.ensureVisible(relatedCard);
      await tester.pumpAndSettle();
      await tester.tap(relatedCard);
      await tester.pumpAndSettle();
      expect(controller.selectedGame.id, related.first.game.id);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(controller.selectedGame.id, controller.games.first.id);
      expect(find.text('让好游戏，连接更多人'), findsNothing);
      expect(find.byKey(const ValueKey('mobile-detail-rules')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mobile-detail-ask-ai')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mobile-detail-wishlist')),
        findsNothing,
      );
      expect(find.text('FAQ'), findsNothing);
      expect(find.text('加入想玩'), findsNothing);
      expect(find.text('展开全部'), findsNothing);
      if (controller.games.first.mentorPitch.trim().isNotEmpty) {
        expect(find.text(controller.games.first.mentorPitch), findsNothing);
      }
      final favoriteBefore = controller.favorites.isFavorite(
        controller.games.first,
      );
      await tester.tap(
        find.byKey(
          ValueKey('mobile-detail-favorite-${controller.games.first.id}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        controller.favorites.isFavorite(controller.games.first),
        !favoriteBefore,
      );
      await tester.tap(find.byKey(const ValueKey('mobile-detail-ask-ai')));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantChatScreen), findsOneWidget);
      expect(
        controller.history.selectedConversation?.gameId,
        controller.games.first.id,
      );
      final gameChatId = controller.history.selectedConversationId!;
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-tab-home')));
      await tester.pumpAndSettle();
      expect(find.text('最近AI对话'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mobile-tab-ai')));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantChatScreen), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
      expect(
        find.byKey(const ValueKey('assistant-conversations-trigger')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('assistant-more-menu')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('assistant-header-share')),
        findsNothing,
      );
      expect(find.byIcon(Icons.delete_sweep_rounded), findsNothing);
      expect(find.text('语音已准备好'), findsNothing);
      expect(controller.history.selectedConversationId, gameChatId);
      expect(
        controller.history.selectedConversation?.gameId,
        controller.games.first.id,
      );
      expect(find.text('打开现有 AI 助手'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-mine-profile')), findsOneWidget);
      expect(
        find.text('${controller.favorites.favoriteCount}'),
        findsOneWidget,
      );
      expect(find.text('好桌游，让平凡的日子闪闪发光！'), findsNothing);
      await tester.runAsync(() async {
        await controller.ai.saveAiApiConfig(
          controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
        );
        controller.history.openGlobalAssistant();
        await controller.runs.sendPrompt('已有对话用于历史导航', useGlobalMode: true);
      });
      await tester.pumpAndSettle();
      final conversationCount = controller.history.conversations.length;
      final conversation = controller.history.conversations.first;
      await tester.tap(
        find.byKey(const ValueKey('mobile-mine-conversations-stat')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-conversation-drawer')),
        findsOneWidget,
      );
      expect(controller.history.conversations.length, conversationCount);
      await tester.tap(
        find.byKey(ValueKey('assistant-conversation-${conversation.id}')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AssistantChatScreen), findsOneWidget);
      expect(controller.history.selectedConversationId, conversation.id);
      expect(controller.history.conversations.length, conversationCount);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-mine-profile')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('我的服务'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('我的服务'), findsOneWidget);
      expect(find.text('我的桌游'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('系统动态'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('系统动态'), findsOneWidget);
      expect(find.text('桌游上新、版本更新、AI 动态'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('语言、偏好设置'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('语言、偏好设置'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mobile-tab-home')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    var aboutOpened = false;
    await tester.binding.setSurfaceSize(const Size(720, 844));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: controller,
        child: MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          home: HomeScreen(onOpenAbout: () => aboutOpened = true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('mobile-home-scroll'))).width,
      kIsWeb ? 720 : 560,
    );
    if (kIsWeb && controller.dailyRecommendedGames.isNotEmpty) {
      final firstRecommendation = controller.dailyRecommendedGames.first;
      final recommendationWidth = tester
          .getSize(
            find.byKey(
              ValueKey('mobile-recommendation-${firstRecommendation.id}'),
            ),
          )
          .width;
      expect(recommendationWidth, greaterThanOrEqualTo((720 - 32 - 20) / 3));
      expect(recommendationWidth, lessThanOrEqualTo(280));
      final attributes = tester.widget<Text>(
        find.byKey(
          ValueKey(
            'mobile-recommendation-attributes-${firstRecommendation.id}',
          ),
        ),
      );
      expect(attributes.data!.split(' / '), hasLength(lessThanOrEqualTo(2)));
      expect(attributes.overflow, TextOverflow.clip);
    }
    await tester.tap(find.byKey(const ValueKey('mobile-home-search')));
    await tester.pumpAndSettle();
    expect(find.byType(MobileGameSearchScreen), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('mobile-game-query')),
      controller.games.first.title,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('mobile-search-game-${controller.games.first.id}')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(320, 640));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
    await tester.pumpAndSettle();
    final settingsEntry = find.byKey(const ValueKey('mobile-mine-service-1'));
    await tester.scrollUntilVisible(
      settingsEntry,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(
      find.byKey(const ValueKey('mobile-mine-scroll')),
      const Offset(0, -180),
    );
    await tester.pumpAndSettle();
    await tester.tap(settingsEntry);
    await tester.pumpAndSettle();
    expect(find.byType(MobileSettingsScreen), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mobile-settings-screen')),
      findsOneWidget,
    );
    expect(find.byType(BottomSheet), findsNothing);
    await tester.binding.setSurfaceSize(const Size(720, 1080));
    await tester.pumpAndSettle();
    final appBarBottom = tester.getBottomLeft(find.byType(AppBar)).dy;
    final themeTop = tester
        .getTopLeft(find.byKey(const ValueKey('mobile-settings-theme-card')))
        .dy;
    expect(themeTop - appBarBottom, lessThan(100));
    await tester.binding.setSurfaceSize(const Size(320, 640));
    await tester.pumpAndSettle();

    final languageChanged = Completer<void>();
    void onLanguageChanged() {
      if (controller.language == AppLanguage.en &&
          !languageChanged.isCompleted) {
        languageChanged.complete();
      }
    }

    final languageSubscription = controller.listen(
      appLanguageProvider,
      (_, _) => onLanguageChanged(),
    );
    final languageRow = find.byKey(const ValueKey('mobile-settings-language'));
    await tester.ensureVisible(languageRow);
    await tester.tap(languageRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.runAsync(
      () => languageChanged.future.timeout(const Duration(seconds: 5)),
    );
    languageSubscription.close();
    await tester.pumpAndSettle();
    expect(controller.language, AppLanguage.en);
    expect(find.byType(MobileSettingsScreen), findsOneWidget);
    expect(find.text('Midnight Table'), findsNothing);
    expect(
      find.byKey(const ValueKey('mobile-settings-theme-classic')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('mobile-settings-theme-cinema')),
      findsNothing,
    );
    final spatialCard = find.byKey(
      ValueKey('mobile-settings-theme-${ColorSchemeOption.spatialCinema.code}'),
    );
    await tester.ensureVisible(spatialCard);
    await tester.tap(spatialCard);
    await tester.pumpAndSettle();
    expect(controller.colorScheme, ColorSchemeOption.spatialCinema);

    final aiSection = find.byKey(const ValueKey('mobile-settings-ai'));
    await tester.ensureVisible(aiSection);
    await tester.tap(aiSection);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-settings-ai-page')),
      findsOneWidget,
    );
    expect(find.text(controller.copy.aiApiPresetLabel), findsOneWidget);
    final reasoningFinder = find.byKey(
      const ValueKey('mobile-settings-ai-reasoning'),
    );
    expect(reasoningFinder, findsOneWidget);
    final reasoningControl = tester
        .widget<SettingsSegmentedControl<AiReasoningEffort>>(reasoningFinder);
    expect(
      reasoningControl.options.map((item) => item.value),
      isNot(contains(AiReasoningEffort.automatic)),
    );
    expect(
      reasoningControl.options.map((item) => item.value),
      isNot(contains(AiReasoningEffort.none)),
    );

    final speedFinder = find.byKey(const ValueKey('mobile-settings-ai-speed'));
    await tester.ensureVisible(speedFinder);
    final speedControl = tester
        .widget<SettingsSegmentedControl<AiResponseSpeed>>(speedFinder);
    expect(speedControl.selectedValue, AiResponseSpeed.standard);
    expect(speedControl.options.map((item) => item.value), [
      AiResponseSpeed.standard,
      AiResponseSpeed.fast,
    ]);
    expect(find.text(controller.copy.aiApiResponseSpeedHint), findsNothing);
    expect(find.textContaining('请求值：'), findsNothing);
    await tester.tap(
      find.descendant(
        of: speedFinder,
        matching: find.text(
          controller.copy.aiApiResponseSpeedName(AiResponseSpeed.fast),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(controller.copy.aiApiResponseSpeedHint), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    final aboutEntry = find.byKey(const ValueKey('mobile-settings-about'));
    await tester.ensureVisible(aboutEntry);
    await tester.tap(aboutEntry);
    expect(aboutOpened, isTrue);
    expect(tester.takeException(), isNull);
  });
  _registerMobileNationalDayTests();
  _registerContentDesignTests();
  testWidgets('library search and category survive tab changes and details', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = _controller(ttsService: UnavailableTts());
    addTearDown(controller.dispose);
    rootBundle.clear();
    await tester.runAsync(controller.catalog.reloadGames);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: controller,
        child: MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          home: HomeScreen(onOpenAbout: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-tab-library')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('mobile-library-search')),
      '卡卡',
    );
    await tester.pumpAndSettle();
    final game = controller.games.firstWhere((g) => g.title.contains('卡卡'));
    await tester.tap(find.byKey(ValueKey('mobile-library-game-${game.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-tab-home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-tab-library')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('mobile-library-search')),
          )
          .controller!
          .text,
      '卡卡',
    );
    expect(
      find.byKey(ValueKey('mobile-library-game-${game.id}')),
      findsOneWidget,
    );
    expect(controller.selectedGame.id, game.id);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Exploding Kittens detail opens assistant with source notice', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = _controller(ttsService: UnavailableTts());
    addTearDown(controller.dispose);
    await tester.runAsync(controller.catalog.reloadGames);
    final game = controller.games.firstWhere(
      (game) => game.id == 'exploding-kittens',
    );
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: controller,
        child: MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          home: GameDetailScreen(game: game),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('mobile-detail-ask-ai'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(AssistantChatScreen), findsOneWidget);
    expect(find.text('可在「+」中选择规则来源，点击回答下方的引用查看原文。'), findsNothing);
    expect(
      controller.history.messagesForContext(useGlobalMode: false),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('detail gallery indicator stays fixed while images move', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = _controller(ttsService: UnavailableTts());
    addTearDown(controller.dispose);
    await tester.runAsync(controller.catalog.reloadGames);
    final game = controller.games.firstWhere(
      (game) => {game.coverAssetPath, ...game.galleryAssetPaths}.length > 1,
    );
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: controller,
        child: MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          home: GameDetailScreen(game: game),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final indicator = find.byKey(
      const ValueKey('mobile-detail-gallery-indicator'),
    );
    final gallery = find.byKey(const ValueKey('mobile-detail-gallery'));
    expect(indicator, findsOneWidget);
    final original = tester.getCenter(indicator);
    final gesture = await tester.startGesture(tester.getCenter(gallery));
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-220, 0));
    await tester.pump();
    expect(tester.widget<PageView>(gallery).controller!.offset, greaterThan(0));
    expect(tester.getCenter(indicator), original);
    expect(indicator, findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(indicator), original);
    expect(tester.widget<PageView>(gallery).controller!.page, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'missing rulebook notice closes automatically and by horizontal swipe',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      await tester.runAsync(controller.catalog.reloadGames);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: GameDetailScreen(game: controller.games.first),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rules = find.byKey(const ValueKey('mobile-detail-rules'));
      Future<void> showNotice() async {
        await tester.ensureVisible(rules);
        await tester.tap(rules);
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsOneWidget);
        expect(
          find.descendant(of: find.byType(SnackBar), matching: find.text('重试')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.byIcon(Icons.close),
          ),
          findsOneWidget,
        );
      }

      await showNotice();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      for (final dx in [-500.0, 500.0]) {
        await showNotice();
        await tester.drag(find.byType(SnackBar), Offset(dx, 0));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
      }
      expect(tester.takeException(), isNull);
    },
  );

  _registerCompactComposerTests();
  testWidgets(
    'compact cover uses the same Hero into detail and returns safely',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      rootBundle.clear();
      await tester.runAsync(controller.catalog.reloadGames);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-tab-library')));
      await tester.pumpAndSettle();
      final card = find.byKey(
        ValueKey('mobile-library-game-${controller.games.first.id}'),
      );
      final source = find.descendant(
        of: card,
        matching: find.byType(GameCoverSource),
      );
      final sourceHero = tester.widget<Hero>(
        find.descendant(of: source, matching: find.byType(Hero)),
      );
      await tester.tap(source);
      await tester.pumpAndSettle();
      final detail = tester.widget<GameDetailScreen>(
        find.byType(GameDetailScreen),
      );
      expect(detail.coverOrigin?.tag, sourceHero.tag);
      expect(detail.coverOrigin?.path, controller.games.first.coverAssetPath);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Hero && widget.tag == sourceHero.tag,
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(find.byType(GameDetailScreen), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mobile tabs unify product name and home polishes empty AI strip and banner indicator',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      await tester.runAsync(controller.catalog.reloadGames);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final zhCopy = AppCopy(AppLanguage.zhHans);
      final enCopy = AppCopy(AppLanguage.en);
      expect(zhCopy.appTitle, '桌游助手');
      expect(zhCopy.desktopAboutApp, '关于桌游助手');
      expect(zhCopy.micPermissionHint, contains('桌游助手'));
      expect(enCopy.appTitle, 'Board Game Agent');
      expect(enCopy.desktopAboutApp, 'About Board Game Agent');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unified product name on Home, Library, and Mine tabs.
      expect(find.text('桌游助手'), findsOneWidget);
      expect(find.text('桌游伙伴'), findsNothing);
      expect(find.text('桌游导师'), findsNothing);

      // Banner indicator has dark translucent pill backdrop.
      final indicatorFinder = find.byKey(
        const ValueKey('mobile-home-banner-indicator'),
      );
      expect(indicatorFinder, findsOneWidget);
      final indicatorDecoration =
          tester.widget<Container>(indicatorFinder).decoration as BoxDecoration;
      expect(indicatorDecoration.color, Colors.black45);
      expect(indicatorDecoration.borderRadius, BorderRadius.circular(20));

      // Compact single-line empty AI strip keeps recommendations visible on first screen.
      final stripFinder = find.byKey(
        const ValueKey('mobile-home-empty-ai-strip'),
      );
      expect(stripFinder, findsOneWidget);
      final stripHeight = tester.getSize(stripFinder).height;
      expect(stripHeight, greaterThanOrEqualTo(48));
      expect(stripHeight, lessThanOrEqualTo(58));
      expect(
        find.descendant(
          of: stripFinder,
          matching: find.byIcon(Icons.chevron_right_rounded),
        ),
        findsOneWidget,
      );
      final firstRecommendation = find.byKey(
        ValueKey(
          'mobile-recommendation-${controller.dailyRecommendedGames.first.id}',
        ),
      );
      expect(firstRecommendation, findsOneWidget);
      expect(tester.getTopLeft(firstRecommendation).dy, lessThan(800));

      // Tapping the compact AI strip opens the global AI screen cleanly.
      await tester.tap(stripFinder);
      await tester.pumpAndSettle();
      expect(find.byType(AssistantChatScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(AssistantChatScreen))).pop();
      await tester.pumpAndSettle();

      // Library and Mine tabs also show unified product name.
      await tester.tap(find.byKey(const ValueKey('mobile-tab-library')));
      await tester.pumpAndSettle();
      expect(find.text('桌游助手'), findsOneWidget);
      expect(find.text('桌游伙伴'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
      await tester.pumpAndSettle();
      expect(find.text('桌游助手'), findsOneWidget);
      expect(find.text('桌游伙伴'), findsNothing);

      // English language unifies to Board Game Agent.
      await controller.settings.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.text('Board Game Agent'), findsOneWidget);
      expect(find.text('Board Game Buddy'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mobile detail unifies top icon backdrops and bottom action button shapes',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final controller = _controller(ttsService: UnavailableTts());
      addTearDown(controller.dispose);
      await tester.runAsync(controller.catalog.reloadGames);
      await controller.settings.setColorScheme(ColorSchemeOption.warmwoodStudy);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: GameDetailScreen(game: controller.games.first),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Top bar back, favorite, and share share identical surfaceContainer rounded backdrops.
      final backBackdrop = find.byKey(
        const ValueKey('mobile-detail-back-backdrop'),
      );
      final favoriteBackdrop = find.byKey(
        const ValueKey('mobile-detail-favorite-backdrop'),
      );
      final shareBackdrop = find.byKey(
        const ValueKey('mobile-detail-share-backdrop'),
      );
      for (final finder in [backBackdrop, favoriteBackdrop, shareBackdrop]) {
        expect(finder, findsOneWidget);
        final material = tester.widget<Material>(finder);
        expect(material.color, controller.palette.surfaceContainer);
        expect(material.borderRadius, BorderRadius.circular(18));
      }
      expect(tester.getSize(favoriteBackdrop), tester.getSize(backBackdrop));
      expect(tester.getSize(shareBackdrop), tester.getSize(backBackdrop));

      // Bottom action buttons share 52px height, 14px radius, and both render icons.
      final rulesFinder = find.byKey(const ValueKey('mobile-detail-rules'));
      final aiFinder = find.byKey(const ValueKey('mobile-detail-ask-ai'));
      expect(rulesFinder, findsOneWidget);
      expect(aiFinder, findsOneWidget);
      expect(tester.getSize(rulesFinder).height, closeTo(52, 0.5));
      expect(tester.getSize(aiFinder).height, closeTo(52, 0.5));

      final rulesButton = tester.widget<ButtonStyleButton>(rulesFinder);
      final aiButton = tester.widget<ButtonStyleButton>(aiFinder);
      final rulesShape =
          rulesButton.style?.shape?.resolve(<WidgetState>{})
              as RoundedRectangleBorder?;
      final aiShape =
          aiButton.style?.shape?.resolve(<WidgetState>{})
              as RoundedRectangleBorder?;
      expect(rulesShape?.borderRadius, BorderRadius.circular(14));
      expect(aiShape?.borderRadius, BorderRadius.circular(14));
      expect(
        find.descendant(
          of: rulesFinder,
          matching: find.byIcon(Icons.menu_book_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: aiFinder,
          matching: find.byIcon(Icons.smart_toy_rounded),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

ProviderContainer _controller({
  TtsService? ttsService,
  PreferencesService? preferences,
  RemoteAssetService? assets,
}) => createTestWorkspace(
  preferencesService: preferences ?? PreferencesService(),
  aiService: _UnusedAiService(),
  gameManifestService: FixtureGameManifestService(),
  remoteAssetService: assets ?? EmptyAssetCache(),
  speechService: SpeechService(),
  ttsService: ttsService ?? TtsService(),
);

class _ActivityPreferences extends PreferencesService {
  @override
  Future<List<AppActivity>> loadActivities() async => [
    AppActivity(
      id: 'library',
      kind: AppActivityKind.libraryLoadFailed,
      title: '资料加载失败测试',
      message: '打开资料库可重试。',
      createdAt: DateTime(2026),
    ),
    AppActivity(
      id: 'ai',
      kind: AppActivityKind.aiCompleted,
      title: 'AI 会话测试',
      message: '打开会话',
      conversationId: 'missing',
      createdAt: DateTime(2026),
    ),
  ];
}

class _UnusedAiService extends Fake implements AiService {}

/// The UI sees a verified local cache result, never a bundled game asset.
class _CachedImageAssetService extends EmptyAssetCache {
  @override
  Future<CachedAsset?> ensureCached({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
    bool allowCachedFallback = true,
  }) async {
    final file = File(remotePath).absolute;
    if (!remotePath.contains('/images/') || !file.existsSync()) return null;
    return CachedAsset(
      remotePath: remotePath,
      localPath: file.path,
      exists: true,
      fromRemote: false,
      sourceId: 'fixture',
    );
  }
}
