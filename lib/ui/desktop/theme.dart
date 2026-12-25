import 'package:flutter/material.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/palette_registry.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/color_scheme_option.dart';
import '../shared/community/community_emoji_font.dart';

/// Design tokens for the Warmwood Study desktop theme.
abstract final class DesktopColors {
  static const background = Color(0xFFFFFCF7);
  // Median RGB of the current castle artwork's top 5%: (252, 239, 217).
  static const sidebar = Color(0xFFFCEFD9);
  static const card = Color(0xFFFFFEFC);
  static const text = Color(0xFF171412);
  static const secondaryText = Color(0xFF7D756D);
  static const brown = Color(0xFF9B5435);
  static const orange = Color(0xFFFF6846);
  static const orange2 = Color(0xFFFF9A58);
  static const line = Color(0x12A76D48);
  static const soft = Color(0xFFF8F3EC);
}

final _warmwoodDesktopTheme = _buildWarmwoodDesktopTheme();

/// Desktop presentation for the persisted Warmwood Study theme.
ThemeData buildDesktopTheme({AppPalette? activePalette}) {
  if (activePalette?.scheme == ColorSchemeOption.spatialCinema) {
    return AppTheme.buildTheme(activePalette!);
  }
  return _warmwoodDesktopTheme;
}

ThemeData _buildWarmwoodDesktopTheme() {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: DesktopColors.orange,
    brightness: Brightness.light,
  );
  const palette = PaletteRegistry.warmwoodStudy;
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    fontFamily: 'Noto Sans SC',
    fontFamilyFallback: kCommunityEmojiFontFallback,
  );
  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
  final theme = base.copyWith(
    scaffoldBackgroundColor: DesktopColors.background,
    colorScheme: colorScheme,
    textTheme: base.textTheme.apply(
      fontFamily: 'Noto Sans SC',
      fontFamilyFallback: kCommunityEmojiFontFallback,
      bodyColor: DesktopColors.text,
      displayColor: DesktopColors.text,
    ),
    primaryTextTheme: base.primaryTextTheme.apply(
      fontFamily: 'Noto Sans SC',
      fontFamilyFallback: kCommunityEmojiFontFallback,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: DesktopColors.soft,
      hintStyle: base.textTheme.bodyMedium?.copyWith(
        color: DesktopColors.secondaryText,
      ),
      labelStyle: base.textTheme.bodyMedium?.copyWith(
        color: DesktopColors.secondaryText,
      ),
      prefixIconColor: DesktopColors.secondaryText,
      suffixIconColor: DesktopColors.secondaryText,
      border: inputBorder(DesktopColors.line),
      enabledBorder: inputBorder(DesktopColors.line),
      disabledBorder: inputBorder(DesktopColors.line),
      focusedBorder: inputBorder(DesktopColors.orange, 1.2),
      errorBorder: inputBorder(colorScheme.error),
      focusedErrorBorder: inputBorder(colorScheme.error, 1.2),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: DesktopColors.card,
      surfaceTintColor: Colors.transparent,
      shadowColor: palette.shadow.withValues(alpha: 0.22),
      elevation: 6,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.outline.withValues(alpha: 0.85)),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(DesktopColors.card),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF3F3934),
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: base.textTheme.bodySmall?.copyWith(color: Colors.white),
      waitDuration: const Duration(milliseconds: 350),
    ),
    snackBarTheme: SnackBarThemeData(
      dismissDirection: DismissDirection.horizontal,
      showCloseIcon: true,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentTextStyle: base.textTheme.bodyMedium?.copyWith(
        color: Colors.white,
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[AppPaletteThemeExtension(palette)],
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: DesktopColors.orange.withValues(alpha: .16),
    dividerColor: DesktopColors.line,
  );
  return ThemeData.localize(theme, theme.typography.englishLike);
}

/// Shared desktop panes adapt semantic colors to Spatial Cinema while the
/// Warmwood Study shell keeps its own visual tokens.
DesktopRoleColors desktopColors(BuildContext context) {
  final palette = Theme.of(
    context,
  ).extension<AppPaletteThemeExtension>()?.palette;
  return DesktopRoleColors(
    (palette?.scheme == ColorSchemeOption.spatialCinema) ? palette : null,
  );
}

class DesktopRoleColors {
  const DesktopRoleColors(this.palette);
  final AppPalette? palette;
  Color get background => palette?.pageBackground ?? DesktopColors.background;
  Color get sidebar => palette?.surfaceContainer ?? DesktopColors.sidebar;
  Color get card => palette?.surface ?? DesktopColors.card;
  Color get text => palette?.textPrimary ?? DesktopColors.text;
  Color get secondaryText =>
      palette?.textSecondary ?? DesktopColors.secondaryText;
  Color get brown => palette?.secondary ?? DesktopColors.brown;
  Color get orange => palette?.primary ?? DesktopColors.orange;
  Color get orange2 => palette?.primary ?? DesktopColors.orange2;
  Color get line =>
      palette == null ? DesktopColors.line : const Color(0xFF353B47);
  Color get soft => palette?.inputSurface ?? DesktopColors.soft;
}

enum DesktopToneRole {
  card,
  soft,
  selected,
  text,
  secondary,
  primary,
  outline,
  warning,
  success,
  error,
  shadow,
  line,
}

Color desktopTone(BuildContext context, Color warmwood, DesktopToneRole role) {
  final palette = Theme.of(
    context,
  ).extension<AppPaletteThemeExtension>()?.palette;
  if (palette == null || palette.scheme != ColorSchemeOption.spatialCinema) {
    return warmwood;
  }
  return switch (role) {
    DesktopToneRole.card => palette.surface,
    DesktopToneRole.soft => palette.inputSurface,
    DesktopToneRole.selected => palette.primaryContainer,
    DesktopToneRole.text => palette.textPrimary,
    DesktopToneRole.secondary => palette.textSecondary,
    DesktopToneRole.primary => palette.primary,
    DesktopToneRole.outline => palette.outline,
    DesktopToneRole.warning => palette.warning,
    DesktopToneRole.success => palette.success,
    DesktopToneRole.error => palette.error,
    DesktopToneRole.shadow => palette.shadow.withValues(alpha: warmwood.a),
    DesktopToneRole.line => palette.outline.withValues(alpha: .28),
  };
}
