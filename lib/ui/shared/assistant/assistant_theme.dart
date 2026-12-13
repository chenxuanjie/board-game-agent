import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantAppearance, AssistantLocalizations;
import 'package:flutter/widgets.dart' show Locale;

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';

extension AssistantPalette on AppPalette {
  AssistantAppearance get assistantAppearance => AssistantAppearance(
    background: pageBackground,
    surface: surface,
    surfaceContainer: surfaceContainer,
    text: textPrimary,
    muted: textSecondary,
    outline: outline,
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: primaryContainer,
    onPrimaryContainer: onPrimaryContainer,
    error: error,
    disabledForeground: disabledForeground,
    disabledBackground: surfaceVariant,
    shadow: shadow,
    focusRing: focusRing,
  );
}

// An embedded assistant may use a different language from MaterialApp.
extension AssistantCopy on AppCopy {
  AssistantLocalizations get assistantCopy => isChinese
      ? const AssistantLocalizations(Locale('zh'))
      : const AssistantLocalizations(Locale('en'));
}
