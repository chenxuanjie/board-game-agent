import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';

/// The desktop workbench's neutral surfaces, scoped to the assistant.
abstract final class DesktopAssistantColors {
  static Color rail(BuildContext context) =>
      _dark(context) ? const Color(0xFF171917) : const Color(0xFFF2EFE8);

  static Color inspector(BuildContext context) =>
      _dark(context) ? const Color(0xFF131513) : const Color(0xFFF8F6F1);

  /// Shared header height across the left sidebar, chat canvas, and right
  /// inspector so the horizontal 1px hairline stays continuous even under
  /// large system text scaling.
  static double headerHeight(BuildContext context) =>
      math.max(52.0, MediaQuery.textScalerOf(context).scale(24.0) + 26.0);

  static bool _dark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static ThemeData theme(BuildContext context) {
    final theme = Theme.of(context);
    final colors = palette(context);
    final dark = _dark(context);
    final hover = colors.textPrimary.withValues(alpha: dark ? .08 : .05);
    final highlight = colors.textPrimary.withValues(alpha: dark ? .12 : .08);
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: color, width: width),
        );
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        primary: colors.primary,
        onPrimary: colors.onPrimary,
        primaryContainer: colors.primaryContainer,
        onPrimaryContainer: colors.onPrimaryContainer,
        surface: colors.surface,
        onSurface: colors.textPrimary,
        surfaceContainerHighest: colors.surfaceVariant,
        outline: colors.outline,
        outlineVariant: colors.outline,
      ),
      hoverColor: hover,
      highlightColor: highlight,
      focusColor: colors.focusRing.withValues(alpha: .14),
      dividerColor: colors.outline,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colors.focusRing,
        selectionColor: colors.focusRing.withValues(alpha: dark ? .28 : .18),
        selectionHandleColor: colors.focusRing,
      ),
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: colors.surface,
        hintStyle: theme.textTheme.bodyMedium?.copyWith(
          color: colors.textSecondary,
        ),
        border: border(colors.outline),
        enabledBorder: border(colors.outline),
        disabledBorder: border(colors.outline),
        focusedBorder: border(colors.focusRing, 1.2),
      ),
      extensions: [
        ...theme.extensions.values.where((e) => e is! AppPaletteThemeExtension),
        AppPaletteThemeExtension(colors),
      ],
      textTheme: theme.textTheme.apply(
        bodyColor: colors.textPrimary,
        displayColor: colors.textPrimary,
      ),
    );
  }

  static AppPalette palette(BuildContext context) {
    final base = AppPalette.of(context);
    final dark = _dark(context);
    final ink = dark ? const Color(0xFFF2F2EE) : const Color(0xFF1C1917);
    final surface = dark ? const Color(0xFF1A1C19) : Colors.white;
    final active = dark ? const Color(0xFF222520) : const Color(0xFFEFECE5);
    final accent = dark ? const Color(0xFFEF6448) : const Color(0xFFDF5A3C);
    return AppPalette(
      scheme: base.scheme,
      nameZh: base.nameZh,
      nameEn: base.nameEn,
      pageBackground: dark ? const Color(0xFF101110) : const Color(0xFFFCFBF9),
      surface: surface,
      surfaceContainer: dark
          ? const Color(0xFF141614)
          : const Color(0xFFF6F3EC),
      surfaceVariant: dark ? active : const Color(0xFFE9E4DA),
      inputSurface: surface,
      textPrimary: ink,
      textSecondary: dark ? const Color(0xFF9CA096) : const Color(0xFF6F6862),
      outline: (dark ? Colors.white : ink).withValues(
        alpha: MediaQuery.highContrastOf(context) ? .42 : (dark ? .08 : .075),
      ),
      primary: dark ? const Color(0xFFFF9A85) : const Color(0xFFB54128),
      primaryContainer: active,
      onPrimary: dark ? const Color(0xFF1C1412) : Colors.white,
      onPrimaryContainer: ink,
      secondary: base.secondary,
      secondaryContainer: active,
      onSecondary: base.onSecondary,
      onSecondaryContainer: ink,
      success: base.success,
      onSuccess: base.onSuccess,
      warning: base.warning,
      onWarning: base.onWarning,
      error: base.error,
      onError: base.onError,
      focusRing: accent,
      disabledForeground: dark
          ? const Color(0xFF9CA096)
          : const Color(0xFF6F6862),
      disabledBackground: active,
      shadow: Colors.black,
    );
  }
}
