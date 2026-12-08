import 'package:app_core/settings_ui.dart';
import 'package:board_game_agent/ui/shared/skin_shop_kit/skin_shop_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget wrap(Widget child, {Brightness brightness = Brightness.light}) {
    final ThemeData theme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
    );
    return MaterialApp(
      theme: theme,
      home: SettingsKitScope(
        style: SettingsKitStyle.fromTheme(theme),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
  }

  testWidgets(
    'SkinShopWalletBanner fires check-in and reflects checked state',
    (WidgetTester tester) async {
      int checkIns = 0;
      await tester.pumpWidget(
        wrap(
          SkinShopWalletBanner(
            coinsLabel: '50 金币',
            freeClaimLabel: '首款免费任选',
            streakLabel: '每日签到 +50 金币',
            checkInButtonKey: const ValueKey<String>('checkin-btn'),
            checkInButtonLabel: '每日签到 +50',
            checkedInToday: false,
            onCheckIn: () => checkIns++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('50 金币'), findsOneWidget);
      expect(find.text('首款免费任选'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('checkin-btn')));
      await tester.pumpAndSettle();
      expect(checkIns, 1);

      await tester.pumpWidget(
        wrap(
          const SkinShopWalletBanner(
            coinsLabel: '100 金币',
            checkInButtonKey: ValueKey<String>('checkin-btn'),
            checkInButtonLabel: '今日已签',
            checkedInToday: true,
            onCheckIn: null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('今日已签'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SkinShopPreviewStage switches backdrop and invokes primary action',
    (WidgetTester tester) async {
      bool previewDark = false;
      int actions = 0;
      final SkinShopItemViewData item = SkinShopItemViewData(
        id: 'fireside',
        slotId: 'composer',
        name: '壁炉圣诞夜',
        tagline: '暖色壁炉光效预览',
        priceCoins: 200,
        owned: false,
        equipped: false,
        freeClaimAvailable: true,
        badgeLabel: '限定动效',
        recommendedThemeLabel: '推荐 · 暖木书房',
        thumbnailBuilder: (_) => const SizedBox.expand(),
        stagePreviewBuilder: (_, bool dark) =>
            Text(dark ? 'DARK-PREVIEW' : 'LIGHT-PREVIEW'),
      );

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return SkinShopPreviewStage(
                item: item,
                previewDark: previewDark,
                onPreviewDarkChanged: (bool value) =>
                    setState(() => previewDark = value),
                lightStageLabel: '暖木背景',
                darkStageLabel: '影院背景',
                actionKey: const ValueKey<String>('stage-cta'),
                actionLabel: '免费领取',
                actionPrimary: true,
                onAction: () => actions++,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('LIGHT-PREVIEW'), findsOneWidget);
      final AnimatedContainer stageBox = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey<String>('skin-shop-preview-stage')),
      );
      expect(stageBox.clipBehavior, Clip.antiAlias);
      await tester.tap(find.text('影院背景'));
      await tester.pumpAndSettle();
      expect(find.text('DARK-PREVIEW'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('stage-cta')));
      await tester.pumpAndSettle();
      expect(actions, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SkinShopGrid renders items cleanly across narrow and wide widths',
    (WidgetTester tester) async {
      String selected = 'a';
      final List<SkinShopItemViewData> items = <SkinShopItemViewData>[
        SkinShopItemViewData(
          id: 'a',
          slotId: 'composer',
          name: '默认极简',
          tagline: '原生外观',
          priceCoins: 0,
          owned: true,
          equipped: true,
          freeClaimAvailable: false,
          recommendedThemeLabel: '全主题适配',
          thumbnailBuilder: (_) => const ColoredBox(color: Color(0xFFF2EAE0)),
          stagePreviewBuilder: (_, _) => const SizedBox.shrink(),
        ),
        SkinShopItemViewData(
          id: 'b',
          slotId: 'composer',
          name: '壁炉圣诞夜',
          tagline: '暖色动效',
          priceCoins: 200,
          owned: false,
          equipped: false,
          freeClaimAvailable: true,
          recommendedThemeLabel: '推荐 · 暖木书房',
          thumbnailBuilder: (_) => const ColoredBox(color: Color(0xFFFDE8D4)),
          stagePreviewBuilder: (_, _) => const SizedBox.shrink(),
        ),
        SkinShopItemViewData(
          id: 'c',
          slotId: 'composer',
          name: '影院星轨',
          tagline: '深色星红',
          priceCoins: 200,
          owned: false,
          equipped: false,
          freeClaimAvailable: false,
          recommendedThemeLabel: '推荐 · 空间影院',
          thumbnailBuilder: (_) => const ColoredBox(color: Color(0xFF151618)),
          stagePreviewBuilder: (_, _) => const SizedBox.shrink(),
        ),
      ];

      for (final double width in <double>[320, 760]) {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(Size(width, 720));
        await tester.pumpWidget(
          wrap(
            Padding(
              padding: const EdgeInsets.all(16),
              child: SkinShopGrid(
                items: items,
                selectedItemId: selected,
                onSelectItem: (String id) => selected = id,
                equippedLabel: '使用中',
                ownedLabel: '已拥有',
                freeLabel: '首款免费',
                priceLabelBuilder: (int coins) => '$coins 金币',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('使用中'), findsOneWidget);
        expect(find.text('首款免费'), findsOneWidget);
        expect(find.text('200 金币'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('skin-shop-item-b')),
        );
        await tester.pumpAndSettle();
        expect(selected, 'b');
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'SkinShopEmptySlotCard and showSkinThemeRecommendationDialog work cleanly',
    (WidgetTester tester) async {
      SkinThemeMismatchChoice? choice;
      await tester.pumpWidget(
        wrap(
          Column(
            children: <Widget>[
              const SkinShopEmptySlotCard(
                icon: Icons.chat_bubble_outline_rounded,
                title: '对话气泡皮肤筹备中',
                description: '预留独立槽位',
                badgeLabel: '即将开放',
              ),
              Builder(
                builder: (BuildContext context) {
                  return TextButton(
                    key: const ValueKey<String>('open-dialog'),
                    onPressed: () async {
                      choice = await showSkinThemeRecommendationDialog(
                        context: context,
                        title: '搭配主题建议',
                        message: '建议搭配暖木书房',
                        switchAndEquipLabel: '切换并使用',
                        keepAndEquipLabel: '保持当前主题',
                      );
                    },
                    child: const Text('Open'),
                  );
                },
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('对话气泡皮肤筹备中'), findsOneWidget);
      expect(find.text('即将开放'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('open-dialog')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('skin-shop-keep-theme-equip')),
      );
      await tester.pumpAndSettle();
      expect(choice, SkinThemeMismatchChoice.keepThemeAndEquip);

      await tester.tap(find.byKey(const ValueKey<String>('open-dialog')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('skin-shop-switch-theme-equip')),
      );
      await tester.pumpAndSettle();
      expect(choice, SkinThemeMismatchChoice.switchThemeAndEquip);
      expect(tester.takeException(), isNull);
    },
  );
}
