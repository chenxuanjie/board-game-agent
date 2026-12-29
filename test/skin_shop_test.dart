import 'dart:io';
import 'dart:ui' show FragmentProgram, ImageByteFormat, PointerDeviceKind;

import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/features/settings/state/app_settings_provider.dart';
import 'package:board_game_agent/features/skins/models/skin_shop_models.dart';
import 'package:board_game_agent/features/skins/state/skin_shop_provider.dart';
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/desktop/desktop_responsive.dart';
import 'package:board_game_agent/ui/desktop/settings_pane.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:board_game_agent/ui/mobile/home_screen.dart';
import 'package:board_game_agent/ui/mobile/settings_screen.dart';
import 'package:board_game_agent/ui/shared/assistant/amalfi_composer_surface.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_presentation.dart';
import 'package:board_game_agent/ui/shared/assistant/fireside_composer_surface.dart';
import 'package:board_game_agent/ui/shared/assistant/frost_snow_composer_surface.dart';
import 'package:board_game_agent/ui/shared/assistant/sky_scene.dart';
import 'package:board_game_agent/ui/shared/skin_shop_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/asset_fakes.dart';
import 'support/catalog_fixture.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

Widget _reduceMotion(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(disableAnimations: true),
  child: child!,
);

ProviderContainer _createController() => createTestWorkspace(
  preferencesService: PreferencesService(),
  aiService: _UnusedAiService(),
  gameManifestService: FixtureGameManifestService(),
  remoteAssetService: EmptyAssetCache(),
  speechService: SpeechService(),
  ttsService: UnavailableTts(),
);

