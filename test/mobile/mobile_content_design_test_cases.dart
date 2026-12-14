part of '../mobile_home_test.dart';

class _ContentDesignPreferences extends PreferencesService {
  @override
  Future<void> saveSelectedConversationId(String id) async {}
  @override
  Future<void> clearSelectedConversationId() async {}
  @override
  Future<void> saveRecentGames(Iterable<RecentGameRecord> records) async {}
  @override
  Future<void> saveFavoriteGames(Iterable<FavoriteGameRecord> records) async {}
}

ProviderContainer _createContentDesignWorkspace() => createTestWorkspace(
  preferencesService: _ContentDesignPreferences(),
  aiService: _UnusedAiService(),
  gameManifestService: FixtureGameManifestService(),
  remoteAssetService: EmptyAssetCache(),
  speechService: SpeechService(),
  ttsService: UnavailableTts(),
  providerOverrides: [
    conversationListProvider.overrideWith(
      (ref) => _DesignHistory(
        ref,
        ref.watch(activeAccountScopeProvider),
        ref.watch(assistantServicesProvider),
      ),
    ),
  ],
);

class _DesignHistory extends Conversations {
  _DesignHistory(super.ref, super.scope, super.services);
  @override
  List<AiConversation> get conversations => [
    AiConversation(
      id: 'design-test',
      title: '如何安排这次桌游聚会？',
      scope: AiConversationScope.global,
      createdAt: DateTime(2026, 10, 1),
      updatedAt: DateTime.now(),
      messages: [
        ChatMessage(
          id: 'question',
          role: ChatRole.user,
          text: '四位朋友第一次玩桌游，有哪些适合一起玩的游戏？',
          timestamp: DateTime.now(),
        ),
      ],
    ),
  ];
}

