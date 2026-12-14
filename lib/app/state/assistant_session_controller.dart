import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantSessionState;

import '../../features/assistant/models/assistant_mode.dart';
import '../../features/assistant/models/chat_message.dart';
import 'app_controller.dart';

export 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantConversationView, AssistantReadingPosition;

class AssistantSessionController extends AssistantSessionState {
  AssistantSessionController(this._app);
  final AppController _app;
  @override
  bool get blocked => _app.isSwitchingIdentityScope;
  @override
  void onScopeReset() {
    _creating = false;
    _deletingId = null;
    _starting = false;
  }

  @override
  void onManualEdit() => _stopOwnedDictation();
  @override
  void onSelectionChanged() => _stopOwnedDictation();

  @override
  void revealMessage(String? messageId) {
    if (_app.selectedConversation?.messages.any(
          (m) => m.id == messageId?.trim(),
        ) ==
        true) {
      super.revealMessage(messageId);
    }
  }

  bool _creating = false;
  String? _deletingId;
  bool get creating => _creating;
  String? get deletingId => _deletingId;
  bool get changing => creating || deletingId != null;

  void selectConversation(String id, {String? messageId}) {
    if (disposed || _app.isSwitchingIdentityScope) return;
    _app.selectConversation(id);
    if (current.id == id && messageId != null) revealMessage(messageId);
  }

  Future<bool> createConversation({required bool useGlobalMode}) async {
    if (changing || !isCurrent(selectionVersion)) return false;
    final generation = epoch;
    _creating = true;
    notifyListeners();
    try {
      final id = await _app.createConversation(useGlobalMode: useGlobalMode);
      return !disposed && generation == epoch && current.id == id;
    } finally {
      if (!disposed && generation == epoch) {
        _creating = false;
        notifyListeners();
      }
    }
  }

  Future<bool> deleteConversation(String id) async {
    if (changing ||
        !isCurrent(selectionVersion) ||
        !_app.conversations.any((conversation) => conversation.id == id)) {
      return false;
    }
    final generation = epoch;
    _deletingId = id;
    notifyListeners();
    try {
      await _app.deleteConversation(id);
      return !disposed && generation == epoch;
    } finally {
      if (!disposed && generation == epoch) {
        _deletingId = null;
        notifyListeners();
      }
    }
  }

  /// Returns a validation notice for the originating view, if still active.
  /// Once accepted, the run and its persistence are owned by AppController.
  Future<String?> submit({
    required bool useGlobalMode,
    ChatMessage? retry,
  }) async {
    final view = current;
    final version = selectionVersion;
    final original = view.draft;
    if (!isCurrent(version) ||
        (deletingId != null && deletingId == view.id) ||
        _app.isSendingForContext(useGlobalMode: useGlobalMode) ||
        (retry == null && original.text.trim().isEmpty)) {
      return null;
    }
    if (retry != null &&
        !_app
            .messagesForContext(useGlobalMode: useGlobalMode)
            .any(
              (m) =>
                  m.id == retry.id &&
                  m.canRetry &&
                  m.retryPrompt == retry.retryPrompt,
            )) {
      return null;
    }
    if (!_app.ai.hasSelectedAiModel) return _app.copy.aiApiModelRequired;
    String? notice;
    await submitAction(
      running: _app.isSendingForContext(useGlobalMode: useGlobalMode),
      retry: retry != null,
      dispatch: (text) async {
        final accepted = retry == null
            ? await _app.sendPrompt(text, useGlobalMode: useGlobalMode)
            : await _app.retryMessage(retry, useGlobalMode: useGlobalMode);
        if (!accepted && isCurrent(version)) {
          notice =
              _app.lastPromptSaveError ?? _app.ai.aiConnectivityStatus.message;
        }
        return accepted;
      },
    );
    return notice;
  }

  Future<void> cancel({required bool useGlobalMode}) => cancelAction(
    running: _app.isSendingForContext(useGlobalMode: useGlobalMode),
    stop: () => _app.stopGenerating(useGlobalMode: useGlobalMode),
  );

  int _bindings = 0;
  bool _starting = false;

  void attach() => _bindings++;
  void detach() {
    if (--_bindings == 0) _stopOwnedDictation();
  }

  void _stopOwnedDictation() {
    if (!dictating) return;
    unawaited(
      stopDictation().catchError((Object error) {
        debugPrint('Could not stop dictation: ${error.runtimeType}');
      }),
    );
  }

  Future<void> stopDictation() async {
    final owned = dictating;
    endDictation();
    if (owned || _app.isListening) await _app.stopListening();
  }

  Future<String?> toggleDictation() async {
    final version = selectionVersion;
    if (!isCurrent(version)) return null;
    if (_app.isListening || _starting) {
      await stopDictation();
      return null;
    }
    if (_app.assistantMode == AssistantMode.realtimeVoice) {
      return _app.copy.assistantRealtimeUnavailable;
    }
    if (!_app.speechAvailable) {
      return [_app.copy.micUnavailable, ?_app.speechError].join(' ');
    }
    final apply = beginDictation();
    _starting = true;
    try {
      await _app.startListening(
        onRecognizedText: (text) {
          apply(text);
        },
      );
      return isCurrent(version) && !_app.isListening ? _app.speechError : null;
    } catch (_) {
      if (isCurrent(version)) endDictation();
      rethrow;
    } finally {
      if (!disposed) _starting = false;
    }
  }
}
