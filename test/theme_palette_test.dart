import 'package:board_game_agent/ui/desktop/theme.dart';
import 'package:board_game_agent/ui/shared/assistant/desktop_assistant_colors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/core/theme/app_palette.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';

void main() {
  testWidgets(
    'main and assistant themes stay equal for every palette and contrast',
    (tester) async {
      for (final scheme in ColorSchemeOption.values) {
        final palette = PaletteRegistry.of(scheme);
        expect(
          AppTheme.buildTheme(palette),
          same(AppTheme.buildTheme(palette)),
        );
        final theme = buildDesktopTheme(activePalette: palette);
        expect(theme, same(buildDesktopTheme(activePalette: palette)));
        for (final highContrast in [false, true]) {
          await tester.pumpWidget(
            Theme(
              data: theme,
              child: MediaQuery(
                data: MediaQueryData(highContrast: highContrast),
                child: Builder(
                  builder: (context) {
                    final first = DesktopAssistantColors.palette(context);
                    final second = DesktopAssistantColors.palette(context);
                    expect(identical(first, second), isFalse);
                    expect(first, second);
                    expect(first.hashCode, second.hashCode);
                    expect(
                      AppPaletteThemeExtension(first),
                      AppPaletteThemeExtension(second),
                    );
                    expect(
                      AppPaletteThemeExtension(first).hashCode,
                      AppPaletteThemeExtension(second).hashCode,
                    );
                    expect(
                      AppTheme.buildTheme(first),
                      same(AppTheme.buildTheme(second)),
                    );
                    expect(
                      DesktopAssistantColors.theme(context),
                      DesktopAssistantColors.theme(context),
                    );
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  test(
    'only the two supported themes are persisted and unknown codes use the default',
    () async {
      for (final code in [
        'sunset_coast',
        'classic',
        '夜幕棋局',
        'Midnight Table',
        'cinema',
        '影院',
      ]) {
        expect(ColorSchemeOptionX.fromCode(code), defaultColorScheme);
      }
      SharedPreferences.setMockInitialValues({});
      final prefs = PreferencesService();
      expect(ColorSchemeOption.values, [
        ColorSchemeOption.warmwoodStudy,
        ColorSchemeOption.spatialCinema,
      ]);
      for (final scheme in ColorSchemeOption.values) {
        await prefs.saveColorScheme(scheme);
        expect(await PreferencesService().loadColorScheme(), scheme);
      }
    },
  );

  test(
    'secondary containers remain distinct and secondary text stays readable',
    () {
      for (final option in ColorSchemeOption.values) {
        final palette = PaletteRegistry.of(option);
        expect(
          _contrast(palette.surfaceContainer, palette.pageBackground),
          greaterThanOrEqualTo(1.12),
        );
        expect(
          _contrast(palette.outline, palette.surface),
          greaterThanOrEqualTo(1.5),
        );
        for (final background in [
          palette.surface,
          palette.surfaceContainer,
          palette.surfaceVariant,
        ]) {
          expect(
            _contrast(palette.textSecondary, background),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    },
  );
  test('all skins expose the same semantic palette contract', () {
    for (final ColorSchemeOption option in ColorSchemeOption.values) {
      final AppPalette palette = PaletteRegistry.of(option);
      expect(palette.scheme, option);
      expect(palette.pageBackground.a, greaterThan(0));
      expect(palette.surface.a, greaterThan(0));
      expect(palette.surfaceContainer.a, greaterThan(0));
      expect(palette.surfaceVariant.a, greaterThan(0));
      expect(palette.inputSurface.a, greaterThan(0));
      expect(palette.textPrimary.a, greaterThan(0));
      expect(palette.textSecondary.a, greaterThan(0));
      expect(palette.outline.a, greaterThan(0));
      expect(palette.primary.a, greaterThan(0));
      expect(palette.primaryContainer.a, greaterThan(0));
      expect(palette.secondary.a, greaterThan(0));
      expect(palette.secondaryContainer.a, greaterThan(0));
      expect(palette.success.a, greaterThan(0));
      expect(palette.warning.a, greaterThan(0));
      expect(palette.error.a, greaterThan(0));
      expect(
        _contrast(palette.primary, palette.onPrimary),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.primaryContainer, palette.onPrimaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.secondary, palette.onSecondary),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.secondaryContainer, palette.onSecondaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.surface, palette.textPrimary),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.surfaceContainer, palette.textPrimary),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.success, palette.onSuccess),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.warning, palette.onWarning),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.error, palette.onError),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test('color scheme codes expose the supported themes', () {
    expect(defaultColorScheme, ColorSchemeOption.warmwoodStudy);
    expect(ColorSchemeOption.values, [
      ColorSchemeOption.warmwoodStudy,
      ColorSchemeOption.spatialCinema,
    ]);
    expect(ColorSchemeOption.spatialCinema.code, 'spatial_cinema');
    expect(ColorSchemeOption.warmwoodStudy.code, 'warmwood_study');
    expect(
      ColorSchemeOptionX.fromCode('spatial_cinema'),
      ColorSchemeOption.spatialCinema,
    );
    expect(
      ColorSchemeOptionX.fromCode('warmwood_study'),
      ColorSchemeOption.warmwoodStudy,
    );
    expect(
      ColorSchemeOptionX.fromCode('removed_theme'),
      ColorSchemeOption.warmwoodStudy,
    );
    expect(PaletteRegistry.spatialCinema.nameZh, '空间影院');
    expect(PaletteRegistry.spatialCinema.nameEn, 'Spatial Cinema');
    for (final code in ['spatial_cinema', '空间影院']) {
      expect(
        ColorSchemeOptionX.fromCode(code),
        ColorSchemeOption.spatialCinema,
      );
    }
    expect(
      AppCopy(
        AppLanguage.zhHans,
      ).colorSchemeName(ColorSchemeOption.spatialCinema),
      '空间影院',
    );
    expect(
      AppCopy(AppLanguage.en).colorSchemeName(ColorSchemeOption.spatialCinema),
      'Spatial Cinema',
    );
  });

  test(
    'missing theme defaults to warmwood without replacing saved choices',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(
        await PreferencesService().loadColorScheme(),
        ColorSchemeOption.warmwoodStudy,
      );

      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_language': 'zh',
      });
      expect(
        await PreferencesService().loadColorScheme(),
        ColorSchemeOption.warmwoodStudy,
      );

      SharedPreferences.setMockInitialValues(<String, Object>{
        'color_scheme': 'classic',
      });
      expect(await PreferencesService().loadColorScheme(), defaultColorScheme);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'color_scheme': 'cinema',
      });
      expect(await PreferencesService().loadColorScheme(), defaultColorScheme);
      await PreferencesService().saveColorScheme(
        ColorSchemeOption.spatialCinema,
      );
      expect(
        (await SharedPreferences.getInstance()).getString('color_scheme'),
        'spatial_cinema',
      );
    },
  );

  testWidgets('existing routes receive the active palette through ThemeData', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<AppPalette> activePalette = ValueNotifier(
      PaletteRegistry.spatialCinema,
    );

    await tester.pumpWidget(
      ValueListenableBuilder<AppPalette>(
        valueListenable: activePalette,
        builder: (context, palette, _) {
          return MaterialApp(
            theme: AppTheme.buildTheme(palette),
            home: Builder(
              builder: (context) {
                final AppPalette inherited = AppPalette.of(context);
                return Scaffold(
                  body: ColoredBox(
                    key: const ValueKey<String>('theme-background'),
                    color: inherited.pageBackground,
                  ),
                );
              },
            ),
          );
        },
      ),
    );

    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey<String>('theme-background')),
          )
          .color,
      PaletteRegistry.spatialCinema.pageBackground,
    );
    expect(
      AppTheme.buildTheme(
        PaletteRegistry.spatialCinema,
      ).bottomSheetTheme.backgroundColor,
      PaletteRegistry.spatialCinema.surface,
    );

    activePalette.value = PaletteRegistry.spatialCinema;
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey<String>('theme-background')),
          )
          .color,
      PaletteRegistry.spatialCinema.pageBackground,
    );
    expect(
      AppTheme.buildTheme(
        PaletteRegistry.spatialCinema,
      ).bottomSheetTheme.backgroundColor,
      PaletteRegistry.spatialCinema.surface,
    );

    activePalette.value = PaletteRegistry.warmwoodStudy;
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey<String>('theme-background')),
          )
          .color,
      PaletteRegistry.warmwoodStudy.pageBackground,
    );

    activePalette.dispose();
  });

  test(
    'switchTheme visually distinguishes disabled switches in every theme',
    () {
      for (final option in ColorSchemeOption.values) {
        final palette = PaletteRegistry.of(option);
        final switchTheme = AppTheme.buildTheme(palette).switchTheme;
        const enabledSelected = <WidgetState>{WidgetState.selected};
        const enabledUnselected = <WidgetState>{};
        const disabledSelected = <WidgetState>{
          WidgetState.disabled,
          WidgetState.selected,
        };
        const disabledUnselected = <WidgetState>{WidgetState.disabled};

        expect(
          switchTheme.trackColor?.resolve(enabledSelected),
          palette.primary,
        );
        expect(
          switchTheme.thumbColor?.resolve(enabledSelected),
          palette.onPrimary,
        );
        expect(
          switchTheme.trackColor?.resolve(enabledUnselected),
          palette.disabledBackground,
        );
        expect(
          switchTheme.thumbColor?.resolve(enabledUnselected),
          palette.disabledForeground,
        );

        final disabledSelectedTrack = switchTheme.trackColor?.resolve(
          disabledSelected,
        );
        final disabledSelectedThumb = switchTheme.thumbColor?.resolve(
          disabledSelected,
        );
        final disabledUnselectedTrack = switchTheme.trackColor?.resolve(
          disabledUnselected,
        );
        final disabledUnselectedThumb = switchTheme.thumbColor?.resolve(
          disabledUnselected,
        );

        expect(disabledSelectedTrack, isNot(palette.primary));
        expect(disabledSelectedThumb, isNot(palette.onPrimary));
        expect(disabledSelectedTrack, isNot(disabledUnselectedTrack));
        expect(disabledSelectedThumb, isNot(disabledUnselectedThumb));
        expect(
          switchTheme.trackOutlineColor?.resolve(disabledSelected)?.a,
          lessThan(switchTheme.trackOutlineColor!.resolve(enabledSelected)!.a),
        );
      }
    },
  );
}

double _contrast(Color first, Color second) {
  final double a = first.computeLuminance();
  final double b = second.computeLuminance();
  return (a > b ? a + 0.05 : b + 0.05) / (a > b ? b + 0.05 : a + 0.05);
}
