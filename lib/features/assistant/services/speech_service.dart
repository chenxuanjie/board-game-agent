import 'package:flutter/services.dart';
import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';

import '../../../core/localization/app_language.dart';

class SpeechService {
  final _speech = AssistantSpeechInput();
  bool _initialized = false;
  bool _available = false;
  String? _lastError;
  String _lastStatus = 'notListening';

  bool get isAvailable => _available;
  bool get isListening => _speech.isListening;
  String? get lastError => _lastError;
  String get lastStatus => _lastStatus;

  Future<bool> initialize({VoidCallback? onListeningStopped}) async {
    if (_initialized) {
      return _available;
    }

    try {
      _lastError = null;
      _available = await _speech.initialize(
        refresh: true,
        onError: (error) {
          _lastError = '${error.errorMsg}: ${error.permanent}';
          onListeningStopped?.call();
        },
        onStatus: (String status) {
          _lastStatus = status;
          if (status == 'done' || status == 'notListening') {
            onListeningStopped?.call();
          }
        },
      );
    } on PlatformException catch (error) {
      _available = false;
      _lastError = '${error.code}: ${error.message ?? 'speech platform error'}';
    } catch (error) {
      _available = false;
      _lastError = error.toString();
    }

    _initialized = true;
    return _available;
  }

  Future<bool> reinitialize({VoidCallback? onListeningStopped}) async {
    _initialized = false;
    _available = false;
    return initialize(onListeningStopped: onListeningStopped);
  }

  String resolveLocaleId(AppLanguage language) =>
      _speech.resolveLocale(language.speechLocale);

  Future<bool> startListening({
    required AppLanguage language,
    required ValueChanged<String> onResult,
    required VoidCallback onListeningStopped,
    ValueChanged<double>? onSoundLevel,
  }) async {
    if (!_available) {
      return false;
    }

    try {
      _lastError = null;
      await _speech.listen(
        locale: language.speechLocale,
        cancelOnError: false,
        onSoundLevel: onSoundLevel,
        onResult: (result) {
          onResult(result.recognizedWords);
          if (result.finalResult) {
            onListeningStopped();
          }
        },
      );
      return true;
    } on PlatformException catch (error) {
      _lastError = '${error.code}: ${error.message ?? 'speech platform error'}';
      onListeningStopped();
      return false;
    } catch (error) {
      _lastError = error.toString();
      onListeningStopped();
      return false;
    }
  }

  Future<void> stopListening() async {
    if (_speech.isListening) {
      await _speech.stop();
    }
  }

  Future<void> cancelListening() async {
    if (_speech.isListening) {
      await _speech.cancel();
    }
  }
}
