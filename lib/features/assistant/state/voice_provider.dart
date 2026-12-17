import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../models/assistant_mode.dart';
import '../models/chat_message.dart';
import '../services/citation_text_sanitizer.dart';
import '../services/realtime_voice_service.dart';

import 'ai_run_provider.dart';
import 'assistant_domain.dart';
import 'conversations_provider.dart';

final voiceControllerProvider = Provider<VoiceController>((ref) {
  final controller = VoiceController(
    ref,
    ref.watch(activeAccountScopeProvider),
    ref.watch(assistantServicesProvider),
  );
  ref.onDispose(
    ref
        .read(workspaceLifecycleProvider.notifier)
        .registerParticipant(controller),
  );
  return controller;
});

class VoiceController extends AssistantDomain {
  VoiceController(super.ref, super.scope, super.services) {
    services.listeningStopped = _handleListeningStopped;
  }
  @override
  String get participantId => 'voiceController';

  @override
  bool get isIdle => !closed && !_isListening && !_startingListening;
  @override
  String? get updateBlockingReason =>
      _isListening || _startingListening ? '请先结束 AI 回复或语音输入，再安装更新' : null;
  @override
  Future<void> abortTransientWork() async {
    _listeningSession++;
    _startingListening = false;
    _isListening = false;
    _setLevel(0);
    await Future.wait([
      ..._voiceOperations,
      ?_listeningStopFuture,
      services.speech.cancelListening(),
      stopSpeaking(),
    ]);
    await Future.wait([services.speech.cancelListening(), stopSpeaking()]);
  }

  @override
  Future<void> drainLocalWrites() async {
    if (preparingUpdate) await abortTransientWork();
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    const timeout = Duration(seconds: 8);
    final staged = <VoidCallback>[];
    final preferences = scope.preferences.forProjection(staged.add);
    final voiceReply = await preferences.loadVoiceReplyEnabled().timeout(
      timeout,
    );
    final mode = await preferences.loadAssistantMode().timeout(timeout);
    return () {
      if (closed || ref.read(activeAccountScopeProvider) != scope) {
        return;
      }
      for (final publish in staged) {
        publish();
      }
      _voiceReplyEnabled = voiceReplyAvailable && voiceReply;
      _assistantMode =
          mode == AssistantMode.realtimeVoice && !realtimeVoiceAvailable
          ? AssistantMode.textAndDictation
          : mode;

      publish();
    };
  }

  Future<void> initialize() async {
    if (!services.speechInitialized) {
      try {
        services.speechAvailable = await services.speech.initialize(
          onListeningStopped: services.onListeningStopped,
        );
      } catch (_) {
        services.speechAvailable = false;
      }
      services.speechInitialized = true;
    }
    await services.tts.initialize(language);
    if (!voiceReplyAvailable) {
      _voiceReplyEnabled = false;
    }

    publish();
  }

  Future<void> restorePreferences() async {
    _voiceReplyEnabled = await scopePreferences.loadVoiceReplyEnabled();
    final AssistantMode savedAssistantMode = await scopePreferences
        .loadAssistantMode();
    _assistantMode =
        savedAssistantMode == AssistantMode.realtimeVoice &&
            !realtimeVoiceAvailable
        ? AssistantMode.textAndDictation
        : savedAssistantMode;
  }

  void _setLevel(double value) {
    if (ref.mounted) ref.read(speechLevelProvider.notifier).set(value);
  }

  double get speechLevel => ref.read(speechLevelProvider);
  Future<void> speakReply(
    String text,
    String messageId,
    String conversationId,
  ) async {
    if (closed ||
        mutationsBlocked ||
        !voiceReplyAvailable ||
        !_voiceReplyEnabled) {
      return;
    }
    if (conversationId !=
        ref.read(conversationListProvider).selectedConversationId) {
      return;
    }
    if (!_isCompletedMessageInConversation(conversationId, messageId)) {
      return;
    }
    if (ref.read(aiRunControllerProvider).isConversationRunning(conversationId)) {
      return;
    }
    await _trackVoiceOperation(
      () => _speakMessageNow(
        text,
        messageId: messageId,
        autoConversationId: conversationId,
      ),
    );
  }

