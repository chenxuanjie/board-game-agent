part of 'ai_run_provider.dart';

extension AppAssistantRunController on AiRunController {
  void _startRunPresentation(
    _ChatGenerationState generation, {
    required String localTurnId,
    required String assistantMessageId,
    required int attemptNumber,
  }) {
    final DateTime startedAt = clock.utcNow();
    final Duration startedMonotonic = clock.monotonicElapsed();
    final String runId = 'client-${startedAt.microsecondsSinceEpoch}';
    generation
      ..runEvents.clear()
      ..eventIds.clear()
      ..cachedEvents = null
      ..localTurnId = localTurnId
      ..assistantMessageId = assistantMessageId
      ..attemptNumber = attemptNumber
      ..runId = runId
      ..runStartedAt = startedAt
      ..turnStartedAtUtc = startedAt
      ..turnStartedMonotonic = startedMonotonic
      ..frozenElapsed = null
      ..runCompletedAt = null
      ..runStatus = null
      ..runSequence = 0
      ..runResult = null
      ..syntheticRun = true;
    _runExpandedByContext[generation.contextKey ?? ''] = true;
    diagnostics.startTurn(
      turnId: localTurnId,
      conversationId: generation.contextKey ?? '',
      assistantMessageId: assistantMessageId,
      attempt: attemptNumber,
      startedAtUtc: startedAt,
      startedMonotonic: startedMonotonic,
    );
    _appendRunEvent(
      generation,
      AiRunEvent(
        runId: runId,
        sequence: generation.runSequence++,
        type: AiRunEventType.runStarted,
        timestamp: startedAt,
        contextKey: history.conversationIdForContext(
          useGlobalMode: generation.useGlobalMode,
        ),
        model: (generation.requestConfig ?? ai.aiApiConfig).model,
      ),
    );
  }

  void _recordRunEvent(_ChatGenerationState generation, AiRunEvent event) {
    if (generation.syntheticRun && event.type == AiRunEventType.runStarted) {
      // Replacing the client placeholder runId with the transport runId must
      // never reset the user-visible monotonic timer or expand/collapse state.
      generation
        ..runEvents.clear()
        ..eventIds.clear()
        ..cachedEvents = null
        ..syntheticRun = false;
    }
    _appendRunEvent(generation, event);
    if (event.runResult != null) {
      generation.runResult = event.runResult;
    }
    final String? turnId = generation.localTurnId;
    if (turnId == null) return;
    switch (event.type) {
      case AiRunEventType.toolStarted:
        final String tool = event.toolName?.trim() ?? '';
        if (tool.isNotEmpty) {
          diagnostics.recordToolStarted(
            turnId,
            toolName: tool,
            toolCallId: event.toolCallId,
          );
        }
      case AiRunEventType.toolCompleted:
        final String tool = event.toolName?.trim() ?? '';
        if (tool.isNotEmpty) {
          diagnostics.recordToolCompleted(
            turnId,
            toolName: tool,
            toolCallId: event.toolCallId,
            outcomeStatus: event.status,
            outcomeCode: event.errorCode,
          );
        }
      case AiRunEventType.retry:
      case AiRunEventType.resumeStarted:
        diagnostics.recordRetry(turnId);
      default:
        break;
    }
  }

  void _appendRunEvent(_ChatGenerationState generation, AiRunEvent event) {
    // Answer text has its own stream. It is neither shown in the activity
    // timeline nor persisted in checkpoints; retaining it here was quadratic.
    if (event.type == AiRunEventType.textDelta) return;
    if (!generation.eventIds.add((event.runId, event.sequence, event.type))) {
      return;
    }
    generation.runEvents.add(event);
    generation.cachedEvents = null;
    generation.runId = event.runId;
    if (event.type == AiRunEventType.runStarted) {
      generation.runStartedAt ??= event.timestamp;
    }
    final AiRunStatus? terminalStatus = _runStatusFromEvent(event);
    if (terminalStatus != null) {
      generation.runStatus = terminalStatus;
      generation.runCompletedAt = event.timestamp;
    }
  }

  void _recordSyntheticProgress(
    _ChatGenerationState generation,
    BoardGameAiStreamEvent event,
  ) {
    if (!generation.syntheticRun) return;
    if (event.status == 'routing') {
      _appendSyntheticStage(generation, 'routing');
    }
    if (event.status == 'searching_rules' || event.status == 'evidence_found') {
      _appendRunEvent(
        generation,
        AiRunEvent(
          runId: generation.runId!,
          sequence: generation.runSequence++,
          type: AiRunEventType.status,
          timestamp: DateTime.now(),
          status: event.status,
          detail: event.statusDetail,
        ),
      );
    }
    if (event.delta.isNotEmpty || event.answer != null) {
      _appendSyntheticStage(generation, 'answering');
    }
  }

  void _appendSyntheticStage(_ChatGenerationState generation, String stageId) {
    final bool exists = generation.runEvents.any(
      (AiRunEvent event) =>
          event.stageId == stageId &&
          (event.type == AiRunEventType.stageStarted ||
              event.type == AiRunEventType.toolStarted),
    );
    if (exists) return;
    final DateTime timestamp = DateTime.now();
    _appendRunEvent(
      generation,
      AiRunEvent(
        runId: generation.runId!,
        sequence: generation.runSequence++,
        type: AiRunEventType.stageStarted,
        timestamp: timestamp,
        stageId: stageId,
        contextKey: generation.contextKey,
        model: (generation.requestConfig ?? ai.aiApiConfig).model,
      ),
    );
  }

