import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/localization/app_language.dart';
import '../../../core/models/app_activity.dart';
import '../../../core/models/connectivity_status.dart';
import '../../games/models/game_info.dart';
import '../../library/state/library_source_provider.dart';
import '../models/ai_answer_mode.dart';
import '../models/ai_api_config.dart';
import '../models/ai_conversation.dart';
import '../models/ai_model_policy.dart';
import '../models/ai_run.dart';
import '../models/board_game_ai_answer.dart';
import '../models/chat_message.dart';
import '../models/evidence_chunk.dart';
import '../models/rule_citation.dart';
import '../services/ai_error_presenter.dart';
import '../services/ai_service.dart';
import '../services/citation_text_sanitizer.dart';
import 'assistant_domain.dart';
import 'assistant_turn_diagnostics.dart';
import 'conversations_provider.dart';
import 'streaming_reply_provider.dart';
import 'voice_provider.dart';

part 'assistant_run.dart';
part 'assistant_generation.dart';
part 'assistant_errors.dart';

final aiRunControllerProvider = Provider<AiRunController>((ref) {
  final controller = AiRunController(
    ref,
    ref.watch(activeAccountScopeProvider),
    ref.watch(assistantServicesProvider),
  );
  ref.onDispose(
    ref
        .read(workspaceLifecycleProvider.notifier)
        .registerParticipant(controller),
  );
  ref.onDispose(controller.stopAll);
  return controller;
});

class AiRunController extends AssistantDomain {
  AiRunController(super.ref, super.scope, super.services)
    : clock = ref.read(assistantClockProvider),
      diagnostics = ref.read(assistantTurnDiagnosticsProvider);
  @override
  String get participantId => 'aiRunController';

  Conversations get history => ref.read(conversationListProvider);
  VoiceController get voice => ref.read(voiceControllerProvider);
  final AssistantClock clock;
  final AssistantTurnDiagnostics diagnostics;
  @override
  bool get isIdle => !_generationStates.values.any((state) => state.isSending);
  @override
  String? get updateBlockingReason => isIdle ? null : '请先结束 AI 回复或语音输入，再安装更新';
  @override
  Future<void> abortTransientWork() async {
    invalidateActiveRuns();
    for (final state in _generationStates.values) {
      state.operationToken++;
    }
    await waitForRuns();
    await drainLocalWrites();
  }

  void stopAll() {
    for (final generation in _generationStates.values) {
      generation.stop();
    }
  }

  Future<void> waitForRuns() async {
    await Future.wait([
      for (final state in _generationStates.values)
        if (state.finished != null) state.finished!.future,
    ]);
  }