  bool _isCompletedMessageInConversation(
    String conversationId,
    String messageId,
  ) {
    final conversation = ref.read(conversationListProvider).records[conversationId];
    if (conversation == null) return false;
    for (final ChatMessage message in conversation.messages) {
      if (message.id == messageId) {
        return message.role == ChatRole.assistant &&
            message.state == ChatMessageState.complete;
      }
    }
    return false;
  }

  Future<void> _trackVoiceOperation(Future<void> Function() action) {
    final operation = action();
    _voiceOperations.add(operation);
    operation.then<void>(
      (_) => _voiceOperations.remove(operation),
      onError: (Object _, StackTrace _) => _voiceOperations.remove(operation),
    );
    return operation;
  }

  final List<Future<void>> _voiceOperations = [];
  int _playbackToken = 0;
  String? _spokenMessageId;
  bool _playingVoice = false;
  bool _voiceReplyEnabled = true;
  AssistantMode _assistantMode = AssistantMode.textAndDictation;
  bool _isListening = false;
  int _listeningSession = 0;
  bool _startingListening = false;
  Future<void>? _listeningStopFuture;
  bool get voiceReplyEnabled => _voiceReplyEnabled;
  bool get voiceReplyAvailable => services.tts.isAvailable;
  AssistantMode get assistantMode => _assistantMode;
  bool get realtimeVoiceAvailable =>
      services.realtime.availability == RealtimeVoiceAvailability.available;
  String get realtimeVoiceAvailabilityMessage =>
      services.realtime.availabilityMessage;
  bool get speechAvailable => services.speechAvailable;
  bool get isListening => _isListening;
  String? get speechError => services.speech.lastError;
  Future<void> setVoiceReplyEnabled(bool enabled) async {
    if (mutationsBlocked) return;
    if (!voiceReplyAvailable) {
      if (_voiceReplyEnabled) {
        _voiceReplyEnabled = false;
        publish();
      }
      return;
    }
    _voiceReplyEnabled = enabled;
    await scopePreferences.saveVoiceReplyEnabled(enabled);
    if (!enabled) {
      await stopSpeaking();
    }
    publish();
  }

  Future<bool> setAssistantMode(AssistantMode mode) async {
    if (mutationsBlocked) return false;
    final epoch = identityEpoch;
    if (_assistantMode == mode) {
      return true;
    }
    if (mode == AssistantMode.realtimeVoice && !realtimeVoiceAvailable) {
      return false;
    }
    if (_isListening) {
      await stopListening();
    }
    await stopSpeaking();
    if (epoch != identityEpoch || mutationsBlocked) return false;
    _assistantMode = mode;
    await scopePreferences.saveAssistantMode(mode);
    publish();
    return true;
  }

  bool isSpeakingMessage(String id) => _playingVoice && _spokenMessageId == id;

  Future<void> toggleSpeech(ChatMessage message) =>
      isSpeakingMessage(message.id)
      ? stopSpeaking()
      : speakMessage(message.text, messageId: message.id);

  Future<void> speakMessage(String text, {String? messageId}) {
    if (closed || mutationsBlocked || !voiceReplyAvailable) {
      return Future<void>.value();
    }
    return _trackVoiceOperation(
      () => _speakMessageNow(text, messageId: messageId),
    );
  }