  void _completeSyntheticAnswerStage(_ChatGenerationState generation) {
    if (!generation.syntheticRun) return;
    _appendSyntheticStage(generation, 'answering');
    final DateTime timestamp = DateTime.now();
    _appendRunEvent(
      generation,
      AiRunEvent(
        runId: generation.runId!,
        sequence: generation.runSequence++,
        type: AiRunEventType.stageCompleted,
        timestamp: timestamp,
        stageId: 'answering',
        contextKey: generation.contextKey,
        model: (generation.requestConfig ?? ai.aiApiConfig).model,
        stageResult: AiStageResult(
          stageId: 'answering',
          scope: const AiKnowledgeScope.general(),
          status: AiStageStatus.answered,
          model: (generation.requestConfig ?? ai.aiApiConfig).model,
          startedAt: generation.runStartedAt,
          completedAt: timestamp,
        ),
      ),
    );
  }

  void _finishRunPresentation(
    _ChatGenerationState generation,
    AiRunStatus status,
  ) {
    final Duration? startedMono = generation.turnStartedMonotonic;
    final DateTime? startedUtc =
        generation.turnStartedAtUtc ?? generation.runStartedAt;
    if (generation.frozenElapsed == null) {
      if (startedMono != null) {
        final Duration elapsed = clock.monotonicElapsed() - startedMono;
        generation.frozenElapsed = elapsed.isNegative ? Duration.zero : elapsed;
      } else if (startedUtc != null) {
        final Duration elapsed = clock.utcNow().difference(startedUtc);
        generation.frozenElapsed = elapsed.isNegative ? Duration.zero : elapsed;
      }
    }
    if (generation.runStatus != null && generation.runCompletedAt != null) {
      generation.runStatus = status;
      if (generation.contextKey != null && status == AiRunStatus.completed) {
        _runExpandedByContext[generation.contextKey!] = false;
      }
      _persistRunCheckpoint(generation, status);
      return;
    }
    if (generation.syntheticRun && status == AiRunStatus.completed) {
      _completeSyntheticAnswerStage(generation);
    }
    final DateTime completedAt =
        startedUtc != null && generation.frozenElapsed != null
        ? startedUtc.add(generation.frozenElapsed!)
        : clock.utcNow();
    generation
      ..runStatus = status
      ..runCompletedAt = completedAt;
    if (generation.contextKey != null && status == AiRunStatus.completed) {
      _runExpandedByContext[generation.contextKey!] = false;
    }
    if (!_hasTerminalRunEvent(generation)) {
      final AiRunEventType type = switch (status) {
        AiRunStatus.completed => AiRunEventType.completed,
        AiRunStatus.cancelled => AiRunEventType.cancelled,
        AiRunStatus.incomplete => AiRunEventType.incomplete,
        AiRunStatus.failed => AiRunEventType.failed,
      };
      _appendRunEvent(
        generation,
        AiRunEvent(
          runId:
              generation.runId ??
              'client-${completedAt.microsecondsSinceEpoch}',
          sequence: generation.runSequence++,
          type: type,
          timestamp: completedAt,
          contextKey: generation.contextKey,
          model: (generation.requestConfig ?? ai.aiApiConfig).model,
        ),
      );
    }
    _persistRunCheckpoint(generation, status);
  }

  void _persistRunCheckpoint(
    _ChatGenerationState generation,
    AiRunStatus status,
  ) {
    final String? conversationId = generation.contextKey;
    if (conversationId == null || conversationId.isEmpty) return;
    final AiConversation? conversation = history.records[conversationId];
    if (conversation == null || generation.runEvents.isEmpty) return;
    final AiRunEvent terminal = generation.runEvents.lastWhere(
      (AiRunEvent event) =>
          event.type == AiRunEventType.completed ||
          event.type == AiRunEventType.failed ||
          event.type == AiRunEventType.incomplete ||
          event.type == AiRunEventType.cancelled,
      orElse: () => generation.runEvents.last,
    );
    final AiRunEvent first = generation.runEvents.first;
    final List<AiRunEvent> checkpointEvents = generation.runEvents
        .where((AiRunEvent event) => event.type != AiRunEventType.textDelta)
        .toList(growable: false);
    final List<AiRunEvent> boundedEvents = checkpointEvents.length <= 240
        ? checkpointEvents
        : checkpointEvents.sublist(checkpointEvents.length - 240);
    final AiRunCheckpoint checkpoint = AiRunCheckpoint(
      runId: generation.runId ?? first.runId,
      status: status,
      events: List<AiRunEvent>.unmodifiable(boundedEvents),
      responseId: terminal.responseId,
      sessionId: terminal.sessionId,
      contextKey: terminal.contextKey ?? conversationId,
      model:
          terminal.model ?? (generation.requestConfig ?? ai.aiApiConfig).model,
      startedAt:
          generation.turnStartedAtUtc ??
          generation.runStartedAt ??
          first.timestamp,
      completedAt: generation.runCompletedAt ?? terminal.timestamp,
      errorCode: terminal.errorCode,
      errorMessage: terminal.errorMessage,
    );
    conversation.lastRun = checkpoint;
    history.queueConversationSave(conversationId: conversationId);
  }

  bool _hasTerminalRunEvent(_ChatGenerationState generation) {
    return generation.runEvents.any(
      (AiRunEvent event) =>
          event.type == AiRunEventType.completed ||
          event.type == AiRunEventType.failed ||
          event.type == AiRunEventType.incomplete ||
          event.type == AiRunEventType.cancelled,
    );
  }

  AiRunStatus? _runStatusFromEvent(AiRunEvent? event) {
    return switch (event?.type) {
      AiRunEventType.completed => AiRunStatus.completed,
      AiRunEventType.cancelled => AiRunStatus.cancelled,
      AiRunEventType.incomplete => AiRunStatus.incomplete,
      AiRunEventType.failed => AiRunStatus.failed,
      _ => null,
    };
  }
}
