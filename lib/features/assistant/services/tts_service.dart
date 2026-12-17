import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';
import 'package:flutter/foundation.dart' show ValueChanged;

import '../../../core/localization/app_language.dart';

/// Board playback uses the system voice when the selected locale is missing.
/// Platform failures must not turn a successfully generated answer into a failure.
class TtsService {
  TtsService() {
    _output = AssistantSpeechOutput(
      speechRate: 0.42,
      onProgress: (double value) => onProgress?.call(value),
    );
  }

  late final AssistantSpeechOutput _output;
  String _locale = 'zh-CN';
  ValueChanged<double>? onProgress;

  bool get isAvailable => _output.available;
  bool get paused => _output.paused;
  double get speechRate => _output.speechRate;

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

  Future<void> setSpeechRate(double rate) async {
    if (!isAvailable) return;
    try {
      await _output.setSpeechRate(rate);
    } catch (_) {
      // Ignore unsupported rate updates on constrained platforms.
    }
  }

  Future<void> pause() async {
    try {
      await _output.pause();
    } catch (_) {
      // Optional playback pause.
    }
  }

  Future<void> resume() async {
    try {
      await _output.resume();
    } catch (_) {
      // Optional playback resume.
    }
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