  @override
  Future<void> drainLocalWrites() async {
    await Future.wait([..._providerCleanups]);
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async => () {};
  void remove(String id) {
    _generationStates.remove(id);
    _runExpandedByContext.remove(id);
    _runExpandedByMessage.removeWhere(
      (String key, _) => key.startsWith('$id|'),
    );
  }

  void markStale([String? id]) {
    if (id != null) {
      _generationStates[id]?.checkpointRestored = false;
      return;
    }
    for (final _ChatGenerationState generation in _generationStates.values) {
      generation.checkpointRestored = false;
    }
  }

  void _publishMessages() {
    if (closed) return;
    history.publish();
    publish();
  }

  AiRunView snapshot(String id) {
    final generation = _generationForKey(id);
    final String? msgId = generation.assistantMessageId;
    return (
      isSending: isConversationRunning(id),
      isStopping: generation.isStopping,
      runId: generation.runId,
      localTurnId: generation.localTurnId,
      assistantMessageId: msgId,
      attemptNumber: generation.attemptNumber,
      runStatus: generation.runStatus,
      events: generation.eventSnapshot,
      runExpanded: msgId != null
          ? (_runExpandedByMessage[_messageExpandKey(id, msgId)] ??
                _runExpandedByContext[id])
          : _runExpandedByContext[id],
      startedAt: generation.turnStartedAtUtc ?? generation.runStartedAt,
      completedAt: generation.runCompletedAt,
      startedMonotonic: generation.turnStartedMonotonic,
      frozenElapsed: generation.frozenElapsed,
    );
  }

  void _trackProviderCleanup(Future<void> cleanup) {
    _providerCleanups.add(cleanup);
    cleanup.then<void>(
      (_) => _providerCleanups.remove(cleanup),
      onError: (Object _, StackTrace _) => _providerCleanups.remove(cleanup),
    );
  }

  void clearIncompatibleRunState({bool preserveActiveRuns = false}) {
    for (final AiConversation conversation in history.storedConversations) {
      if (preserveActiveRuns &&
          _generationStates[conversation.id]?.isSending == true) {
        continue;
      }
      conversation.lastRun = null;
    }
    for (final _ChatGenerationState generation in _generationStates.values) {
      if (preserveActiveRuns && generation.isSending) continue;
      generation
        ..runEvents.clear()
        ..eventIds.clear()
        ..cachedEvents = null
        ..runId = null
        ..localTurnId = null
        ..assistantMessageId = null
        ..contextKey = null
        ..runStartedAt = null
        ..turnStartedAtUtc = null
        ..turnStartedMonotonic = null
        ..frozenElapsed = null
        ..runCompletedAt = null
        ..runStatus = null
        ..runResult = null
        ..runSequence = 0
        ..syntheticRun = false
        ..checkpointRestored = true;
    }
    _runExpandedByContext.removeWhere(
      (key, _) =>
          !preserveActiveRuns || _generationStates[key]?.isSending != true,
    );
    _runExpandedByMessage.removeWhere((key, _) {
      final int sep = key.indexOf('|');
      final String convId = sep > 0 ? key.substring(0, sep) : key;
      return !preserveActiveRuns ||
          _generationStates[convId]?.isSending != true;
    });
    publish();
  }

  final Set<Future<void>> _providerCleanups = {};
  String? _lastPromptSaveError;
  String? get lastPromptSaveError => _lastPromptSaveError;
  final Map<String, _ChatGenerationState> _generationStates =
      <String, _ChatGenerationState>{};
  final Map<String, bool> _runExpandedByContext = <String, bool>{};
  final Map<String, bool> _runExpandedByMessage = <String, bool>{};
  static String _messageExpandKey(String conversationId, String messageId) =>
      '$conversationId|$messageId';

  void _setExpandedForMessage(
    String conversationId,
    String? messageId,
    bool expanded,
  ) {
    _runExpandedByContext[conversationId] = expanded;
    if (messageId != null && messageId.isNotEmpty) {
      _runExpandedByMessage[_messageExpandKey(conversationId, messageId)] =
          expanded;
    }
  }

  bool? aiRunExpandedForMessage(String conversationId, String messageId) =>
      _runExpandedByMessage[_messageExpandKey(conversationId, messageId)];

  void setAiRunExpandedForMessage({
    required String conversationId,
    required String messageId,
    required bool expanded,
  }) {
    if (mutationsBlocked) return;
    final String key = _messageExpandKey(conversationId, messageId);
    final bool isActiveMessage =
        _generationStates[conversationId]?.assistantMessageId == messageId;
    if (_runExpandedByMessage[key] == expanded &&
        (!isActiveMessage ||
            _runExpandedByContext[conversationId] == expanded)) {
      return;
    }
    _runExpandedByMessage[key] = expanded;
    if (isActiveMessage) {
      _runExpandedByContext[conversationId] = expanded;
    }
    publish();
  }

  bool get isSending => isSendingForContext(useGlobalMode: false);
  bool isSendingForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).isSending;
  bool isStoppingForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).isStopping;
  List<AiRunEvent> aiRunEventsForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).eventSnapshot;
  String? aiRunIdForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runId;
  DateTime? aiRunStartedAtForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runStartedAt;
  DateTime? aiRunCompletedAtForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runCompletedAt;
  AiRunStatus? aiRunStatusForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runStatus;
  bool? aiRunExpandedForContext({required bool useGlobalMode}) =>
      _runExpandedByContext[history.conversationKeyForContext(
        useGlobalMode: useGlobalMode,
      )];

  void setAiRunExpandedForContext({
    required bool useGlobalMode,
    required bool expanded,
  }) {
    if (mutationsBlocked) return;
    final String key = history.conversationKeyForContext(
      useGlobalMode: useGlobalMode,
    );
    final String? activeMsgId = _generationStates[key]?.assistantMessageId;
    final bool unchanged =
        _runExpandedByContext[key] == expanded &&
        (activeMsgId == null ||
            _runExpandedByMessage[_messageExpandKey(key, activeMsgId)] ==
                expanded);
    if (unchanged) return;
    _setExpandedForMessage(key, activeMsgId, expanded);
    publish();
  }

  _ChatGenerationState _generationStateForContext({
    required bool useGlobalMode,
  }) {
    final String key = history.conversationKeyForContext(
      useGlobalMode: useGlobalMode,
    );

    return _generationForKey(key);
  }

  _ChatGenerationState _generationForKey(String key) {
    final _ChatGenerationState generation = _generationStates.putIfAbsent(
      key,
      _ChatGenerationState.new,
    );
    if (!generation.checkpointRestored) {
      final AiRunCheckpoint? checkpoint = history.records[key]?.lastRun;
      if (checkpoint != null && checkpoint.events.isNotEmpty) {
        generation
          ..runId = checkpoint.runId
          ..assistantMessageId = checkpoint.assistantMessageId
          ..attemptNumber = checkpoint.attemptNumber ?? 1
          ..runEvents.clear()
          ..runEvents.addAll(checkpoint.events)
          ..eventIds.clear()
          ..eventIds.addAll(
            checkpoint.events.map((e) => (e.runId, e.sequence, e.type)),
          )
          ..cachedEvents = null
          ..runStartedAt = checkpoint.startedAt
          ..turnStartedAtUtc = checkpoint.startedAt
          ..turnStartedMonotonic = null
          ..frozenElapsed =
              (checkpoint.startedAt != null &&
                  checkpoint.completedAt != null &&
                  !checkpoint.completedAt!.isBefore(checkpoint.startedAt!))
              ? checkpoint.completedAt!.difference(checkpoint.startedAt!)
              : null
          ..runCompletedAt = checkpoint.completedAt
          ..runStatus = checkpoint.status
          ..syntheticRun = false;
      }
      generation.checkpointRestored = true;
    }
    return generation;
  }

  void invalidateActiveRuns() {
    for (final _ChatGenerationState generation in _generationStates.values) {
      generation.contextEpoch += 1;
      generation.stop();
    }
  }

  void invalidateGenerationForKey(String key) {
    if (key.isEmpty) return;
    final _ChatGenerationState? generation = _generationStates[key];
    if (generation == null) return;
    generation.contextEpoch += 1;
    generation.stop();
  }

  bool isCurrentAgentRun(String? providerConversationId, {String? messageId}) {
    final source = history.selectedConversation;
    return !closed &&
        !switching &&
        source != null &&
        providerConversationId == history.providerConversationId(source.id) &&
        _generationStates[source.id]?.isSending == true &&
        (messageId == null ||
            _generationStates[source.id]?.userMessageId == messageId);
  }

  bool isConversationRunning(String conversationId) =>
      !closed &&
      !mutationsBlocked &&
      _generationStates[conversationId]?.isSending == true;

  Future<void> stopGenerating({bool useGlobalMode = false}) async {
    final String conversationId = history.conversationKeyForContext(
      useGlobalMode: useGlobalMode,
    );
    final _ChatGenerationState generation = _generationForKey(conversationId);
    // If generation is already finished (e.g., terminal answer committed),
    // stopping must only stop secondary tasks such as TTS playback and never
    // alter the committed reply.
    if (!generation.isSending) {
      if (conversationId == history.selectedConversationId) {
        voice.stopConversationVoice();
      }
      return;
    }
    if (generation.wasStopped || generation.terminalCommitted) return;
    generation.stop(_StopReason.user);
    final String? turnId = generation.localTurnId;
    if (turnId != null) {
      diagnostics.recordStopped(turnId);
    }
    if (!closed) {
      ref.invalidate(_runActivityProvider(conversationId));
      publish();
    }
  }

  Future<void> clearConversation() async {
    await resetConversation();
  }

  Future<void> clearConversationForContext({
    required bool useGlobalMode,
  }) async {
    await resetConversation(useGlobalMode: useGlobalMode);
  }

  Future<void> resetConversation({bool useGlobalMode = false}) async {
    if (mutationsBlocked) return;
    final _ChatGenerationState generation = _generationStateForContext(
      useGlobalMode: useGlobalMode,
    );
    generation.contextEpoch += 1;
    final String conversationId = history.conversationIdForContext(
      useGlobalMode: useGlobalMode,
    );
    final List<ChatMessage> messages = history.editableMessages(
      useGlobalMode: useGlobalMode,
    );
    final GameInfo contextGame = useGlobalMode
        ? selectedGame
        : history.assistantGame;
    final epoch = identityEpoch;
    final providerId = history.providerConversationId(conversationId);
    generation.stop();
    if (conversationId == history.selectedConversationId) {
      await voice.stopSpeaking();
    }
    if (epoch != identityEpoch || mutationsBlocked) return;
    messages.clear();
    history.records[conversationId]?.rotateAgentThread();
    if (services.ai is AiConversationContextReset) {
      await (services.ai as AiConversationContextReset)
          .resetConversationContext(
            conversationId: providerId,
            game: contextGame,
            useGlobalMode: useGlobalMode,
          );
    }
    if (epoch != identityEpoch || mutationsBlocked) return;
    final AiConversation? existingConversation =
        history.records[conversationId];
    if (existingConversation != null && existingConversation.lastRun != null) {
      existingConversation.lastRun = null;
    }
    history.trimConversationMessages(messages);
    history.queueConversationSave(conversationId: conversationId);
    _publishMessages();
  }

  Future<bool> sendPrompt(String prompt, {bool useGlobalMode = false}) =>
      _submitPrompt(prompt, useGlobalMode: useGlobalMode);

  Future<bool> _submitPrompt(
    String prompt, {
    required bool useGlobalMode,
    String? retryTargetId,
    String? retryUserId,
    String? regenerateTargetId,
    String? editTargetId,
  }) async {
    if (closed || switching || preparingUpdate) {
      return false;
    }
    if (workspace.reloadWork != null) {
      final selected = history.selectedConversationId;
      if (!await awaitMutation() ||
          mutationsBlocked ||
          selected != history.selectedConversationId) {
        return false;
      }
    }
    final trimmed = prompt.trim();
    final _ChatGenerationState generation = _generationStateForContext(
      useGlobalMode: useGlobalMode,
    );
    if (trimmed.isEmpty || generation.isSending) {
      return false;
    }
    _lastPromptSaveError = null;
    final AiApiConfig requestConfig = ai.aiApiConfig;
    final GameInfo game = useGlobalMode ? selectedGame : history.assistantGame;
    final bool useCurrentGameKnowledge = useGlobalMode
        ? history.globalUseCurrentGameKnowledge
        : history.assistantKnowledgeAvailable;
    final AiAnswerMode answerMode = history.chatAnswerMode(
      useGlobalMode: useGlobalMode,
    );
    final AiModelResolution modelResolution = AiModelPolicy.resolve(
      requestConfig,
    );
    if (!modelResolution.isUsable) {
      final String notice = switch (modelResolution.issue!) {
        AiModelIssue.modelRequired => copy.aiApiModelRequired,
        AiModelIssue.modelNotAllowed => copy.aiApiModelNotAllowed,
        AiModelIssue.unsupportedEffort => copy.aiApiReasoningUnsupported,
      };
      ai.reportStatus(
        ConnectivityStatus(
          state: ConnectivityState.failure,
          message: notice,
          checkedAt: DateTime.now(),
        ),
      );
      activityLog.record(
        kind: AppActivityKind.aiFailed,
        title: copy.activityAiFailedTitle,
        message: notice,
        conversationId: history.conversationIdForContext(
          useGlobalMode: useGlobalMode,
        ),
      );
      publish();
      return false;
    }
    final List<ChatMessage> messages = history.editableMessages(
      useGlobalMode: useGlobalMode,
    );
    final String conversationId = history.conversationIdForContext(
      useGlobalMode: useGlobalMode,
    );

    // A stale retry button must never turn into an unrelated new request.
    // Keep the original pair untouched until all synchronous checks pass.
    int? retryStart;
    int? retryEnd;
    String? retryMessageId;
    int? retriedPreviousAttempt;
    DateTime? originalUserTimestamp;
    bool rotateThread = false;
    if (retryTargetId != null) {
      final index = messages.indexWhere((m) => m.id == retryTargetId);
      if (index < 0 ||
          !messages[index].canRetry ||
          messages[index].retryPrompt?.trim() != trimmed) {
        return false;
      }
      retriedPreviousAttempt = messages[index].runSummary?.attemptNumber;
      retryStart = index;
      retryEnd = index + 1;
      if (index > 0 &&
          messages[index - 1].role == ChatRole.user &&
          messages[index - 1].text.trim() == trimmed) {
        retryStart = index - 1;
        retryMessageId = messages[index - 1].id;
        originalUserTimestamp = messages[index - 1].timestamp;
      } else {
        originalUserTimestamp = messages[index].timestamp;
      }
    } else if (retryUserId != null) {
      final index = messages.indexWhere((m) => m.id == retryUserId);
      if (index < 0 ||
          index != messages.length - 1 ||
          messages[index].role != ChatRole.user ||
          messages[index].text.trim() != trimmed) {
        return false;
      }
      retryStart = index;
      retryEnd = index + 1;
      retryMessageId = messages[index].id;
      originalUserTimestamp = messages[index].timestamp;
    } else if (regenerateTargetId != null) {
      final index = messages.indexWhere((m) => m.id == regenerateTargetId);
      if (index <= 0 ||
          index != messages.length - 1 ||
          messages[index].role != ChatRole.assistant ||
          messages[index].state != ChatMessageState.complete ||
          messages[index - 1].role != ChatRole.user ||
          messages[index - 1].text.trim() != trimmed) {
        return false;
      }
      retryStart = index - 1;
      retryEnd = index + 1;
      // Always use a fresh messageId and rotate thread so AG-UI does not replay
      // the cached completed turn for the previous messageId.
      rotateThread = true;
    } else if (editTargetId != null) {
      final index = messages.indexWhere((m) => m.id == editTargetId);
      if (index < 0 || messages[index].role != ChatRole.user) {
        return false;
      }
      retryStart = index;
      retryEnd = messages.length;
      rotateThread = true;
    }

    final bool isMiddleRetry =
        retryTargetId != null &&
        retryStart != null &&
        retryEnd! < messages.length;
    final DateTime? previousTimestamp = retryStart != null
        ? (retryStart > 0 ? messages[retryStart - 1].timestamp : null)
        : messages.lastOrNull?.timestamp;
    final DateTime? nextTimestamp = isMiddleRetry
        ? messages[retryEnd].timestamp
        : null;
    final DateTime userTimestamp;
    final DateTime draftTimestamp;
    if (isMiddleRetry && nextTimestamp != null) {
      DateTime candidateUser =
          originalUserTimestamp ??
          (previousTimestamp != null
              ? previousTimestamp.add(const Duration(microseconds: 1))
              : nextTimestamp.subtract(const Duration(microseconds: 2)));
      if (previousTimestamp != null &&
          !candidateUser.isAfter(previousTimestamp)) {
        candidateUser = previousTimestamp.add(const Duration(microseconds: 1));
      }
      if (!candidateUser.isBefore(nextTimestamp)) {
        candidateUser = previousTimestamp ?? nextTimestamp;
      }
      DateTime candidateDraft = candidateUser.add(
        const Duration(microseconds: 1),
      );
      if (!candidateDraft.isBefore(nextTimestamp)) {
        // Equal timestamp still sorts user before assistant in BoardPersonalStore.
        candidateDraft = candidateUser;
      }
      userTimestamp = candidateUser;
      draftTimestamp = candidateDraft;
    } else {
      userTimestamp = _nextMessageTimestamp(previousTimestamp);
      draftTimestamp = _nextMessageTimestamp(userTimestamp);
    }

    final userMessage = ChatMessage(
      id: retryMessageId ?? '${const Uuid().v4()}-user',
      role: ChatRole.user,
      text: trimmed,
      timestamp: userTimestamp,
    );

    try {
      history.conversationStore.validateUserMessage(
        conversationId,
        userMessage.toMap(),
      );
    } catch (_) {
      _lastPromptSaveError = copy.aiPromptCannotSave;
      publish();
      return false;
    }

    // Stop any previous reply's TTS immediately when starting a new turn.
    if (conversationId == history.selectedConversationId) {
      voice.stopConversationVoice();
    }

    if (rotateThread) {
      final String previousProviderId = history.providerConversationId(
        conversationId,
      );
      history.records[conversationId]?.rotateAgentThread();
      if (services.ai is AiConversationContextReset) {
        unawaited(
          (services.ai as AiConversationContextReset)
              .resetConversationContext(
                conversationId: previousProviderId,
                game: game,
                useGlobalMode: useGlobalMode,
              )
              .catchError((Object _) {}),
        );
      }
    }

    if (retryStart != null) messages.removeRange(retryStart, retryEnd!);
    final firstSubmission = !messages.any((item) => item.role == ChatRole.user);
    if (isMiddleRetry) {
      messages.insert(retryStart, userMessage);
    } else {
      messages.add(userMessage);
    }
    if (firstSubmission && history.selectedConversationId == conversationId) {
      history.queueSelectedConversationSave(conversationId);
    }
    history.trimConversationMessages(messages);
    history.queueConversationSave(conversationId: conversationId);
    final generationAbort = generation.beginRequest();
    final int operationToken = ++generation.operationToken;
    final int contextEpoch = generation.contextEpoch;
    final finished = Completer<void>();
    generation.finished = finished;
    final String localTurnId = const Uuid().v4();
    final String draftId = '${const Uuid().v4()}-assistant';
    final int attemptNumber = retryTargetId == null
        ? 1
        : (retriedPreviousAttempt ?? generation.attemptNumber) + 1;
    generation
      ..useGlobalMode = useGlobalMode
      ..requestConfig = requestConfig
      ..contextKey = conversationId
      ..userMessageId = userMessage.id;
    _startRunPresentation(
      generation,
      localTurnId: localTurnId,
      assistantMessageId: draftId,
      attemptNumber: attemptNumber,
    );
    final ChatMessage draftMessage = ChatMessage(
      id: draftId,
      role: ChatRole.assistant,
      text: '',
      timestamp: draftTimestamp,
      state: ChatMessageState.streaming,
    );
    if (isMiddleRetry) {
      final int insertedUserIndex = messages.indexWhere(
        (ChatMessage item) => item.id == userMessage.id,
      );
      if (insertedUserIndex >= 0) {
        messages.insert(insertedUserIndex + 1, draftMessage);
      } else {
        messages.add(draftMessage);
      }
    } else {
      messages.add(draftMessage);
    }
    _publishMessages();
    final StreamTextBatcher deltaBatcher = StreamTextBatcher((String delta) {
      if (switching ||
          generation.terminalCommitted ||
          generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch) {
        return;
      }
      final ChatMessage? current = _messageById(messages, draftId);
      if (current == null) return;
      final String updatedText = '${current.text}$delta';
      if (updatedText.trim().isNotEmpty) {
        diagnostics.recordFirstVisibleText(localTurnId);
      }
      _replaceMessage(messages, current.copyWith(text: updatedText));
      final provider = streamingReplyProvider(conversationId);
      if (!closed && ref.exists(provider)) {
        ref.read(provider.notifier).replace(_messageById(messages, draftId)!);
      }
    });

    debugPrint(
      '[chat] send prompt game=${game.slug} global=$useGlobalMode mode=${answerMode.code}',
    );

    BoardGameAiAnswer? finalAnswer;
    bool promptCommitted = false;
    ({String text, String messageId, String conversationId, String turnId})?
    pendingAutoSpeak;
    final replyCopy = copy;
    void finishStoppedReply() {
      if (generation.terminalCommitted) return;
      generation.terminalCommitted = true;
      final AiRunStatus stoppedStatus = generation.isStopping
          ? AiRunStatus.cancelled
          : AiRunStatus.incomplete;
      final AiRunSummary? summary = _buildRunSummary(generation, stoppedStatus);
      final draft = _messageById(messages, draftId);
      if (draft != null) {
        final reply = generation.stoppedReply(
          draft,
          promptCommitted: promptCommitted,
          prompt: trimmed,
          copy: replyCopy,
          runSummary: summary,
        );
        if (reply == null) {
          messages.removeWhere((item) => item.id == draftId);
        } else {
          _replaceMessage(messages, reply);
          final provider = streamingReplyProvider(conversationId);
          if (!closed && ref.exists(provider)) {
            ref.read(provider.notifier).replace(reply);
          }
        }
      }
      _finishRunPresentation(generation, stoppedStatus);
    }

    try {
      await history.commitConversationState();
      if (!ref.mounted) return true;
      promptCommitted = true;
      if (generation.wasStopped ||
          generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch ||
          switching) {
        if (generation.wasStopped &&
            generation.operationToken == operationToken &&
            generation.contextEpoch == contextEpoch) {
          _finishRunPresentation(generation, AiRunStatus.cancelled);
        }
        messages.removeWhere(
          (message) => message.id == draftId && message.text.isEmpty,
        );
        history.queueConversationSave(conversationId: conversationId);
        return true;
      }

      BoardGameAiStreamEvent? terminalEvent;
      AiRunResult? terminalRunResult;
      bool recoveredAnswerReceived = false;
      final int userHistoryEnd = messages.indexWhere(
        (ChatMessage item) => item.id == userMessage.id,
      );
      final List<ChatMessage> conversationHistory =
          List<ChatMessage>.unmodifiable(
            userHistoryEnd >= 0
                ? messages
                      .sublist(0, userHistoryEnd + 1)
                      .where((ChatMessage item) => item.id != draftId)
                : messages.where((ChatMessage item) => item.id != draftId),
          );
      await for (final BoardGameAiStreamEvent event in _abortableAiStream(
        services.ai.streamReply(
          prompt: trimmed,
          language: language,
          game: game,
          answerMode: answerMode,
          useGlobalMode: useGlobalMode,
          config: requestConfig,
          assetSourceConfigs: connectivity.assetSourceConfigs,
          remoteAssetService: ref.read(remoteAssetServiceProvider),
          conversationId: history.providerConversationId(conversationId),
          conversationHistory: conversationHistory,
          useCurrentGameKnowledge: useCurrentGameKnowledge,
          abortTrigger: generationAbort,
        ),
        generationAbort,
        onCancellation: _trackProviderCleanup,
      )) {
        if (switching ||
            generation.wasStopped ||
            generation.terminalCommitted ||
            generation.operationToken != operationToken ||
            generation.contextEpoch != contextEpoch) {
          break;
        }
        // Ignore any late/duplicate frames arriving after a recovered answer.
        if (recoveredAnswerReceived) continue;
        if (event.runEvent != null) {
          _recordRunEvent(generation, event.runEvent!);
        } else {
          _recordSyntheticProgress(generation, event);
        }
        if (event.isDone || event.isFailure) {
          terminalEvent = event;
        }
        if (event.runResult != null) {
          terminalRunResult = event.runResult;
        }
        if (event.replaceDraft && event.answer != null) {
          // Full recovered text replaces any accumulated partial draft rather
          // than appending to it.
          recoveredAnswerReceived = true;
          deltaBatcher.discard();
          finalAnswer = event.answer;
          final String recoveredText = sanitizeAssistantCitationText(
            event.answer!.text,
          ).trim();
          final ChatMessage? current = _messageById(messages, draftId);
          if (current != null && recoveredText.isNotEmpty) {
            diagnostics.recordFirstVisibleText(localTurnId);
            final ChatMessage replacedDraft = current.copyWith(
              text: recoveredText,
            );
            _replaceMessage(messages, replacedDraft);
            final provider = streamingReplyProvider(conversationId);
            if (!closed && ref.exists(provider)) {
              ref.read(provider.notifier).replace(replacedDraft);
            }
          }
          _completeSyntheticAnswerStage(generation);
          continue;
        }
        if (event.delta.isNotEmpty) {
          // Coalesce text updates independently of the application shell.
          // Activity retains only non-text events; the unfinished Markdown
          // block updates at most once per batch.
          deltaBatcher.add(event.delta);
        } else if (event.runEvent?.type != AiRunEventType.textDelta) {
          // Every non-text event can change the visible activity row (for
          // example a citation or retry has no textual status).
          if (!closed) ref.invalidate(_runActivityProvider(conversationId));
        }
        if (event.answer != null) {
          deltaBatcher.flush();
          if (generation.wasStopped || generation.terminalCommitted) break;
          finalAnswer = event.answer;
          _completeSyntheticAnswerStage(generation);
        }
      }

      if (!ref.mounted ||
          generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch) {
        return true;
      }

      deltaBatcher.flush();
      final ChatMessage? currentDraft = _messageById(messages, draftId);
      if (generation.wasStopped) {
        diagnostics.recordTerminalArrived(
          localTurnId,
          status: generation.isStopping ? 'cancelled' : 'incomplete',
          bodyLength: (currentDraft?.text.trim().length ?? 0),
          errorCategory: generation.isStopping
              ? 'user_cancelled'
              : 'lifecycle_interrupted',
        );
        finishStoppedReply();
        diagnostics.recordMessageReplaced(
          localTurnId,
          bodyLength:
              (_messageById(messages, draftId)?.text.trim().length ?? 0),
        );
        history.trimConversationMessages(messages);
        history.queueConversationSave(conversationId: conversationId);
      } else if (finalAnswer != null && !generation.terminalCommitted) {
        generation.terminalCommitted = true;
        final BoardGameAiAnswer answer = finalAnswer;
        final String cleanBody = sanitizeAssistantCitationText(
          answer.text,
        ).trim();
        if (cleanBody.isEmpty) {
          // Guard against Screenshot-2: never show green completion when the
          // committed body is missing or empty after protocol cleanup.
          diagnostics.recordTerminalArrived(
            localTurnId,
            status: 'incomplete',
            bodyLength: 0,
            errorCategory: 'empty_body',
          );
          final AiRunSummary? summary = _buildRunSummary(
            generation,
            AiRunStatus.incomplete,
          );
          final String notice = copy.localized(
            '未收到完整回答，请重试。',
            'Did not receive a complete answer. Try again.',
          );
          final ChatMessage incompleteMessage = (currentDraft ?? draftMessage)
              .copyWith(
                text: notice,
                state: ChatMessageState.incomplete,
                clearSource: true,
                evidence: const <EvidenceChunk>[],
                citations: const <RuleCitation>[],
                canRetry: true,
                retryPrompt: trimmed,
                runSummary: summary,
              );
          _replaceMessage(messages, incompleteMessage);
          final provider = streamingReplyProvider(conversationId);
          if (!closed && ref.exists(provider)) {
            ref.read(provider.notifier).replace(incompleteMessage);
          }
          diagnostics.recordMessageReplaced(localTurnId, bodyLength: 0);
          _finishRunPresentation(generation, AiRunStatus.incomplete);
          history.trimConversationMessages(messages);
          history.queueConversationSave(conversationId: conversationId);
        } else {
          diagnostics.recordTerminalArrived(
            localTurnId,
            status: 'completed',
            bodyLength: cleanBody.length,
          );
          final AiRunSummary? summary = _buildRunSummary(
            generation,
            AiRunStatus.completed,
            verifiedCitationCount: answer.citations.length,
          );
          final ChatMessage nextMessage = (currentDraft ?? draftMessage)
              .copyWith(
                text: cleanBody,
                source: answer.source,
                evidence: answer.evidence,
                citations: answer.citations,
                state: ChatMessageState.complete,
                canRetry: false,
                clearRetryPrompt: true,
                runSummary: summary,
              );
          // Commit final message body, citations, and frozen summary BEFORE
          // marking the run completed so no frame can display "Duration 41s"
          // while the body is still missing.
          _replaceMessage(messages, nextMessage);
          final provider = streamingReplyProvider(conversationId);
          if (!closed && ref.exists(provider)) {
            ref.read(provider.notifier).replace(nextMessage);
          }
          diagnostics.recordMessageReplaced(
            localTurnId,
            bodyLength: cleanBody.length,
          );
          _finishRunPresentation(generation, AiRunStatus.completed);
          history.trimConversationMessages(messages);
          history.queueConversationSave(conversationId: conversationId);
          activityLog.record(
            kind: AppActivityKind.aiCompleted,
            title: copy.activityAiCompletedTitle,
            message: copy.activityAiCompletedMessage(game.title),
            conversationId: conversationId,
            messageId: draftId,
          );

          // Stage auto-speech to fire AFTER the send lock is released in
          // finally so TTS playback never blocks the next prompt or inflates
          // generation elapsed time.
          if (!closed &&
              voice.voiceReplyEnabled &&
              history.selectedConversationId == conversationId) {
            pendingAutoSpeak = (
              text: cleanBody,
              messageId: draftId,
              conversationId: conversationId,
              turnId: localTurnId,
            );
          }
        }
      } else if (terminalEvent != null && !generation.terminalCommitted) {
        generation.terminalCommitted = true;
        final AiRunStatus terminalStatus =
            _runStatusFromEvent(terminalEvent.runEvent) ?? AiRunStatus.failed;
        final AiRunEvent? runEvent = terminalEvent.runEvent;
        debugPrint(
          '[chat] stream ended without answer type=${runEvent?.type.name} '
          'stage=${runEvent?.stageId} code=${runEvent?.errorCode} '
          'message=${terminalEvent.errorMessage ?? runEvent?.errorMessage}',
        );
        final ChatMessage? draft = _messageById(messages, draftId);
        final String partialText = sanitizeAssistantCitationText(
          draft?.text ?? '',
        ).trim();
        diagnostics.recordTerminalArrived(
          localTurnId,
          status: terminalStatus.name,
          bodyLength: partialText.length,
          errorCategory: runEvent?.errorCode ?? terminalStatus.name,
        );
        final AiRunSummary? summary = _buildRunSummary(
          generation,
          terminalStatus,
        );
        final String terminalNotice = switch (runEvent?.type) {
          AiRunEventType.incomplete => copy.aiReplyIncomplete,
          AiRunEventType.cancelled => copy.aiReplyIncomplete,
          _ => copy.aiReplyFailed,
        };
        final String reason = _streamFailureReason(
          terminalEvent,
          fallback: runEvent?.detail,
        );
        final String failureNotice = _failureNotice(
          terminalNotice,
          reason: reason,
          attempts: _runAttemptCount(generation),
          progressLines: _confirmedProgressLines(
            generation,
            runResult: terminalRunResult,
          ),
          partialOutputRetained: partialText.isNotEmpty,
        );
        final String text = partialText.isEmpty
            ? failureNotice
            : '$partialText\n\n$failureNotice';
        final ChatMessageState messageState = switch (terminalStatus) {
          AiRunStatus.cancelled => ChatMessageState.cancelled,
          AiRunStatus.incomplete => ChatMessageState.incomplete,
          _ => ChatMessageState.failed,
        };
        final ChatMessage failedMessage = (draft ?? draftMessage).copyWith(
          text: text,
          state: messageState,
          clearSource: true,
          evidence: const <EvidenceChunk>[],
          citations: _confirmedCitations(
            generation,
            runResult: terminalRunResult,
            existing: (draft ?? draftMessage).citations,
          ),
          canRetry: true,
          retryPrompt: trimmed,
          runSummary: summary,
        );
        _replaceMessage(messages, failedMessage);
        final provider = streamingReplyProvider(conversationId);
        if (!closed && ref.exists(provider)) {
          ref.read(provider.notifier).replace(failedMessage);
        }
        diagnostics.recordMessageReplaced(localTurnId, bodyLength: text.length);
        _finishRunPresentation(generation, terminalStatus);
        activityLog.record(
          kind: AppActivityKind.aiFailed,
          title: copy.activityAiFailedTitle,
          message: reason,
          conversationId: conversationId,
          messageId: draftId,
        );
        history.trimConversationMessages(messages);
        history.queueConversationSave(conversationId: conversationId);
      } else if (!generation.terminalCommitted) {
        diagnostics.recordTerminalArrived(
          localTurnId,
          status: 'incomplete',
          bodyLength: 0,
          errorCategory: 'stream_ended_without_answer',
        );
        _finishRunPresentation(generation, AiRunStatus.incomplete);
        throw StateError('The AI stream ended without an answer.');
      }
    } catch (error, stackTrace) {
      deltaBatcher.flush();
      debugPrint('[chat] sendPrompt failed: $error');
      debugPrint('$stackTrace');
      if (!ref.mounted ||
          generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch) {
        return true;
      }
      if (generation.wasStopped) {
        diagnostics.recordTerminalArrived(
          localTurnId,
          status: generation.isStopping ? 'cancelled' : 'incomplete',
          bodyLength:
              (_messageById(messages, draftId)?.text.trim().length ?? 0),
          errorCategory: generation.isStopping
              ? 'user_cancelled'
              : 'lifecycle_interrupted',
        );
        finishStoppedReply();
        diagnostics.recordMessageReplaced(
          localTurnId,
          bodyLength:
              (_messageById(messages, draftId)?.text.trim().length ?? 0),
        );
      } else if (!generation.terminalCommitted) {
        generation.terminalCommitted = true;
        final ChatMessage? currentDraft = _messageById(messages, draftId);
        final String partialText = sanitizeAssistantCitationText(
          currentDraft?.text ?? '',
        ).trim();
        diagnostics.recordTerminalArrived(
          localTurnId,
          status: 'failed',
          bodyLength: partialText.length,
          errorCategory: error.runtimeType.toString(),
        );
        final AiRunSummary? summary = _buildRunSummary(
          generation,
          AiRunStatus.failed,
        );
        final String failureNotice = _failureNotice(
          promptCommitted ? copy.aiReplyFailed : copy.aiPromptNotSaved,
          reason: promptCommitted
              ? _safeStatusError(error)
              : copy.aiConversationNotSaved,
          attempts: promptCommitted ? _runAttemptCount(generation) : 0,
          progressLines: promptCommitted
              ? _confirmedProgressLines(generation)
              : const [],
          partialOutputRetained: partialText.isNotEmpty,
        );
        final String text = partialText.isEmpty
            ? failureNotice
            : '$partialText\n\n$failureNotice';
        final ChatMessage failedMessage = (currentDraft ?? draftMessage)
            .copyWith(
              text: text,
              state: ChatMessageState.failed,
              clearSource: true,
              evidence: const <EvidenceChunk>[],
              citations: promptCommitted
                  ? _confirmedCitations(
                      generation,
                      existing: (currentDraft ?? draftMessage).citations,
                    )
                  : const <RuleCitation>[],
              canRetry: true,
              retryPrompt: trimmed,
              runSummary: summary,
            );
        _replaceMessage(messages, failedMessage);
        final provider = streamingReplyProvider(conversationId);
        if (!closed && ref.exists(provider)) {
          ref.read(provider.notifier).replace(failedMessage);
        }
        diagnostics.recordMessageReplaced(localTurnId, bodyLength: text.length);
        _finishRunPresentation(generation, AiRunStatus.failed);
        activityLog.record(
          kind: AppActivityKind.aiFailed,
          title: copy.activityAiFailedTitle,
          message: promptCommitted
              ? _safeStatusError(error)
              : copy.aiPromptNotSaved,
          conversationId: conversationId,
          messageId: draftId,
        );
      }
      history.trimConversationMessages(messages);
      history.queueConversationSave(conversationId: conversationId);
    } finally {
      deltaBatcher.discard();
      if (!finished.isCompleted) finished.complete();
      if (generation.operationToken == operationToken) {
        // Release the send lock and publish final UI FIRST, then start
        // independent auto-speech so TTS never blocks the next prompt.
        generation.endRequest();
        _publishMessages();
        if (!closed) {
          diagnostics.recordListPublished(localTurnId);
        }
        final autoSpeak = pendingAutoSpeak;
        if (autoSpeak != null &&
            !closed &&
            !switching &&
            voice.voiceReplyEnabled &&
            history.selectedConversationId == autoSpeak.conversationId &&
            !generation.isSending) {
          diagnostics.recordSpeechStarted(autoSpeak.turnId);
          unawaited(
            voice.speakReply(
              autoSpeak.text,
              autoSpeak.messageId,
              autoSpeak.conversationId,
            ),
          );
        }
      }
    }
    return true;
  }

  Future<bool> retryMessage(
    ChatMessage message, {
    required bool useGlobalMode,
  }) async {
    if (!message.canRetry || message.retryPrompt == null) return false;
    return _submitPrompt(
      message.retryPrompt!,
      useGlobalMode: useGlobalMode,
      retryTargetId: message.id,
    );
  }

  Future<bool> retryOrphanedUserMessage(
    ChatMessage userMessage, {
    required bool useGlobalMode,
  }) async {
    if (userMessage.role != ChatRole.user) return false;
    return _submitPrompt(
      userMessage.text,
      useGlobalMode: useGlobalMode,
      retryUserId: userMessage.id,
    );
  }

  Future<bool> regenerateMessage(
    ChatMessage assistantMessage, {
    required bool useGlobalMode,
  }) async {
    if (assistantMessage.role != ChatRole.assistant ||
        assistantMessage.state != ChatMessageState.complete) {
      return false;
    }
    final List<ChatMessage> messages = history.messagesForContext(
      useGlobalMode: useGlobalMode,
    );
    final int index = messages.indexWhere(
      (ChatMessage m) => m.id == assistantMessage.id,
    );
    if (index <= 0 ||
        index != messages.length - 1 ||
        messages[index - 1].role != ChatRole.user) {
      return false;
    }
    return _submitPrompt(
      messages[index - 1].text,
      useGlobalMode: useGlobalMode,
      regenerateTargetId: assistantMessage.id,
    );
  }

  Future<bool> editAndResendMessage(
    ChatMessage userMessage,
    String newPrompt, {
    required bool useGlobalMode,
  }) async {
    if (userMessage.role != ChatRole.user || newPrompt.trim().isEmpty) {
      return false;
    }
    return _submitPrompt(
      newPrompt,
      useGlobalMode: useGlobalMode,
      editTargetId: userMessage.id,
    );
  }

  DateTime _nextMessageTimestamp(DateTime? previous) {
    final now = DateTime.now();
    // Web's wall clock can return the same millisecond for both messages.
    if (previous != null && !now.isAfter(previous)) {
      return previous.add(const Duration(microseconds: 1));
    }
    return now;
  }

  ChatMessage? _messageById(List<ChatMessage> messages, String id) {
    for (final ChatMessage message in messages) {
      if (message.id == id) return message;
    }
    return null;
  }

  void _replaceMessage(List<ChatMessage> messages, ChatMessage replacement) {
    final int index = messages.indexWhere(
      (ChatMessage message) => message.id == replacement.id,
    );
    if (index >= 0) {
      messages[index] = replacement;
    } else {
      messages.add(replacement);
    }
  }
}

