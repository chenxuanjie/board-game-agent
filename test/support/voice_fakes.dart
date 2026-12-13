import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';

/// Ignore cleanup without changing platform availability or initialization.
class NoopStopTts extends TtsService {
  @override
  Future<void> stop() async {}
}

class UnavailableTts extends NoopStopTts {
  @override
  bool get isAvailable => false;
}

class SilentTts extends UnavailableTts {
  @override
  Future<void> initialize(AppLanguage language) async {}

  @override
  Future<void> setLanguage(AppLanguage language) async {}
}

class NoopCancelSpeech extends SpeechService {
  @override
  Future<void> cancelListening() async {}
}
