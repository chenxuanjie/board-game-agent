import 'package:flutter/services.dart';
import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';

import '../../../core/localization/app_language.dart';

class SpeechService {
  final _speech = AssistantSpeechInput();
  bool _initialized = false;
  bool _available = false;
  String? _lastError;
  String _lastStatus = 'notListening';
  ValueChanged<String>? onError;

  bool get isAvailable => _available;
  bool get isListening => _speech.isListening;
  String? get lastError => _lastError;
  String get lastStatus => _lastStatus;

  /// Converts raw platform speech error codes (e.g. `error_permission: true`)
  /// into concise, user-facing copy.
  static String formatError(String? raw, AppLanguage language) {
    final bool zh = language == AppLanguage.zhHans;
    final String value = (raw ?? '').trim().toLowerCase();
    if (value.isEmpty) {
      return zh ? '语音识别失败，请重试' : 'Speech recognition failed. Try again.';
    }
    if (value.contains('permission') ||
        value.contains('not_authorized') ||
        value.contains('denied')) {
      return zh
          ? '未获得麦克风或语音识别权限，请在系统设置中开启'
          : 'Microphone or speech permission denied. Enable it in system settings.';
    }
    if (value.contains('no_match') || value.contains('nomatch')) {
      return zh ? '未听清内容，请再说一次' : 'Could not catch that. Please try again.';
    }
    if (value.contains('timeout') && value.contains('network')) {
      return zh ? '语音识别网络超时，请检查网络后重试' : 'Speech recognition network timed out.';
    }
    if (value.contains('speech_timeout') || value.contains('timeout')) {
      return zh ? '未检测到语音输入' : 'No speech detected.';
    }
    if (value.contains('network')) {
      return zh
          ? '语音识别需要网络连接，请检查网络'
          : 'Speech recognition requires a network connection.';
    }
    if (value.contains('language')) {
      return zh
          ? '当前设备不支持所选语言的离线/在线语音识别'
          : 'Speech recognition is unavailable for the selected language.';
    }
    if (value.contains('busy') || value.contains('recognizer_busy')) {
      return zh
          ? '语音识别正忙，请稍后再试'
          : 'Speech recognizer is busy. Try again shortly.';
    }
    if (value.contains('audio') || value.contains('microphone')) {
      return zh
          ? '麦克风不可用，请检查录音设备'
          : 'Microphone unavailable. Check your audio input.';
    }
    if (value.contains('listen_failed') ||
        value.contains('not_available') ||
        value.contains('unavailable')) {
      return zh
          ? '语音识别服务当前不可用'
          : 'Speech recognition is currently unavailable.';
    }
    return zh ? '语音识别失败，请重试' : 'Speech recognition failed. Try again.';
  }

  Future<bool> initialize({VoidCallback? onListeningStopped}) async {
    if (_initialized) {
      return _available;
    }

    try {
      _lastError = null;
      _available = await _speech.initialize(
        refresh: true,
        onError: (error) {
          final String raw = '${error.errorMsg}: ${error.permanent}';
          _lastError = raw;
          onError?.call(raw);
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
