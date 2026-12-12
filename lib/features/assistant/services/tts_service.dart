import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';

import '../../../core/localization/app_language.dart';

/// Board playback uses the system voice when the selected locale is missing.
/// Platform failures must not turn a successfully generated answer into a failure.
class TtsService {
  final _output = AssistantSpeechOutput(speechRate: 0.42);
  String _locale = 'zh-CN';

  bool get isAvailable => _output.available;

  Future<void> initialize(AppLanguage language) async {
    if (!isAvailable) return;
    await setLanguage(language);
    try {
      await _output.initialize(_locale);
    } catch (_) {
      // A later explicit playback retries platform initialization.
    }
  }

  Future<void> setLanguage(AppLanguage language) async {
    _locale = language.speechLocale.replaceAll('_', '-');
  }

  Future<void> speak(String text) async {
    if (!isAvailable) return;
    try {
      await _output.speak(
        text,
        locale: _locale,
        waitForEnd: true,
        fallback: true,
      );
    } catch (_) {
      // Reading is optional and does not affect the stored answer.
    }
  }

  Future<void> stop() async {
    try {
      await _output.stop();
    } catch (_) {
      // The shared player still settles the pending playback.
    }
  }
}
