import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';

import '../../../core/localization/app_language.dart';

abstract final class MarkdownSanitizer {
  static String toSpeechPlainText(
    String input, {
    AppLanguage language = AppLanguage.zhHans,
  }) => AssistantSpeechText.toSpeechPlainText(
    input,
    locale: language.speechLocale,
  );
}
