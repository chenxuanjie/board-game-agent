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
import '../models/rule_citation.dart';
import '../services/ai_error_presenter.dart';
import '../services/ai_service.dart';
import 'assistant_domain.dart';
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
  AiRunController(super.ref, super.scope, super.services);
  @override
  String get participantId => 'aiRunController';

  Conversations get history => ref.read(conversationListProvider);
  VoiceController get voice => ref.read(voiceControllerProvider);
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
    return (
      isSending: isConversationRunning(id),
      runId: generation.runId,
      runStatus: generation.runStatus,
      events: generation.eventSnapshot,
      runExpanded: _runExpandedByContext[id],
      startedAt: generation.runStartedAt,
      completedAt: generation.runCompletedAt,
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
        ..contextKey = null
        ..runStartedAt = null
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
    publish();
  }

  final Set<Future<void>> _providerCleanups = {};
  String? _lastPromptSaveError;
  String? get lastPromptSaveError => _lastPromptSaveError;
  final Map<String, _ChatGenerationState> _generationStates =
      <String, _ChatGenerationState>{};
  final Map<String, bool> _runExpandedByContext = <String, bool>{};
  bool get isSending => isSendingForContext(useGlobalMode: false);
  bool isSendingForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).isSending;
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
    if (_runExpandedByContext[key] == expanded) return;
    _runExpandedByContext[key] = expanded;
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
          ..runEvents.clear()
          ..runEvents.addAll(checkpoint.events)
          ..eventIds.clear()
          ..eventIds.addAll(
            checkpoint.events.map((e) => (e.runId, e.sequence, e.type)),
          )
          ..cachedEvents = null
          ..runStartedAt = checkpoint.startedAt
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
    final _ChatGenerationState generation = _generationStateForContext(
      useGlobalMode: useGlobalMode,
    );
    generation.stop(_StopReason.user);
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
    if (retryTargetId != null) {
      final index = messages.indexWhere((m) => m.id == retryTargetId);
      if (index < 0 ||
          !messages[index].canRetry ||
          messages[index].retryPrompt?.trim() != trimmed) {
        return false;
      }
      retryStart = index;
      retryEnd = index + 1;
      if (index > 0 &&
          messages[index - 1].role == ChatRole.user &&
          messages[index - 1].text.trim() == trimmed) {
        retryStart = index - 1;
        retryMessageId = messages[index - 1].id;
      }
    }

    final userMessage = ChatMessage(
      id: retryMessageId ?? '${const Uuid().v4()}-user',
      role: ChatRole.user,
      text: trimmed,
      timestamp: _nextMessageTimestamp(messages.lastOrNull?.timestamp),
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

    if (retryStart != null) messages.removeRange(retryStart, retryEnd!);
    final firstSubmission = !messages.any((item) => item.role == ChatRole.user);
    messages.add(userMessage);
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
    generation
      ..useGlobalMode = useGlobalMode
      ..requestConfig = requestConfig
      ..contextKey = conversationId
      ..userMessageId = userMessage.id;
    _startRunPresentation(generation);
    final String draftId = '${const Uuid().v4()}-assistant';
    final ChatMessage draftMessage = ChatMessage(
      id: draftId,
      role: ChatRole.assistant,
      text: '',
      timestamp: _nextMessageTimestamp(userMessage.timestamp),
      state: ChatMessageState.streaming,
    );
    messages.add(draftMessage);
    _publishMessages();
    final StreamTextBatcher deltaBatcher = StreamTextBatcher((String delta) {
      if (switching ||
          generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch) {
        return;
      }
      final ChatMessage? current = _messageById(messages, draftId);
      if (current == null) return;
      _replaceMessage(
        messages,
        current.copyWith(text: '${current.text}$delta'),
      );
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
    final replyCopy = copy;
    void finishStoppedReply() {
      _finishRunPresentation(generation, AiRunStatus.cancelled);
      final draft = _messageById(messages, draftId);
      if (draft == null) return;
      final reply = generation.stoppedReply(
        draft,
        promptCommitted: promptCommitted,
        prompt: trimmed,
        copy: replyCopy,
        answer: finalAnswer,
      );
      if (reply == null) {
        messages.removeWhere((item) => item.id == draftId);
      } else {
        _replaceMessage(messages, reply);
      }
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
          conversationHistory: List<ChatMessage>.unmodifiable(
            messages.where((ChatMessage item) => item.id != draftId),
          ),
          useCurrentGameKnowledge: useCurrentGameKnowledge,
          abortTrigger: generationAbort,
        ),
        generationAbort,
        onCancellation: _trackProviderCleanup,
      )) {
        if (switching ||
            generation.wasStopped ||
            generation.operationToken != operationToken ||
            generation.contextEpoch != contextEpoch) {
          break;
        }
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
        finishStoppedReply();
        history.trimConversationMessages(messages);
        history.queueConversationSave(conversationId: conversationId);
      } else if (finalAnswer != null) {
        _finishRunPresentation(generation, AiRunStatus.completed);
        final BoardGameAiAnswer answer = finalAnswer;
        final ChatMessage nextMessage = (currentDraft ?? draftMessage).copyWith(
          text: answer.text,
          source: answer.source,
          evidence: answer.evidence,
          citations: answer.citations,
          state: ChatMessageState.complete,
          canRetry: false,
          retryPrompt: null,
        );
        _replaceMessage(messages, nextMessage);
        history.trimConversationMessages(messages);
        history.queueConversationSave(conversationId: conversationId);
        activityLog.record(
          kind: AppActivityKind.aiCompleted,
          title: copy.activityAiCompletedTitle,
          message: copy.activityAiCompletedMessage(game.title),
          conversationId: conversationId,
          messageId: draftId,
        );

        // TTS can hold the request open for the full playback duration.
        // Publish the final text and citations before handing it to speech.
        if (!closed &&
            voice.voiceReplyEnabled &&
            history.selectedConversationId == conversationId) {
          history.publish();
          await voice.speakReply(answer.text, draftId, conversationId);
        }
      } else if (terminalEvent != null) {
        _finishRunPresentation(
          generation,
          _runStatusFromEvent(terminalEvent.runEvent) ?? AiRunStatus.failed,
        );
        final AiRunEvent? runEvent = terminalEvent.runEvent;
        debugPrint(
          '[chat] stream ended without answer type=${runEvent?.type.name} '
          'stage=${runEvent?.stageId} code=${runEvent?.errorCode} '
          'message=${terminalEvent.errorMessage ?? runEvent?.errorMessage}',
        );
        final ChatMessage? draft = _messageById(messages, draftId);
        final String partialText = draft?.text.trim() ?? '';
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
            : '${draft!.text}\n\n$failureNotice';
        _replaceMessage(
          messages,
          (draft ?? draftMessage).copyWith(
            text: text,
            state: ChatMessageState.failed,
            canRetry: true,
            retryPrompt: trimmed,
          ),
        );
        activityLog.record(
          kind: AppActivityKind.aiFailed,
          title: copy.activityAiFailedTitle,
          message: reason,
          conversationId: conversationId,
          messageId: draftId,
        );
        history.trimConversationMessages(messages);
        history.queueConversationSave(conversationId: conversationId);
      } else {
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
        finishStoppedReply();
      } else {
        _finishRunPresentation(generation, AiRunStatus.failed);
        final ChatMessage? currentDraft = _messageById(messages, draftId);
        final String partialText = currentDraft?.text.trim() ?? '';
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
            : '${currentDraft!.text}\n\n$failureNotice';
        _replaceMessage(
          messages,
          (currentDraft ?? draftMessage).copyWith(
            text: text,
            state: ChatMessageState.failed,
            canRetry: true,
            retryPrompt: trimmed,
          ),
        );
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
      deltaBatcher.dispose();
      if (!finished.isCompleted) finished.complete();
      if (generation.operationToken == operationToken) {
        generation.endRequest();
        _publishMessages();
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
  String? runId,
  AiRunStatus? runStatus,
  List<AiRunEvent> events,
  bool? runExpanded,
  DateTime? startedAt,
  DateTime? completedAt,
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
