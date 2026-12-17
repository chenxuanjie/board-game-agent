import 'dart:async';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantSessionState;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/assistant_mode.dart';
import '../models/chat_message.dart';

import 'ai_config_provider.dart';
import 'ai_run_provider.dart';
import 'assistant_domain.dart';
import 'conversations_provider.dart';
import 'voice_provider.dart';

export 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantConversationView, AssistantReadingPosition;

class AssistantSessionController extends AssistantSessionState {
  AssistantSessionController(this.ref);
  final Ref ref;
  Conversations get history => ref.read(conversationListProvider);
  AiRunController get runs => ref.read(aiRunControllerProvider);
  VoiceController get voice => ref.read(voiceControllerProvider);
  void sync() {
    if (disposed ||
        !ref.mounted ||
        ref.read(workspaceLifecycleProvider).isReloading) {
      return;
    }
    synchronize(
      epoch: ref.read(assistantServicesProvider).generation,
      running: () => runs.isSendingForContext(
        useGlobalMode: history.selectedConversationIsGlobal,
      ),
      selectedId: blocked ? null : history.selectedConversationId,
      containsConversation: history.records.containsKey,
    );
  }

  @override
  bool get blocked {
    if (disposed || !ref.mounted) return true;
    // The lifecycle listener fires synchronously, before derived providers
    // are necessarily invalidated. Read the same source as that listener.
    final state = ref.read(workspaceLifecycleProvider);
    return state.isSwitching || state.hasFailure;
  }

  @override
  void onScopeReset() {
    _creating = false;
    _clearing = false;
    _deletingId = null;
    _starting = false;
  }

  @override
  void onManualEdit() => _stopOwnedDictation();
  @override
  void onSelectionChanged() => _stopOwnedDictation();

  @override
  void revealMessage(String? messageId) {
    if (history.selectedConversation?.messages.any(
          (m) => m.id == messageId?.trim(),
        ) ==
        true) {
      super.revealMessage(messageId);
    }
  }

  bool _creating = false;
  bool _clearing = false;
  String? _deletingId;
  bool get creating => _creating;
  bool get clearing => _clearing;
  String? get deletingId => _deletingId;
  bool get changing => creating || clearing || deletingId != null;

  void selectConversation(String id, {String? messageId}) {
    if (blocked) return;
    history.selectConversation(id);
    if (current.id == id && messageId != null) revealMessage(messageId);
  }

  Future<bool> createConversation({required bool useGlobalMode}) async {
    if (changing || !isCurrent(selectionVersion)) return false;
    final generation = epoch;
    _creating = true;
    notifyListeners();
    try {
      final id = await history.createConversation(useGlobalMode: useGlobalMode);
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
        !history.conversations.any((conversation) => conversation.id == id)) {
      return false;
    }
    final generation = epoch;
    _deletingId = id;
    notifyListeners();
    try {
      await history.deleteConversation(id);
      return !disposed && generation == epoch;
    } finally {
      if (!disposed && generation == epoch) {
        _deletingId = null;
        notifyListeners();
      }
    }
  }

  Future<bool> clearAllConversations() async {
    if (changing || !isCurrent(selectionVersion)) return false;
    final generation = epoch;
    _clearing = true;
    notifyListeners();
    try {
      await history.clearAllConversations();
      return !disposed && generation == epoch;
    } finally {
      if (!disposed && generation == epoch) {
        _clearing = false;
        notifyListeners();
      }
    }
  }

  Future<bool> renameConversation(String id, String title) =>
      history.renameConversation(id, title);

  Future<bool> togglePinConversation(String id) =>
      history.togglePinConversation(id);

  /// Returns a validation notice for the originating view, if still active.
  /// Once accepted, the run and its persistence are owned by the run controller.
  Future<String?> submit({
    required bool useGlobalMode,
    ChatMessage? retry,
  }) async {
    final view = current;
    final version = selectionVersion;
    final original = view.draft;
    if (!isCurrent(version) ||
        (deletingId != null && deletingId == view.id) ||
        runs.isSendingForContext(useGlobalMode: useGlobalMode) ||
        (retry == null && original.text.trim().isEmpty)) {
      return null;
    }
    if (retry != null &&
        !history
            .messagesForContext(useGlobalMode: useGlobalMode)
            .any(
              (m) =>
                  m.id == retry.id &&
                  m.canRetry &&
                  m.retryPrompt == retry.retryPrompt,
            )) {
      return null;
    }
    if (!ref.read(aiConfigProvider.notifier).hasSelectedAiModel) {
      return ref.read(appSettingsProvider.notifier).copy.aiApiModelRequired;
    }
    String? notice;
    await submitAction(
      running: runs.isSendingForContext(useGlobalMode: useGlobalMode),
      retry: retry != null,
      dispatch: (text) async {
        final accepted = retry == null
            ? await runs.sendPrompt(text, useGlobalMode: useGlobalMode)
            : await runs.retryMessage(retry, useGlobalMode: useGlobalMode);
        if (!accepted && isCurrent(version)) {
          notice =
              runs.lastPromptSaveError ??
              ref.read(aiConfigProvider.notifier).aiConnectivityStatus.message;
        }
        return accepted;
      },
    );
    return notice;
  }