  Future<void> _speakMessageNow(
    String text, {
    String? messageId,
    String? autoConversationId,
  }) async {
    if (!voiceReplyAvailable) return;
    final String cleanText = sanitizeAssistantCitationText(text).trim();
    if (cleanText.isEmpty) return;
    final epoch = identityEpoch;
    final token = ++_playbackToken;
    _playingVoice = true;
    _spokenMessageId = messageId;
    publish();
    try {
      await services.tts.setLanguage(language);
      if (token != _playbackToken ||
          epoch != identityEpoch ||
          mutationsBlocked ||
          closed) {
        return;
      }
      if (autoConversationId != null &&
          (!_voiceReplyEnabled ||
              autoConversationId !=
                  ref.read(conversationListProvider).selectedConversationId ||
              ref
                  .read(aiRunControllerProvider)
                  .isConversationRunning(autoConversationId) ||
              (messageId != null &&
                  !_isCompletedMessageInConversation(
                    autoConversationId,
                    messageId,
                  )))) {
        return;
      }
      await services.tts.speak(cleanText);
    } catch (error) {
      // TTS failures or unavailability must only affect playback UI and never
      // turn an already-completed message into a failure or block sending.
      debugPrint('[voice] tts playback failed: ${error.runtimeType}');
    } finally {
      if (token == _playbackToken) {
        _playingVoice = false;
        _spokenMessageId = null;
        if (!closed) publish();
      }
    }
  }

  void stopConversationVoice() {
    if (_playingVoice) unawaited(_trackVoiceOperation(stopSpeaking));
  }

  Future<void> stopSpeaking() {
    _playbackToken++;
    final notify = _playingVoice;
    _playingVoice = false;
    _spokenMessageId = null;
    final stopped = services.tts.stop();
    if (notify) publish();
    return stopped;
  }

  Future<void> startListening({
    required ValueChanged<String> onRecognizedText,
  }) {
    if (mutationsBlocked || _startingListening || _isListening) {
      return Future<void>.value();
    }
    final session = ++_listeningSession;
    _startingListening = true;
    return _trackVoiceOperation(() async {
      try {
        await _listeningStopFuture;
        if (session != _listeningSession) return;
        await _startListeningNow(
          onRecognizedText: onRecognizedText,
          session: session,
        );
      } finally {
        _startingListening = false;
      }
    });
  }

  Future<void> _startListeningNow({
    required ValueChanged<String> onRecognizedText,
    required int session,
  }) async {
    final epoch = identityEpoch;
    bool current() =>
        epoch == identityEpoch &&
        session == _listeningSession &&
        !mutationsBlocked &&
        !closed;
    void stopped() {
      if (current()) _handleListeningStopped();
    }

    void level(double value) {
      if (current()) _handleSpeechLevel(value);
    }

    if (_isListening) {
      return;
    }

    if (!services.speechAvailable) {
      services.speechAvailable = await services.speech.reinitialize(
        onListeningStopped: services.onListeningStopped,
      );
      if (!services.speechAvailable) {
        publish();
        return;
      }
    }

    if (!current()) return;
    _isListening = true;
    _setLevel(0);
    publish();

    final bool started = await services.speech.startListening(
      language: language,
      onResult: (text) {
        if (current()) onRecognizedText(text);
      },
      onListeningStopped: stopped,
      onSoundLevel: level,
    );
    if (!current()) {
      await services.speech.cancelListening();
      return;
    }
    if (!started) {
      _isListening = false;
      _setLevel(0);
      publish();
    }
  }

  Future<void> stopListening() {
    _listeningSession++;
    return _listeningStopFuture ??= _stopListeningNow();
  }

  Future<void> _stopListeningNow() async {
    try {
      await services.speech.stopListening();
    } finally {
      _handleListeningStopped();
      _listeningStopFuture = null;
    }
  }

  void _handleListeningStopped() {
    if (closed) return;
    final wasListening = _isListening;
    _isListening = false;
    _setLevel(0);
    if (wasListening) publish();
  }

  void _handleSpeechLevel(double level) {
    final double normalized = ((level + 2) / 12).clamp(0.05, 1.0).toDouble();
    if ((normalized - speechLevel).abs() < 0.02) {
      return;
    }
    _setLevel(normalized);
  }
}

final speechLevelProvider = NotifierProvider<SpeechLevel, double>(
  SpeechLevel.new,
);

class SpeechLevel extends Notifier<double> {
  @override
  double build() {
    ref.watch(activeAccountScopeProvider);
    return 0;
  }

  void set(double value) => state = value;
}