/// Finish consumption independently from provider cleanup. A subscription may
/// return a cached cancellation future from outside the current zone; returning
/// it from onCancel can hold stream completion outside a widget's fake clock.
/// Account transitions drain the provider cleanup separately.
Stream<BoardGameAiStreamEvent> _abortableAiStream(
  Stream<BoardGameAiStreamEvent> source,
  Future<void> abort, {
  required void Function(Future<void> cleanup) onCancellation,
}) {
  late StreamSubscription<BoardGameAiStreamEvent> subscription;
  final controller = StreamController<BoardGameAiStreamEvent>();
  bool sourceDone = false;
  bool cancellationStarted = false;
  void cancelSource() {
    if (sourceDone || cancellationStarted) return;
    cancellationStarted = true;
    final cleanup = subscription.cancel();
    onCancellation(cleanup);
    cleanup.catchError((Object error) {
      debugPrint('[chat] provider stream cleanup failed: $error');
    });
  }

  controller.onListen = () {
    subscription = source.listen(
      controller.add,
      onError: controller.addError,
      onDone: () {
        sourceDone = true;
        unawaited(controller.close());
      },
    );
    unawaited(
      abort.then((_) {
        if (controller.isClosed) return;
        cancelSource();
        unawaited(controller.close());
      }),
    );
  };
  // Do not make forwarding stream completion wait for provider cleanup.
  controller.onCancel = cancelSource;
  return controller.stream;
}

typedef AiRunView = ({
  bool isSending,
  bool isStopping,
  String? runId,
  String? localTurnId,
  String? assistantMessageId,
  int attemptNumber,
  AiRunStatus? runStatus,
  List<AiRunEvent> events,
  bool? runExpanded,
  DateTime? startedAt,
  DateTime? completedAt,
  Duration? startedMonotonic,
  Duration? frozenElapsed,
});
// The run owns its event log. Invalidate a leaf signal so only active
// projections refresh, without a dependency back to their controller.
final _runActivityProvider = Provider.autoDispose.family<Object, String>(
  (ref, id) => Object(),
);
final aiRunStateProvider = Provider.autoDispose.family<AiRunView, String>((
  ref,
  id,
) {
  ref.watch(_runActivityProvider(id));
  final controller = ref.watch(aiRunControllerProvider);
  ref.watch(conversationListProvider);
  return controller.snapshot(id);
});