  Future<String?> _runMessageAction({
    required bool useGlobalMode,
    required Future<bool> Function() dispatch,
  }) async {
    final view = current;
    final version = selectionVersion;
    if (!isCurrent(version) ||
        (deletingId != null && deletingId == view.id) ||
        runs.isSendingForContext(useGlobalMode: useGlobalMode)) {
      return null;
    }
    if (!ref.read(aiConfigProvider.notifier).hasSelectedAiModel) {
      return ref.read(appSettingsProvider.notifier).copy.aiApiModelRequired;
    }
    String? notice;
    await submitAction(
      running: runs.isSendingForContext(useGlobalMode: useGlobalMode),
      retry: true,
      dispatch: (_) async {
        final accepted = await dispatch();
        if (!accepted && isCurrent(version)) {
          notice =
              runs.lastPromptSaveError ??
              ref.read(aiConfigProvider.notifier).aiConnectivityStatus.message;
        }
        return accepted;
      },
    );
    return notice;
  }

  Future<String?> regenerate(
    ChatMessage assistantMessage, {
    required bool useGlobalMode,
  }) => _runMessageAction(
    useGlobalMode: useGlobalMode,
    dispatch: () =>
        runs.regenerateMessage(assistantMessage, useGlobalMode: useGlobalMode),
  );

  Future<String?> editAndResend(
    ChatMessage userMessage,
    String newPrompt, {
    required bool useGlobalMode,
  }) => _runMessageAction(
    useGlobalMode: useGlobalMode,
    dispatch: () => runs.editAndResendMessage(
      userMessage,
      newPrompt,
      useGlobalMode: useGlobalMode,
    ),
  );

  Future<String?> retryOrphanedUser(
    ChatMessage userMessage, {
    required bool useGlobalMode,
  }) => _runMessageAction(
    useGlobalMode: useGlobalMode,
    dispatch: () => runs.retryOrphanedUserMessage(
      userMessage,
      useGlobalMode: useGlobalMode,
    ),
  );

  Future<void> cancel({required bool useGlobalMode}) => cancelAction(
    running: runs.isSendingForContext(useGlobalMode: useGlobalMode),
    stop: () => runs.stopGenerating(useGlobalMode: useGlobalMode),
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
    if (owned || voice.isListening) await voice.stopListening();
  }

  Future<String?> toggleDictation() async {
    final version = selectionVersion;
    if (!isCurrent(version)) return null;
    if (voice.isListening || _starting) {
      await stopDictation();
      return null;
    }
    if (voice.assistantMode == AssistantMode.realtimeVoice) {
      return ref
          .read(appSettingsProvider.notifier)
          .copy
          .assistantRealtimeUnavailable;
    }
    if (!voice.speechAvailable) {
      return [
        ref.read(appSettingsProvider.notifier).copy.micUnavailable,
        ?voice.speechError,
      ].join(' ');
    }
    final apply = beginDictation();
    _starting = true;
    try {
      await voice.startListening(
        onRecognizedText: (text) {
          apply(text);
        },
      );
      return isCurrent(version) && !voice.isListening
          ? voice.speechError
          : null;
    } catch (_) {
      if (isCurrent(version)) endDictation();
      rethrow;
    } finally {
      if (!disposed) _starting = false;
    }
  }
}

final assistantSessionProvider = Provider<AssistantSessionController>((ref) {
  final controller = AssistantSessionController(ref);
  ref.onDispose(controller.dispose);
  ref.listen(conversationListProvider, (_, _) => controller.sync());
  ref.listen(aiRunControllerProvider, (_, _) => controller.sync());
  ref.listen(
    workspaceLifecycleProvider.select(
      (s) => (s.isSwitching, s.isReloading, s.hasFailure),
    ),
    (_, _) => controller.sync(),
  );
  return controller;
});