class _UnusedAiService extends Fake implements AiService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SkinShopState & AppSkinShopController', () {
    test(
      'catalog keeps only implemented skins and stale removed IDs fall back safely',
      () {
        final List<SkinDefinition> composerSkins = SkinShopCatalog.forSlot(
          SkinSlot.composer,
        );
        expect(composerSkins.map((SkinDefinition s) => s.id).toList(), <String>[
          SkinShopCatalog.composerDefaultId,
          SkinShopCatalog.composerFiresideId,
          SkinShopCatalog.composerFrostSnowId,
          SkinShopCatalog.composerAmalfiId,
          SkinShopCatalog.composerSkyId,
        ]);
        expect(composerSkins.map((SkinDefinition s) => s.priceCoins), <int>[
          0,
          50,
          100,
          100,
          0,
        ]);
        expect(SkinShopCatalog.byId('composer_cinema_starlight'), isNull);
        expect(SkinShopCatalog.byId('composer_parchment_guild'), isNull);

        final SkinShopState restoredStale = SkinShopState.fromMap(
          <String, dynamic>{
            'ownedSkinIds': <String>['composer_cinema_starlight'],
            'equippedBySlot': <String, String>{
              'composer': 'composer_cinema_starlight',
            },
          },
        );
        expect(
          restoredStale.equippedIdFor(SkinSlot.composer),
          SkinShopCatalog.composerDefaultId,
        );
      },
    );

    test('a retired backdrop falls back without replacing the composer', () {
      expect(
        SkinShopCatalog.forSlot(
          SkinSlot.workspaceBackdrop,
        ).map((skin) => skin.id),
        [
          SkinSlot.workspaceBackdrop.defaultSkinId,
          SkinShopCatalog.noonSkyId,
          SkinShopCatalog.sunlitPoolId,
        ],
      );
      const previous = 'workspace_morning_sky';
      final restored = SkinShopState.fromMap({
        'ownedSkinIds': [previous],
        'equippedBySlot': {
          SkinSlot.workspaceBackdrop.code: previous,
          SkinSlot.composer.code: SkinShopCatalog.composerSkyId,
        },
      });
      expect(
        restored.equippedIdFor(SkinSlot.workspaceBackdrop),
        SkinSlot.workspaceBackdrop.defaultSkinId,
      );
      expect(
        restored.equippedIdFor(SkinSlot.composer),
        SkinShopCatalog.composerSkyId,
      );
    });

    test(
      'Frost & Snow annual free window (Nov 25 - Dec 31), expiration fallback, and 100-coin buyout',
      () async {
        final DateTime beforeWindow = DateTime(2026, 11, 24, 23, 59);
        final DateTime firstDay = DateTime(2026, 11, 25, 0, 0);
        final DateTime christmas = DateTime(2026, 12, 25, 12, 0);
        final DateTime lastDay = DateTime(2026, 12, 31, 23, 59);
        final DateTime afterWindow = DateTime(2027, 1, 1, 0, 0);
        final DateTime nextYearStart = DateTime(2027, 11, 25, 9, 0);

        final SkinDefinition frost = SkinShopCatalog.byId(
          SkinShopCatalog.composerFrostSnowId,
        )!;
        expect(frost.isSeasonalFreeOn(beforeWindow), isFalse);
        expect(frost.isSeasonalFreeOn(firstDay), isTrue);
        expect(frost.isSeasonalFreeOn(christmas), isTrue);
        expect(frost.isSeasonalFreeOn(lastDay), isTrue);
        expect(frost.isSeasonalFreeOn(afterWindow), isFalse);
        expect(frost.isSeasonalFreeOn(nextYearStart), isTrue);

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final ProviderContainer controller = _createController();
        addTearDown(controller.dispose);

        // Before Nov 25: does not auto-equip.
        expect(
          await controller.skins.applySeasonalSkinAutoEquip(now: beforeWindow),
          isFalse,
        );
        expect(
          controller.skins.equippedSkinIdFor(
            SkinSlot.composer,
            now: beforeWindow,
          ),
          SkinShopCatalog.composerDefaultId,
        );

        // First visit during Nov 25 - Dec 31: auto-equips Frost & Snow even on
        // default Warmwood theme, without consuming free-first-pick or granting
        // permanent ownership.
        expect(controller.colorScheme, ColorSchemeOption.warmwoodStudy);
        expect(
          await controller.skins.applySeasonalSkinAutoEquip(now: firstDay),
          isTrue,
        );
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer, now: firstDay),
          SkinShopCatalog.composerFrostSnowId,
        );
        expect(controller.skins.canClaimFreeSkin, isTrue);
        expect(
          controller.skins.isSkinOwned(SkinShopCatalog.composerFrostSnowId),
          isFalse,
        );

        // On Jan 1, an unbought seasonal trial automatically falls back to default.
        expect(
          controller.skins.equippedSkinIdFor(
            SkinSlot.composer,
            now: afterWindow,
          ),
          SkinShopCatalog.composerDefaultId,
        );

        // If the user switches manually back to default during the same season,
        // re-entering does not override their manual choice.
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerDefaultId,
          now: christmas,
        );
        expect(
          await controller.skins.applySeasonalSkinAutoEquip(now: lastDay),
          isFalse,
        );
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer, now: lastDay),
          SkinShopCatalog.composerDefaultId,
        );

        // User can re-equip the seasonal trial freely without spending free pick.
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerFrostSnowId,
          now: lastDay,
        );
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer, now: lastDay),
          SkinShopCatalog.composerFrostSnowId,
        );
        expect(controller.skins.canClaimFreeSkin, isTrue);

        // Two check-ins fund the seasonal buyout and preserve the free pick.
        await controller.skins.checkInForSkinCoins(now: DateTime(2026, 12, 1));
        expect(
          await controller.skins.unlockSkin(
            SkinShopCatalog.composerFrostSnowId,
            allowFreeClaim: false,
          ),
          SkinUnlockOutcome.insufficientCoins,
        );
        await controller.skins.checkInForSkinCoins(now: DateTime(2026, 12, 2));
        expect(controller.skins.skinCoins, 100);
        expect(
          await controller.skins.unlockSkin(
            SkinShopCatalog.composerFrostSnowId,
            allowFreeClaim: false,
          ),
          SkinUnlockOutcome.unlockedWithCoins,
        );
        expect(controller.skins.skinCoins, 0);
        expect(controller.skins.canClaimFreeSkin, isTrue);
        expect(
          controller.skins.isSkinOwned(SkinShopCatalog.composerFrostSnowId),
          isTrue,
        );
        expect(
          controller.skins.equippedSkinIdFor(
            SkinSlot.composer,
            now: afterWindow,
          ),
          SkinShopCatalog.composerFrostSnowId,
        );

        await controller.skins.checkInForSkinCoins(now: DateTime(2026, 12, 3));
        expect(controller.skins.skinCoins, 50);
        expect(
          await controller.skins.unlockSkin(
            SkinShopCatalog.composerFiresideId,
            allowFreeClaim: false,
          ),
          SkinUnlockOutcome.unlockedWithCoins,
        );
        expect(controller.skins.skinCoins, 0);
        expect(controller.skins.canClaimFreeSkin, isTrue);
      },
    );

    test(
      'first free pick, daily check-in streak, 100-coin unlock, and persistence',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final ProviderContainer controller = _createController();
        addTearDown(controller.dispose);
        await controller.initialize();

        expect(controller.skins.canClaimFreeSkin, isTrue);
        expect(controller.skins.skinCoins, 0);

        // 1. Free first-pick claims Fireside Christmas without requiring coins.
        final SkinUnlockOutcome freeOutcome = await controller.skins.unlockSkin(
          SkinShopCatalog.composerFiresideId,
        );
        expect(freeOutcome, SkinUnlockOutcome.claimedFree);
        expect(controller.skins.canClaimFreeSkin, isFalse);
        expect(
          controller.skins.isSkinOwned(SkinShopCatalog.composerFiresideId),
          isTrue,
        );
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerFiresideId,
        );
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer),
          SkinShopCatalog.composerFiresideId,
        );

        // 2. Buying Frost & Snow requires enough coins.
        expect(
          await controller.skins.unlockSkin(
            SkinShopCatalog.composerFrostSnowId,
          ),
          SkinUnlockOutcome.insufficientCoins,
        );

        // 3. Daily check-in awards +50 coins, prevents same-day duplicates,
        // and tracks consecutive streak across days.
        final DateTime day1 = DateTime(2026, 6, 1, 10, 0);
        final SkinCheckInResult r1 = await controller.skins.checkInForSkinCoins(
          now: day1,
        );
        expect(r1.succeeded, isTrue);
        expect(r1.rewardCoins, SkinShopCatalog.dailyCheckInReward);
        expect(r1.streak, 1);
        expect(controller.skins.skinCoins, 50);

        final SkinCheckInResult duplicate = await controller.skins
            .checkInForSkinCoins(now: DateTime(2026, 6, 1, 22, 0));
        expect(duplicate.succeeded, isFalse);
        expect(controller.skins.skinCoins, 50);

        final SkinCheckInResult r2 = await controller.skins.checkInForSkinCoins(
          now: DateTime(2026, 6, 2, 9, 0),
        );
        expect(r2.succeeded, isTrue);
        expect(r2.streak, 2);
        expect(controller.skins.skinCoins, 100);

        // Skip one day to reset the streak while keeping the coin balance.
        final SkinCheckInResult r3 = await controller.skins.checkInForSkinCoins(
          now: DateTime(2026, 6, 4, 9, 0),
        );
        expect(r3.succeeded, isTrue);
        expect(r3.streak, 1);
        expect(controller.skins.skinCoins, 150);

        // 4. Spending 100 coins permanently unlocks Frost & Snow.
        final SkinUnlockOutcome coinOutcome = await controller.skins.unlockSkin(
          SkinShopCatalog.composerFrostSnowId,
        );
        expect(coinOutcome, SkinUnlockOutcome.unlockedWithCoins);
        expect(controller.skins.skinCoins, 50);
        expect(
          controller.skins.isSkinOwned(SkinShopCatalog.composerFrostSnowId),
          isTrue,
        );

        // 5. Persistence round-trip across controller instances.
        final ProviderContainer restored = _createController();
        addTearDown(restored.dispose);
        await restored.initialize();
        expect(restored.skins.canClaimFreeSkin, isFalse);
        expect(restored.skins.skinCoins, 50);
        expect(
          restored.skins.equippedSkinIdFor(SkinSlot.composer),
          SkinShopCatalog.composerFiresideId,
        );
        expect(
          restored.skins.isSkinOwned(SkinShopCatalog.composerFrostSnowId),
          isTrue,
        );
        expect(
          restored.skins.equippedSkinIdFor(SkinSlot.chatBubble),
          SkinSlot.chatBubble.defaultSkinId,
        );
      },
    );
  });

  group('SkinShopScreen & Settings UI integration', () {
    testWidgets(
      'Desktop settings opens Skin Shop, supports sandbox typing, check-in, free claim, and reserved slots',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final ProviderContainer controller = _createController();
        addTearDown(controller.dispose);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(const Size(1280, 900));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: Consumer(
              builder: (context, ref, _) {
                ref.watch(appPaletteProvider);
                ref.watch(skinShopProvider);
                return UncontrolledProviderScope(
                  container: controller,
                  child: MaterialApp(
                    builder: _reduceMotion,
                    theme: AppTheme.buildTheme(controller.palette),
                    home: DesktopMetricsScope(
                      metrics: DesktopResponsive.metricsFor(
                        const Size(1280, 900),
                      ),
                      child: Scaffold(
                        body: DesktopSettingsPane(onOpenAbout: () {}),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder openShopButton = find.byKey(
          const ValueKey<String>('desktop-settings-open-skin-shop'),
        );
        expect(openShopButton, findsOneWidget);
        await tester.ensureVisible(openShopButton);
        await tester.tap(openShopButton);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('skin-shop-screen')),
          findsOneWidget,
        );

        // Daily check-in gives +50 coins.
        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-checkin-button')),
        );
        await tester.pumpAndSettle();
        expect(controller.skins.skinCoins, 50);
        expect(find.text('50 金币'), findsOneWidget);
        expect(find.text('今日已签'), findsOneWidget);
        expect(find.textContaining('已连续签到'), findsNothing);

        // Select Fireside Christmas, type in interactive sandbox, claim free.
        final Finder firesideCard = find.byKey(
          const ValueKey<String>(
            'skin-shop-item-${SkinShopCatalog.composerFiresideId}',
          ),
        );
        await tester.ensureVisible(firesideCard);
        await tester.tap(firesideCard);
        await tester.pumpAndSettle();
        expect(find.byType(FiresideComposerSurface), findsOneWidget);
        expect(find.text('限定动效'), findsNothing);
        expect(find.text('推荐 暖木书房'), findsOneWidget);
        expect(find.textContaining('实时交互试玩区'), findsNothing);
        expect(find.textContaining('全部皮肤'), findsNothing);
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer),
          SkinShopCatalog.composerDefaultId,
        );

        await tester.enterText(
          find.byKey(const ValueKey<String>('skin-shop-sandbox-input')),
          '璀璨宝石有哪些开局策略？',
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-primary-action')),
        );
        await tester.pumpAndSettle();
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer),
          SkinShopCatalog.composerFiresideId,
        );
        expect(controller.skins.canClaimFreeSkin, isFalse);

        // Switch to reserved future slots.
        for (final SkinSlot slot in <SkinSlot>[
          SkinSlot.chatBubble,

          SkinSlot.gameCard,
        ]) {
          final Finder tab = find.byKey(
            ValueKey<String>('skin-shop-slot-${slot.code}'),
          );
          await tester.tap(tab);
          await tester.pumpAndSettle();
          expect(
            find.byKey(ValueKey<String>('skin-shop-empty-${slot.code}')),
            findsOneWidget,
          );
        }

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Equipped Fireside renders in the wide composer and preserves the draft and focus across width changes',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final controller = _createController();
        final draft = TextEditingController();
        addTearDown(controller.dispose);
        addTearDown(draft.dispose);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              builder: _reduceMotion,
              theme: AppTheme.buildTheme(controller.palette),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 820,
                    child: AssistantComposer(
                      textController: draft,
                      useGlobalMode: true,
                      onSend: () async {},
                      desktop: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final field = find.byKey(const ValueKey('assistant-draft'));
        await tester.enterText(field, '未发送的桌游问题');
        final editable = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        expect(find.byType(FiresideComposerSurface), findsNothing);

        await controller.skins.unlockSkin(SkinShopCatalog.composerFiresideId);
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerFiresideId,
        );
        await tester.pumpAndSettle();
        expect(find.byType(FiresideComposerSurface), findsOneWidget);
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editable),
        );

        tester.view.physicalSize = const Size(690, 900);
        await tester.pumpAndSettle();
        final FiresideComposerSurface compactFireside = tester
            .widget<FiresideComposerSurface>(
              find.byType(FiresideComposerSurface),
            );
        expect(compactFireside.compact, isTrue);
        expect(draft.text, '未发送的桌游问题');
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editable),
        );
        expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerDefaultId,
        );
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();
        expect(find.byType(FiresideComposerSurface), findsNothing);
        expect(find.byType(FrostSnowComposerSurface), findsNothing);

        // Equip Frost & Snow on a wide viewport and check draft and focus.
        for (int day = 1; day <= 2; day++) {
          await controller.skins.checkInForSkinCoins(
            now: DateTime(2026, 6, day),
          );
        }
        expect(
          await controller.skins.unlockSkin(
            SkinShopCatalog.composerFrostSnowId,
          ),
          SkinUnlockOutcome.unlockedWithCoins,
        );
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerFrostSnowId,
        );
        await tester.pumpAndSettle();
        expect(find.byType(FrostSnowComposerSurface), findsOneWidget);
        expect(draft.text, '未发送的桌游问题');
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editable),
        );
        expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

        // Narrow viewport switches Frost & Snow seamlessly into compact mode
        // without losing draft or focus.
        tester.view.physicalSize = const Size(690, 900);
        await tester.pumpAndSettle();
        final FrostSnowComposerSurface compactSurface = tester
            .widget<FrostSnowComposerSurface>(
              find.byType(FrostSnowComposerSurface),
            );
        expect(compactSurface.compact, isTrue);
        expect(draft.text, '未发送的桌游问题');
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editable),
        );
        for (var day = 3; day <= 6; day++) {
          await controller.skins.checkInForSkinCoins(
            now: DateTime(2026, 6, day),
          );
        }
        await controller.skins.unlockSkin(SkinShopCatalog.composerAmalfiId);
        const selection = TextSelection(baseOffset: 6, extentOffset: 2);
        draft.selection = selection;
        for (final (id, surface) in [
          (SkinShopCatalog.composerSkyId, SkyComposerSurface),
          (SkinShopCatalog.composerAmalfiId, AmalfiComposerSurface),
          (SkinShopCatalog.composerFiresideId, FiresideComposerSurface),
          (SkinShopCatalog.composerFrostSnowId, FrostSnowComposerSurface),
        ]) {
          await controller.skins.equipSkin(SkinSlot.composer, id);
          await tester.pumpAndSettle();
          expect(find.byType(surface), findsOneWidget);
          expect(
            tester.state<EditableTextState>(find.byType(EditableText)),
            same(editable),
          );
          expect(draft.selection, selection);
          expect(draft.text, '未发送的桌游问题');
          expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
        }
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              builder: _reduceMotion,
              theme: AppTheme.buildTheme(controller.palette),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 820,
                    child: AssistantComposer(
                      textController: draft,
                      useGlobalMode: true,
                      onSend: () async {},
                      onMicTap: () async {},
                      desktop: true,
                      workbench: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        for (final id in [
          SkinShopCatalog.composerDefaultId,
          SkinShopCatalog.composerSkyId,
          SkinShopCatalog.composerAmalfiId,
          SkinShopCatalog.composerFiresideId,
          SkinShopCatalog.composerFrostSnowId,
        ]) {
          await controller.skins.equipSkin(SkinSlot.composer, id);
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextField>(field).decoration?.hintText,
            controller.copy.localized('询问桌游助手', 'Ask the board game assistant'),
          );
          final model = tester.getRect(
            find.byKey(const ValueKey('desktop-model-selector')),
          );
          final mic = tester.getRect(
            find.byKey(const ValueKey('assistant-desktop-microphone')),
          );
          expect(mic.left - model.right, closeTo(4, 1), reason: id);
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Mobile Fireside uses single-line capsule, tightens ember height on keyboard, and keeps draft/focus intact',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final ProviderContainer controller = _createController();
        final TextEditingController draft = TextEditingController();
        addTearDown(controller.dispose);
        addTearDown(draft.dispose);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await controller.skins.unlockSkin(SkinShopCatalog.composerFiresideId);
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerFiresideId,
        );

        bool keyboardVisible = false;
        late StateSetter updateHost;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              builder: _reduceMotion,
              theme: AppTheme.buildTheme(controller.palette),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: StatefulBuilder(
                      builder: (BuildContext context, StateSetter setState) {
                        updateHost = setState;
                        return AssistantComposer(
                          textController: draft,
                          useGlobalMode: true,
                          onSend: () async {},
                          onMicTap: () async {},
                          keyboardVisible: keyboardVisible,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final FiresideComposerSurface idleSurface = tester
            .widget<FiresideComposerSurface>(
              find.byType(FiresideComposerSurface),
            );
        expect(idleSurface.compact, isTrue);
        expect(idleSurface.capsule, isTrue);
        expect(idleSurface.emberHeight, 68.0);
        expect(
          tester
              .getSize(
                find.byKey(const ValueKey<String>('assistant-composer-box')),
              )
              .height,
          closeTo(64.0, 1.0),
        );

        final Finder field = find.byKey(
          const ValueKey<String>('assistant-draft'),
        );
        await tester.enterText(field, '手机端壁炉圣诞夜测试');
        final EditableTextState editable = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        updateHost(() => keyboardVisible = true);
        await tester.pumpAndSettle();

        final FiresideComposerSurface expandedSurface = tester
            .widget<FiresideComposerSurface>(
              find.byType(FiresideComposerSurface),
            );
        expect(expandedSurface.compact, isTrue);
        expect(expandedSurface.emberHeight, 44.0);
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editable),
        );
        expect(draft.text, '手机端壁炉圣诞夜测试');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Mobile Frost & Snow uses single-line capsule, expands on keyboard, and keeps draft/focus intact',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final ProviderContainer controller = _createController();
        final TextEditingController draft = TextEditingController();
        addTearDown(controller.dispose);
        addTearDown(draft.dispose);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await controller.skins.unlockSkin(SkinShopCatalog.composerFrostSnowId);
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerFrostSnowId,
        );
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer),
          SkinShopCatalog.composerFrostSnowId,
        );

        bool keyboardVisible = false;
        late StateSetter updateHost;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              builder: _reduceMotion,
              theme: AppTheme.buildTheme(controller.palette),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: StatefulBuilder(
                      builder: (BuildContext context, StateSetter setState) {
                        updateHost = setState;
                        return AssistantComposer(
                          textController: draft,
                          useGlobalMode: true,
                          onSend: () async {},
                          onMicTap: () async {},
                          keyboardVisible: keyboardVisible,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final FrostSnowComposerSurface idleSurface = tester
            .widget<FrostSnowComposerSurface>(
              find.byType(FrostSnowComposerSurface),
            );
        expect(idleSurface.compact, isTrue);
        expect(idleSurface.capsule, isTrue);
        expect(idleSurface.curtainHeight, 64.0);
        final double idleHeight = tester
            .getSize(
              find.byKey(const ValueKey<String>('assistant-composer-box')),
            )
            .height;
        expect(idleHeight, closeTo(64.0, 1.0));

        // Keyboard opens -> tightens snowfall curtain and expands smoothly.
        final Finder field = find.byKey(
          const ValueKey<String>('assistant-draft'),
        );
        await tester.enterText(field, '手机端冰霜皮肤测试');
        final EditableTextState editable = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        updateHost(() => keyboardVisible = true);
        await tester.pumpAndSettle();

        final FrostSnowComposerSurface expandedSurface = tester
            .widget<FrostSnowComposerSurface>(
              find.byType(FrostSnowComposerSurface),
            );
        expect(expandedSurface.compact, isTrue);
        expect(expandedSurface.curtainHeight, 44.0);
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editable),
        );
        expect(draft.text, '手机端冰霜皮肤测试');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SkinShopScreen labels Frost & Snow as limited-time free and shows the 100-coin price',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final ProviderContainer controller = _createController();
        addTearDown(controller.dispose);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await controller.settings.setColorScheme(
          ColorSchemeOption.spatialCinema,
        );
        await tester.binding.setSurfaceSize(const Size(1024, 860));

        // 1. Inside Christmas free window (Dec 9): clearly labeled 限时免费.
        final DateTime inSeason = DateTime(2026, 12, 9, 10, 0);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: Consumer(
              builder: (context, ref, _) {
                ref.watch(appPaletteProvider);
                ref.watch(skinShopProvider);
                return MaterialApp(
                  theme: AppTheme.buildTheme(controller.palette),
                  builder: _reduceMotion,
                  home: UncontrolledProviderScope(
                    container: controller,
                    child: SkinShopScreen(desktop: true, now: inSeason),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('限时免费'), findsOneWidget);
        await tester.tap(
          find.byKey(
            const ValueKey<String>(
              'skin-shop-item-${SkinShopCatalog.composerFrostSnowId}',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('限时免费 · 12/31 止'), findsOneWidget);
        expect(find.text('限时免费使用'), findsOneWidget);

        // Equip via limited-time free button: free-first-pick remains intact.
        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-primary-action')),
        );
        await tester.pumpAndSettle();
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer, now: inSeason),
          SkinShopCatalog.composerFrostSnowId,
        );
        expect(controller.skins.canClaimFreeSkin, isTrue);
        expect(find.text('限免使用中'), findsOneWidget);

        // Outside the Christmas window, the card shows the coin price.
        await controller.skins.unlockSkin(SkinShopCatalog.composerFiresideId);
        final DateTime outOfSeason = DateTime(2027, 1, 2, 10, 0);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: Consumer(
              builder: (context, ref, _) {
                ref.watch(appPaletteProvider);
                ref.watch(skinShopProvider);
                return MaterialApp(
                  key: const ValueKey<String>('out-of-season-shop'),
                  theme: AppTheme.buildTheme(controller.palette),
                  builder: _reduceMotion,
                  home: UncontrolledProviderScope(
                    container: controller,
                    child: SkinShopScreen(desktop: true, now: outOfSeason),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('限时免费'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey(
                'skin-shop-item-${SkinShopCatalog.composerFrostSnowId}',
              ),
            ),
            matching: find.text('100 金币'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Soft theme recommendation dialog lets user keep theme or switch theme on equip',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final ProviderContainer controller = _createController();
        addTearDown(controller.dispose);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await controller.settings.setColorScheme(
          ColorSchemeOption.spatialCinema,
        );
        await tester.binding.setSurfaceSize(const Size(1024, 860));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: Consumer(
              builder: (context, ref, _) {
                ref.watch(appPaletteProvider);
                ref.watch(skinShopProvider);
                return MaterialApp(
                  theme: AppTheme.buildTheme(controller.palette),
                  builder: _reduceMotion,
                  home: UncontrolledProviderScope(
                    container: controller,
                    child: SkinShopScreen(desktop: true),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Claim Fireside Christmas (recommended warmwoodStudy) while in spatialCinema.
        final Finder firesideCard = find.byKey(
          const ValueKey<String>(
            'skin-shop-item-${SkinShopCatalog.composerFiresideId}',
          ),
        );
        await tester.ensureVisible(firesideCard);
        await tester.tap(firesideCard);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-primary-action')),
        );
        await tester.pumpAndSettle();

        // Soft dialog appears; choose keep current theme first.
        expect(
          find.byKey(const ValueKey<String>('skin-shop-keep-theme-equip')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-keep-theme-equip')),
        );
        await tester.pumpAndSettle();

        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer),
          SkinShopCatalog.composerFiresideId,
        );
        expect(controller.colorScheme, ColorSchemeOption.spatialCinema);

        // Switch back to default, then equip Fireside again and choose switch theme.
        final Finder defaultCard = find.byKey(
          const ValueKey<String>(
            'skin-shop-item-${SkinShopCatalog.composerDefaultId}',
          ),
        );
        await tester.ensureVisible(defaultCard);
        await tester.tap(defaultCard);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-primary-action')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(firesideCard);
        await tester.tap(firesideCard);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-primary-action')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-switch-theme-equip')),
        );
        await tester.pumpAndSettle();

        expect(controller.colorScheme, ColorSchemeOption.warmwoodStudy);
        expect(
          controller.skins.equippedSkinIdFor(SkinSlot.composer),
          SkinShopCatalog.composerFiresideId,
        );
        expect(tester.takeException(), isNull);
      },
    );

    for (final double width in <double>[320, 390]) {
      testWidgets(
        'Mobile Mine opens Skin Shop cleanly without overflow at $width and removes it from Mobile Settings',
        (WidgetTester tester) async {
          SharedPreferences.setMockInitialValues(<String, Object>{});
          final ProviderContainer controller = _createController();
          addTearDown(controller.dispose);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.binding.setSurfaceSize(Size(width, 844));

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: controller,
              child: MaterialApp(
                builder: _reduceMotion,
                theme: AppTheme.buildTheme(controller.palette),
                home: MobileSettingsScreen(onOpenAbout: () {}),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey<String>('mobile-settings-skin-shop')),
            findsNothing,
          );

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: controller,
              child: Consumer(
                builder: (context, ref, _) {
                  ref.watch(appPaletteProvider);
                  ref.watch(skinShopProvider);
                  return UncontrolledProviderScope(
                    container: controller,
                    child: MaterialApp(
                      builder: _reduceMotion,
                      theme: AppTheme.buildTheme(controller.palette),
                      home: HomeScreen(onOpenAbout: () {}),
                    ),
                  );
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey<String>('mobile-tab-mine')));
          await tester.pumpAndSettle();

          final Finder skinRow = find.byKey(
            const ValueKey<String>('mobile-mine-skin-shop'),
          );
          await tester.scrollUntilVisible(
            skinRow,
            220,
            scrollable: find
                .descendant(
                  of: find.byKey(
                    const ValueKey<String>('mobile-mine-scroll'),
                  ),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(skinRow, findsOneWidget);

          await tester.tap(skinRow);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey<String>('skin-shop-screen')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey<String>('skin-shop-preview-stage')),
            findsOneWidget,
          );

          // Selecting Fireside or Frost & Snow in mobile Skin Shop mounts the
          // live compact surface without overflow.
          final Finder firesideCard = find.byKey(
            const ValueKey<String>(
              'skin-shop-item-${SkinShopCatalog.composerFiresideId}',
            ),
          );
          await tester.ensureVisible(firesideCard);
          await tester.tap(firesideCard);
          await tester.pumpAndSettle();
          final FiresideComposerSurface firesideShopSurface = tester
              .widget<FiresideComposerSurface>(
                find.byType(FiresideComposerSurface),
              );
          expect(firesideShopSurface.compact, isTrue);

          final Finder frostCard = find.byKey(
            const ValueKey<String>(
              'skin-shop-item-${SkinShopCatalog.composerFrostSnowId}',
            ),
          );
          await tester.ensureVisible(frostCard);
          await tester.tap(frostCard);
          await tester.pumpAndSettle();
          final FrostSnowComposerSurface shopSurface = tester
              .widget<FrostSnowComposerSurface>(
                find.byType(FrostSnowComposerSurface),
              );
          expect(shopSurface.compact, isTrue);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  testWidgets(
    'Sunlit pool previews only the background and leaves other slots alone',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _createController();
      addTearDown(controller.dispose);
      await controller.skins.equipSkin(
        SkinSlot.composer,
        SkinShopCatalog.composerSkyId,
      );
      final bubble = controller.skins.equippedSkinIdFor(SkinSlot.chatBubble);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          builder: _reduceMotion,
          home: UncontrolledProviderScope(
            container: controller,
            child: SkinShopScreen(
              initialSlot: SkinSlot.workspaceBackdrop,
              desktop: false,
            ),
          ),
        ),
      );
      final item = find.byKey(
        const ValueKey('skin-shop-item-${SkinShopCatalog.sunlitPoolId}'),
      );
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(find.byType(SunlitPoolScene), findsOneWidget);
      expect(
        find.byKey(const ValueKey('skin-shop-sandbox-input')),
        findsNothing,
      );
      final action = find.byKey(const ValueKey('skin-shop-primary-action'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final saved = SkinShopState.fromMap(
        controller.skins.skinShopState.toMap(),
      );
      expect(
        saved.equippedIdFor(SkinSlot.workspaceBackdrop),
        SkinShopCatalog.sunlitPoolId,
      );
      expect(
        saved.equippedIdFor(SkinSlot.composer),
        SkinShopCatalog.composerSkyId,
      );
      expect(saved.equippedIdFor(SkinSlot.chatBubble), bubble);
      expect(controller.skins.canClaimFreeSkin, isTrue);
    },
  );

  testWidgets(
    'Sunlit pool shader spans history, handles input and keeps the default composer',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _createController();
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await _loadBackdropFonts(tester);
      // Load the actual shader asset outside the fake animation clock.
      final program = await tester.runAsync(
        () => FragmentProgram.fromAsset(SunlitPoolScene.asset),
      );
      expect(program, isNotNull);
      await controller.skins.equipSkin(
        SkinSlot.workspaceBackdrop,
        SkinShopCatalog.sunlitPoolId,
      );
      controller.history.openGlobalAssistant();
      for (final wide in [true, false]) {
        tester.view.physicalSize = wide
            ? const Size(1000, 690)
            : const Size(390, 840);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              theme: AppTheme.buildTheme(controller.palette),
              builder: (_, child) => RepaintBoundary(
                key: const ValueKey('sky-capture'),
                child: child,
              ),
              home: wide
                  ? Scaffold(body: DesktopAssistantPane())
                  : AssistantChatScreen(useGlobalMode: true),
            ),
          ),
        );
        await tester.pump();
        final pool = find.byType(SunlitPoolScene);
        expect(pool, findsOneWidget);
        expect(find.byType(SkyScene), findsNothing);
        expect(find.byType(SkyComposerSurface), findsNothing);
        if (wide) {
          final history = find.byKey(
            const ValueKey('desktop-conversation-sidebar'),
          );
          expect(find.ancestor(of: history, matching: pool), findsOneWidget);
          expect(tester.widget<Material>(history).color, Colors.transparent);
        }
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(32, 140));
        await mouse.moveTo(const Offset(112, 142));
        await mouse.removePointer();
        await tester.tapAt(
          wide ? const Offset(145, 440) : const Offset(280, 555),
        );
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await _captureSky(tester, wide ? 'pool-wide' : 'pool-phone');
        await tester.enterText(
          find.byKey(const ValueKey('assistant-draft')),
          '泳池测试',
        );
        await tester.pump();
        expect(find.text('泳池测试'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    'Sky skins equip separately, restore and render on both assistant pages',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _createController();
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.physicalSize = const Size(1000, 690);
      await controller.skins.equipSkin(
        SkinSlot.composer,
        SkinShopCatalog.composerSkyId,
      );
      expect(
        controller.skins.equippedSkinIdFor(SkinSlot.workspaceBackdrop),
        SkinSlot.workspaceBackdrop.defaultSkinId,
      );
      await controller.skins.equipSkin(
        SkinSlot.workspaceBackdrop,
        SkinShopCatalog.noonSkyId,
      );
      expect(controller.skins.canClaimFreeSkin, isTrue);
      final saved = SkinShopState.fromMap(
        controller.skins.skinShopState.toMap(),
      );
      expect(
        saved.equippedIdFor(SkinSlot.composer),
        SkinShopCatalog.composerSkyId,
      );
      expect(
        saved.equippedIdFor(SkinSlot.workspaceBackdrop),
        SkinShopCatalog.noonSkyId,
      );
      controller.history.openGlobalAssistant();
      await _loadBackdropFonts(tester);
      for (final wide in [true, false]) {
        tester.view.physicalSize = wide
            ? const Size(1000, 690)
            : const Size(390, 840);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              theme: AppTheme.buildTheme(controller.palette),
              builder: (_, child) => RepaintBoundary(
                key: const ValueKey('sky-capture'),
                child: child,
              ),
              home: wide
                  ? Scaffold(body: DesktopAssistantPane())
                  : AssistantChatScreen(useGlobalMode: true),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(SkyScene), findsOneWidget);
        expect(find.byType(SkyComposerSurface), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('assistant-draft')),
          '适合晴朗周末的桌游有哪些？',
        );
        for (var i = 0; i < 24; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await _captureSky(tester, wide ? 'wide' : 'phone');
        if (wide) {
          final history = find.byKey(
            const ValueKey('desktop-conversation-sidebar'),
          );
          expect(
            find.ancestor(of: history, matching: find.byType(SkyScene)),
            findsOneWidget,
          );
          expect(tester.widget<Material>(history).color, Colors.transparent);
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(120, 186));
          await mouse.moveTo(const Offset(410, 209));
          await tester.pump(const Duration(milliseconds: 32));
          await mouse.removePointer();
          await controller.skins.equipSkin(
            SkinSlot.workspaceBackdrop,
            SkinSlot.workspaceBackdrop.defaultSkinId,
          );
          await tester.pump();
          expect(find.byType(SkyScene), findsNothing);
          expect(
            tester.widget<Material>(history).color,
            isNot(Colors.transparent),
          );
          expect(find.text('适合晴朗周末的桌游有哪些？'), findsOneWidget);
          await controller.skins.equipSkin(
            SkinSlot.workspaceBackdrop,
            SkinShopCatalog.noonSkyId,
          );
          await tester.pump();
        } else {
          await tester.tap(
            find.byKey(const ValueKey('assistant-conversations-trigger')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 450));
          expect(
            find.ancestor(
              of: find.byKey(const ValueKey('assistant-conversation-drawer')),
              matching: find.byType(SkyScene),
            ),
            findsOneWidget,
          );
          await _captureSky(tester, 'drawer');
          Navigator.of(
            tester.element(
              find.byKey(const ValueKey('assistant-conversation-drawer')),
            ),
          ).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 450));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
      await controller.skins.equipSkin(
        SkinSlot.workspaceBackdrop,
        SkinSlot.workspaceBackdrop.defaultSkinId,
      );
      expect(
        controller.skins.equippedSkinIdFor(SkinSlot.composer),
        SkinShopCatalog.composerSkyId,
      );
    },
  );

  testWidgets(
    'Sky sends launch from the action, preserve the draft and pause offscreen',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _createController();
      final draft = TextEditingController();
      addTearDown(controller.dispose);
      addTearDown(draft.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      await controller.skins.equipSkin(
        SkinSlot.composer,
        SkinShopCatalog.composerSkyId,
      );
      var sent = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: RepaintBoundary(
              key: const ValueKey('sky-capture'),
              child: Scaffold(
                body: SkyScene(
                  child: Align(
                    alignment: Alignment.center,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: AssistantComposer(
                        textController: draft,
                        useGlobalMode: true,
                        onSend: () async {
                          sent++;
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final input = find.byKey(const ValueKey('assistant-draft'));
      await tester.tap(input);
      await tester.pump();
      await tester.enterText(input, '打字时，光标旁升起一缕云');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.byKey(const ValueKey('assistant-composer-send')));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(sent, 1);
      expect(
        tester
            .widget<SkyComposerSurface>(find.byType(SkyComposerSurface))
            .sendPulse,
        1,
      );
      await _captureSky(tester, 'takeoff');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      tester.view.physicalSize = const Size(320, 720);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(draft.text, '打字时，光标旁升起一缕云');
      expect(tester.takeException(), isNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      try {
        await tester.pump(const Duration(seconds: 1));
        // Riverpod registers passive callbacks on every frame. Only an
        // active ticker requests another frame while the app is inactive.
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.hasScheduledFrame, isFalse);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Sky backdrop preview supports independent equip and reduced motion',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _createController();
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          builder: _reduceMotion,
          home: UncontrolledProviderScope(
            container: controller,
            child: SkinShopScreen(
              initialSlot: SkinSlot.workspaceBackdrop,
              desktop: false,
            ),
          ),
        ),
      );
      final item = find.byKey(
        const ValueKey('skin-shop-item-${SkinShopCatalog.noonSkyId}'),
      );
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(find.byType(SkyScene), findsOneWidget);
      final action = find.byKey(const ValueKey('skin-shop-primary-action'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(
        controller.skins.equippedSkinIdFor(SkinSlot.workspaceBackdrop),
        SkinShopCatalog.noonSkyId,
      );
      expect(
        controller.skins.equippedSkinIdFor(SkinSlot.composer),
        SkinSlot.composer.defaultSkinId,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Amalfi previews, equips and keeps the editor across viewport changes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _createController();
      final draft = TextEditingController();
      addTearDown(controller.dispose);
      addTearDown(draft.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      var sent = 0;
      var micTaps = 0;
      final motion = ValueNotifier(false);
      addTearDown(motion.dispose);
      if (Platform.environment.containsKey('AMALFI_CAPTURE_DIR')) {
        await tester.runAsync(() async {
          await (FontLoader('Noto Sans SC')..addFont(
                rootBundle.load('assets/fonts/NotoSansSC-Variable.ttf'),
              ))
              .load();
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
        });
      }

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            builder: (context, child) => ValueListenableBuilder(
              valueListenable: motion,
              builder: (context, enabled, _) => enabled
                  ? MediaQuery(data: MediaQuery.of(context), child: child!)
                  : _reduceMotion(context, child),
            ),
            home: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 760;
                return Scaffold(
                  appBar: AppBar(
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => UncontrolledProviderScope(
                              container: controller,
                              child: SkinShopScreen(desktop: wide),
                            ),
                          ),
                        ),
                        child: const Text('皮肤商店'),
                      ),
                    ],
                  ),
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: RepaintBoundary(
                      key: const ValueKey('amalfi-capture'),
                      child: ColoredBox(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 38),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 750),
                            child: AssistantComposer(
                              textController: draft,
                              useGlobalMode: true,
                              desktop: wide,
                              workbench: wide,
                              keyboardVisible:
                                  !wide &&
                                  View.of(context).viewInsets.bottom > 0,
                              onMicTap: wide
                                  ? null
                                  : () async {
                                      micTaps++;
                                    },
                              onSend: () async {
                                sent++;
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('皮肤商店'));
      await tester.pumpAndSettle();
      final card = find.byKey(
        const ValueKey('skin-shop-item-${SkinShopCatalog.composerAmalfiId}'),
      );
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.byType(AmalfiComposerSurface), findsOneWidget);
      final preview = find.byKey(const ValueKey('skin-shop-sandbox-input'));
      await tester.enterText(preview, '试玩海浪');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(preview).controller!.text, isEmpty);
      final equip = find.byKey(const ValueKey('skin-shop-primary-action'));
      await tester.ensureVisible(equip);
      await tester.tap(equip);
      await tester.pumpAndSettle();
      expect(
        controller.skins.equippedSkinIdFor(SkinSlot.composer),
        SkinShopCatalog.composerAmalfiId,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      final surface = find.byType(AmalfiComposerSurface);
      final field = find.byKey(const ValueKey('assistant-draft'));
      expect(tester.widget<AmalfiComposerSurface>(surface).compact, isFalse);
      await tester.enterText(field, '有什么适合周末聚会的合作桌游？');
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      final sendButton = find.byKey(const ValueKey('desktop-composer-send'));
      expect(
        tester.getRect(surface).right - tester.getRect(sendButton).right,
        lessThan(32),
      );
      await _captureAmalfi(tester, 'wide');
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(tester.widget<AmalfiComposerSurface>(surface).compact, isTrue);
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editor),
      );
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(draft.text, '有什么适合周末聚会的合作桌游？');
      await _captureAmalfi(tester, 'narrow');
      draft.clear();
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(field).dy,
        lessThanOrEqualTo(
          tester
              .getTopLeft(
                find.byKey(const ValueKey('assistant-context-button')),
              )
              .dy,
        ),
      );
      await _captureAmalfi(tester, 'narrow-empty');
      await tester.tap(find.byIcon(Icons.mic_none_rounded));
      expect(micTaps, 1);
      tester.view.viewInsets = const FakeViewPadding(bottom: 310);
      await tester.enterText(field, '规则问题\n如何计分？');
      await tester.pumpAndSettle();
      expect(
        tester.widget<AmalfiComposerSurface>(surface).keyboardOpen,
        isTrue,
      );

      expect(
        tester.getSize(find.byKey(const ValueKey('assistant-composer-send'))),
        const Size.square(48),
      );
      await _captureAmalfi(tester, 'narrow-ime');
      await tester.tap(find.byKey(const ValueKey('assistant-composer-send')));
      expect(sent, 1);
      tester.view.physicalSize = const Size(320, 740);
      await tester.enterText(field, '规则问题\n' * 10);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-expand-draft')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      tester.view.physicalSize = const Size(390, 844);
      await tester.enterText(field, '有什么适合周末聚会的合作桌游？');
      await tester.pumpAndSettle();
      final restingBounds = tester.getRect(surface);
      final sendBounds = tester.getRect(
        find.byKey(const ValueKey('assistant-composer-send')),
      );
      ScaffoldMessenger.of(tester.element(surface)).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      motion.value = true;
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final rim = restingBounds.bottomLeft + const Offset(70, -5);
      expect(
        tester.hitTestOnBinding(rim).path.map((entry) => entry.target),
        contains(tester.renderObject(surface)),
      );
      await mouse.addPointer(location: rim);
      await mouse.moveTo(rim + const Offset(5, 0));
      await tester.pump(const Duration(milliseconds: 80));
      await mouse.moveTo(rim + const Offset(110, 0));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 17));
      }
      await _captureAmalfi(tester, 'hover');
      // Small individual browser events should still build a visible wake.
      for (var i = 1; i <= 60; i++) {
        await mouse.moveTo(rim + Offset(110.0 + i, 0));
        if (i % 4 == 0) {
          await tester.pump(const Duration(milliseconds: 17));
        }
      }
      await _captureAmalfi(tester, 'slow-hover');
      await mouse.removePointer();
      for (var i = 0; i < 48; i++) {
        if (i == 34 || i == 40) {
          await tester.tap(
            find.byKey(const ValueKey('assistant-composer-send')),
          );
        }
        await tester.pump(const Duration(milliseconds: 17));
      }
      expect(sent, 3);
      expect(tester.getRect(surface), restingBounds);
      expect(
        tester.getRect(find.byKey(const ValueKey('assistant-composer-send'))),
        sendBounds,
      );
      await _captureAmalfi(tester, 'surge');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Amalfi pauses the water animation behind another route', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: Center(
            child: AmalfiComposerSurface(
              focused: false,
              sendPulse: 0,
              child: const SizedBox(width: 600, height: 100),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.hasRunningAnimations, isTrue);
    final waterSurface = find.byType(AmalfiComposerSurface);
    final edge = tester.getBottomLeft(waterSurface) + const Offset(4, -6);
    final gesture = await tester.startGesture(edge);
    for (var i = 1; i <= 8; i++) {
      await tester.pump(const Duration(milliseconds: 70));
      await gesture.moveTo(edge + Offset(i * 74.0, 0));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('Another route')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.hasRunningAnimations, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
  });
}

Future<void> _captureAmalfi(WidgetTester tester, String variant) async {
  final path = Platform.environment['AMALFI_CAPTURE_DIR'];
  if (path == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('amalfi-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final png = await image.toByteData(format: ImageByteFormat.png);
      await Directory(path).create(recursive: true);
      await File(
        '$path/amalfi-$variant.png',
      ).writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> _loadBackdropFonts(WidgetTester tester) async {
  if (Platform.environment.containsKey('SKY_CAPTURE_DIR')) {
    await tester.runAsync(() async {
      await (FontLoader('Noto Sans SC')
            ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Variable.ttf')))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
  }
}

Future<void> _captureSky(WidgetTester tester, String variant) async {
  final path = Platform.environment['SKY_CAPTURE_DIR'];
  if (path == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('sky-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final png = await image.toByteData(format: ImageByteFormat.png);
      await Directory(path).create(recursive: true);
      await File('$path/$variant.png').writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