void _registerContentDesignTests() {
  setUpAll(() async {
    final font = FontLoader('Noto Sans SC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Variable.ttf'));
    await font.load();
  });
  testWidgets('Warmwood content cards fit widths and large text', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = _createContentDesignWorkspace();
    addTearDown(controller.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    rootBundle.clear();
    await tester.runAsync(controller.catalog.reloadGames);
    await controller.recent.recordRecentlyViewed(controller.games.first);
    await controller.recent.recordRecentlyViewed(controller.games[1]);
    for (final width in [320.0, 390.0, 430.0, 720.0]) {
      await tester.binding.setSurfaceSize(Size(width, 1000));

      // Cinema has its own home composition and navigation tests.
      for (final palette in [PaletteRegistry.warmwoodStudy]) {
        for (final scale in [1.0, 1.25, 2.0]) {
          // Each size/theme case represents an independent fresh session.
          controller.browseSession.reset();
          debugPrint(
            'Design verification: $width / $scale / ${palette.nameEn}',
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: controller,
              child: MaterialApp(
                key: UniqueKey(),
                theme: AppTheme.buildTheme(palette),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: HomeScreen(onOpenAbout: () {}),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final ai = find.byKey(const ValueKey('mobile-recent-ai-design-test'));
          final homeScroll = find
              .descendant(
                of: find.byKey(const ValueKey('mobile-home-scroll')),
                matching: find.byType(Scrollable),
              )
              .first;
          await tester.scrollUntilVisible(ai, 200, scrollable: homeScroll);
          final aiSize = tester.getSize(ai);
          final recommendation = find.byKey(
            ValueKey(
              'mobile-recommendation-${controller.dailyRecommendedGames.first.id}',
            ),
          );
          await tester.scrollUntilVisible(
            recommendation,
            200,
            scrollable: homeScroll,
          );
          await tester.pumpAndSettle();
          final gameSize = tester.getSize(recommendation);
          expect(gameSize.width, inInclusiveRange(240, 280));
          expect(gameSize.height, greaterThanOrEqualTo(154));
          expect(aiSize.width, inInclusiveRange(240, 280));
          if (scale == 1) expect(gameSize.height, lessThanOrEqualTo(165));
          final cardSurface = tester.widget<Material>(
            find
                .descendant(of: recommendation, matching: find.byType(Material))
                .first,
          );
          expect(cardSurface.color, palette.surface);
          expect(
            (cardSurface.shape! as RoundedRectangleBorder).side.color,
            palette.outline,
          );
          expect(
            tester
                .widget<MobileGameCover>(
                  find.descendant(
                    of: recommendation,
                    matching: find.byType(MobileGameCover),
                  ),
                )
                .fit,
            BoxFit.cover,
          );
          final cover = find.descendant(
            of: recommendation,
            matching: find.byType(MobileGameCover),
          );
          expect(tester.getRect(cover).top, tester.getRect(recommendation).top);
          expect(tester.getSize(cover).height, gameSize.height);
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
          await tester.pumpAndSettle();
          for (var index = 0; index < 2; index++) {
            expect(
              find.byKey(ValueKey('mobile-mine-shortcut-$index')),
              findsNothing,
            );
          }
          expect(find.text('我的喜欢'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('mobile-mine-favorites-stat')),
            findsOneWidget,
          );
          final recent = find.byKey(
            ValueKey(
              'mobile-mine-recent-${controller.recent.recentlyViewedGames.first.id}',
            ),
          );
          await tester.scrollUntilVisible(
            recent,
            200,
            scrollable: find
                .descendant(
                  of: find.byKey(const ValueKey('mobile-mine-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          final recentSize = tester.getSize(recent);
          expect(recentSize.width, inInclusiveRange(88, 112));
          expect(
            find.descendant(of: recent, matching: find.byType(ContentRating)),
            findsNothing,
          );
          final otherRecent = find.byKey(
            ValueKey(
              'mobile-mine-recent-${controller.recent.recentlyViewedGames[1].id}',
            ),
          );
          expect(tester.getSize(otherRecent), recentSize);
          expect(tester.takeException(), isNull);
          await tester.tap(recent);
          await tester.pumpAndSettle();
          expect(find.byType(GameDetailScreen), findsOneWidget);
          expect(tester.takeException(), isNull);

          // Library keeps unobstructed covers; favorites stay on the detail page.
          await tester.tap(find.byTooltip('返回'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('mobile-tab-library')));
          await tester.pumpAndSettle();
          expect(find.byType(MobileLibraryContent), findsOneWidget);
          final libraryPanel = tester.widget<Material>(
            find
                .ancestor(
                  of: find.byKey(
                    ValueKey(
                      'mobile-library-game-${controller.games.first.id}',
                    ),
                  ),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(
            (libraryPanel.shape! as RoundedRectangleBorder).side.color,
            palette.outline,
          );
          final tags = tester.widgetList<ContentAttributeTags>(
            find.byType(ContentAttributeTags),
          );
          expect(tags, isNotEmpty);
          expect(tags.every((item) => item.tags.length <= 2), isTrue);
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(
              ValueKey('mobile-library-favorite-${controller.games.first.id}'),
            ),
            findsNothing,
          );
          final before = controller.favorites.isFavorite(
            controller.games.first,
          );
          await tester.tap(
            find.byKey(
              ValueKey('mobile-library-game-${controller.games.first.id}'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(GameDetailScreen), findsOneWidget);
          await tester.tap(
            find.byKey(
              ValueKey('mobile-detail-favorite-${controller.games.first.id}'),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            controller.favorites.isFavorite(controller.games.first),
            !before,
          );
          expect(tester.takeException(), isNull);
          await tester.tap(find.byTooltip('返回'));
          await tester.pumpAndSettle();
        }
      }
    }
  });

  testWidgets(
    'mobile detail title inherits theme font and scales with system text size',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final controller = _createContentDesignWorkspace();
      addTearDown(controller.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(controller.catalog.reloadGames);
      final game = controller.games.first;

      double? heightAt1x;
      for (final width in [320.0, 390.0]) {
        for (final scale in [1.0, 1.5, 2.0]) {
          await tester.binding.setSurfaceSize(Size(width, 844));
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: controller,
              child: MaterialApp(
                theme: AppTheme.buildTheme(PaletteRegistry.warmwoodStudy),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: GameDetailScreen(game: game),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final titleFinder = find.byKey(const ValueKey('mobile-detail-title'));
          expect(titleFinder, findsOneWidget);
          final richText = tester.widget<RichText>(
            find.descendant(of: titleFinder, matching: find.byType(RichText)),
          );
          expect(richText.text.style?.fontFamily, 'Noto Sans SC');
          expect(richText.textScaler, TextScaler.linear(scale));

          final titleSize = tester.getSize(titleFinder);
          if (width == 390.0 && scale == 1.0) {
            heightAt1x = titleSize.height;
          } else if (width == 390.0 && scale == 2.0) {
            expect(titleSize.height, greaterThan(heightAt1x!));
          }
          expect(tester.takeException(), isNull);
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'mobile settings separates theme and public library cards across themes',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final controller = _createContentDesignWorkspace();
      addTearDown(controller.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(controller.catalog.reloadGames);

      for (final scheme in ColorSchemeOption.values) {
        final palette = PaletteRegistry.of(scheme);
        for (final width in [320.0, 390.0]) {
          await tester.binding.setSurfaceSize(Size(width, 844));
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: controller,
              child: MaterialApp(
                theme: AppTheme.buildTheme(palette),
                home: MobileSettingsScreen(onOpenAbout: () {}),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final themeCard = find.byKey(
            const ValueKey('mobile-settings-theme-card'),
          );
          final publicLibraryCard = find.byKey(
            const ValueKey('mobile-settings-public-library'),
          );
          expect(themeCard, findsOneWidget);
          expect(publicLibraryCard, findsOneWidget);
          final gap =
              tester.getTopLeft(publicLibraryCard).dy -
              tester.getBottomLeft(themeCard).dy;
          expect(gap, greaterThanOrEqualTo(UiTokens.sectionGap));

          final skinShopRow = find.byKey(
            const ValueKey('mobile-settings-skin-shop'),
          );
          expect(tester.widget<SettingsNavRow>(skinShopRow).subtitle, isNull);

          final voiceRow = find.byKey(
            const ValueKey('mobile-settings-realtime-voice'),
          );
          await tester.ensureVisible(voiceRow);
          await tester.pumpAndSettle();
          final hint = find.text(controller.copy.assistantRealtimeModeHint);
          expect(hint, findsNothing);
          final voiceSwitch = find.descendant(
            of: voiceRow,
            matching: find.byType(Switch),
          );
          expect(tester.widget<Switch>(voiceSwitch).onChanged, isNull);
          await tester.tap(
            find.descendant(
              of: voiceRow,
              matching: find.byIcon(Icons.info_outline_rounded),
            ),
          );
          await tester.pumpAndSettle();
          expect(hint, findsOneWidget);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}
