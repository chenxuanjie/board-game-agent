import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/ai_run.dart';
import '../../../features/assistant/models/chat_message.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../features/assistant/services/citation_text_sanitizer.dart';
import '../../../features/assistant/state/ai_run_provider.dart';
import '../../../features/assistant/state/assistant_turn_diagnostics.dart';
import '../../../features/assistant/state/streaming_reply_provider.dart';

/// Formats elapsed turn duration with tabular-friendly whole seconds.
///
/// - `0–59s`: `已用 9 秒` / `用时 9 秒` (EN: `9s` / `Duration 9s`)
/// - `60s–59m59s`: `已用 1 分 00 秒` / `用时 1 分 08 秒` (EN: `1m 00s` / `Duration 1m 08s`)
/// - `>= 1h`: `已用 1 小时 02 分 05 秒` / `用时 1 小时 02 分 05 秒`
String formatAssistantElapsed(
  Duration duration, {
  required bool isChinese,
  required bool active,
}) {
  final int totalSeconds = duration.isNegative ? 0 : duration.inSeconds;
  final int hours = totalSeconds ~/ 3600;
  final int minutes = (totalSeconds % 3600) ~/ 60;
  final int seconds = totalSeconds % 60;
  String pad2(int value) => value.toString().padLeft(2, '0');
  if (isChinese) {
    final String prefix = active ? '已用 ' : '用时 ';
    if (hours > 0) {
      return '$prefix$hours 小时 ${pad2(minutes)} 分 ${pad2(seconds)} 秒';
    }
    if (minutes > 0) {
      return '$prefix$minutes 分 ${pad2(seconds)} 秒';
    }
    return '$prefix$seconds 秒';
  }
  final String prefix = active ? '' : 'Duration ';
  if (hours > 0) {
    return '$prefix${hours}h ${pad2(minutes)}m ${pad2(seconds)}s';
  }
  if (minutes > 0) {
    return '$prefix${minutes}m ${pad2(seconds)}s';
  }
  return '$prefix${seconds}s';
}

/// Returns whether a legacy conversation-level [run] (without an explicit
/// `assistantMessageId`) can unambiguously be attached to [index].
bool _canAttachLegacyRunToIndex({
  required List<ChatMessage> messages,
  required int index,
  required int lastAssistantIndex,
  required AiRunView run,
}) {
  if (index != lastAssistantIndex || index < 0) return false;
  if (run.assistantMessageId != null && run.assistantMessageId!.isNotEmpty) {
    return false;
  }
  if (!run.isSending && run.events.isEmpty && run.runStatus == null) {
    return false;
  }
  if (messages[index].runSummary != null) return false;
  // If any message in the conversation already carries a per-message summary,
  // legacy conversation-wide `lastRun` ownership is ambiguous.
  if (messages.any((ChatMessage m) => m.runSummary != null)) return false;
  // Attach only if this is the final message or the run is still active.
  return run.isSending || index == messages.length - 1;
}

/// Returns whether the trailing (pre-draft) [AiRunActivity] row should be
/// appended after [messages].
bool shouldShowTrailingRunActivity({
  required List<ChatMessage> messages,
  required AiRunView run,
}) {
  final bool hasRun =
      run.isSending || run.events.isNotEmpty || run.runStatus != null;
  if (!hasRun) return false;
  final String? boundId = run.assistantMessageId;
  if (boundId != null && boundId.isNotEmpty) {
    return !messages.any((ChatMessage m) => m.id == boundId);
  }
  final int lastAssistantIndex = messages.lastIndexWhere(
    (ChatMessage m) => m.role == ChatRole.assistant,
  );
  if (lastAssistantIndex < 0) return true;
  return !_canAttachLegacyRunToIndex(
        messages: messages,
        index: lastAssistantIndex,
        lastAssistantIndex: lastAssistantIndex,
        run: run,
      ) &&
      run.isSending;
}

/// Builds the [AiRunActivity] attached to a single assistant [message], or null
/// if the message has neither an active run nor a persisted summary.
///
/// Enforces Bug 14 isolation:
/// - Active/bound run attaches strictly to `run.assistantMessageId == message.id`.
/// - Historical messages render their own persisted [ChatMessage.runSummary].
/// - Expand/collapse state is isolated per message ID.
Widget? buildMessageRunActivity({
  required List<ChatMessage> messages,
  required int index,
  required String conversationId,
  required AiRunView run,
  required AppPalette palette,
  required AppCopy copy,
  required AssistantClock clock,
  required bool? Function(String messageId) expandedForMessage,
  required void Function(String messageId, bool expanded) onExpandedForMessage,
  VoidCallback? onRetry,
}) {
  final ChatMessage message = messages[index];
  if (message.role != ChatRole.assistant) return null;
  final bool targetHasBody = sanitizeAssistantCitationText(
    message.text,
  ).trim().isNotEmpty;
  final bool hasRun =
      run.isSending || run.events.isNotEmpty || run.runStatus != null;
  final bool isBoundLiveRun =
      hasRun &&
      run.assistantMessageId != null &&
      run.assistantMessageId == message.id;

  Widget wrapLiveBody(Widget Function(bool hasVisibleBody) build) {
    if (targetHasBody || !(run.isSending || message.isStreaming)) {
      return build(targetHasBody);
    }
    return Consumer(
      builder: (BuildContext _, WidgetRef ref, Widget? _) {
        final bool liveHasBody = ref.watch(
          streamingReplyProvider(conversationId).select(
            (ChatMessage? m) =>
                m != null &&
                m.id == message.id &&
                sanitizeAssistantCitationText(m.text).trim().isNotEmpty,
          ),
        );
        return build(liveHasBody);
      },
    );
  }

  if (isBoundLiveRun) {
    return wrapLiveBody(
      (bool liveHasBody) => AiRunActivity(
        key: ValueKey<String>('assistant-run-activity-${message.id}'),
        events: run.events,
        isRunning: run.isSending,
        isStopping: run.isStopping,
        runStatus: run.runStatus,
        localTurnId: run.localTurnId ?? '${message.id}#${run.attemptNumber}',
        startedAt: run.startedAt,
        completedAt: run.completedAt,
        startedMonotonic: run.startedMonotonic,
        frozenElapsed: run.frozenElapsed,
        hasVisibleBody: liveHasBody,
        onRetry: onRetry,
        clock: clock,
        palette: palette,
        copy: copy,
        contextKey: '$conversationId:${message.id}',
        initialExpanded: expandedForMessage(message.id) ?? run.runExpanded,
        onExpandedChanged: (bool expanded) =>
            onExpandedForMessage(message.id, expanded),
      ),
    );
  }

  final AiRunSummary? summary = message.runSummary;
  if (summary != null) {
    return AiRunActivity(
      key: ValueKey<String>('assistant-run-activity-${message.id}'),
      events: summary.toDisplayEvents(),
      isRunning: false,
      isStopping: false,
      runStatus: summary.status,
      localTurnId: '${message.id}#${summary.attemptNumber}',
      startedAt: summary.startedAt,
      completedAt: summary.completedAt,
      frozenElapsed: summary.duration,
      hasVisibleBody: targetHasBody,
      onRetry: onRetry,
      clock: clock,
      palette: palette,
      copy: copy,
      contextKey: '$conversationId:${message.id}',
      initialExpanded: expandedForMessage(message.id) ?? false,
      onExpandedChanged: (bool expanded) =>
          onExpandedForMessage(message.id, expanded),
    );
  }

  final int lastAssistantIndex = messages.lastIndexWhere(
    (ChatMessage m) => m.role == ChatRole.assistant,
  );
  if (_canAttachLegacyRunToIndex(
    messages: messages,
    index: index,
    lastAssistantIndex: lastAssistantIndex,
    run: run,
  )) {
    return wrapLiveBody(
      (bool liveHasBody) => AiRunActivity(
        key: ValueKey<String>('assistant-run-activity-${message.id}'),
        events: run.events,
        isRunning: run.isSending,
        isStopping: run.isStopping,
        runStatus: run.runStatus,
        localTurnId: run.localTurnId ?? message.id,
        startedAt: run.startedAt,
        completedAt: run.completedAt,
        startedMonotonic: run.startedMonotonic,
        frozenElapsed: run.frozenElapsed,
        hasVisibleBody: liveHasBody,
        onRetry: onRetry,
        clock: clock,
        palette: palette,
        copy: copy,
        contextKey: '$conversationId:${message.id}',
        initialExpanded: expandedForMessage(message.id) ?? run.runExpanded,
        onExpandedChanged: (bool expanded) =>
            onExpandedForMessage(message.id, expanded),
      ),
    );
  }

  return null;
}

/// Presents the safe, user-facing activity and Codex-style live elapsed timer
/// of one AI answer.
///
/// This is deliberately a compact response activity area rather than a second
/// chat bubble or a diagnostic console. Provider event names, raw output items,
/// raw JSON payloads, and hidden reasoning are never shown here.
class AiRunActivity extends StatefulWidget {
  const AiRunActivity({
    super.key,
    required this.events,
    required this.isRunning,
    required this.palette,
    required this.copy,
    this.contextKey,
    this.initialExpanded,
    this.onExpandedChanged,
    this.runStatus,
    this.localTurnId,
    this.startedAt,
    this.completedAt,
    this.startedMonotonic,
    this.frozenElapsed,
    this.isStopping = false,
    this.hasVisibleBody = true,
    this.isSyncingBody = false,
    this.onRetry,
    this.clock,
  });

  final List<AiRunEvent> events;
  final bool isRunning;
  final AppPalette palette;
  final AppCopy copy;
  final String? contextKey;
  final bool? initialExpanded;
  final ValueChanged<bool>? onExpandedChanged;
  final AiRunStatus? runStatus;
  final String? localTurnId;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final Duration? startedMonotonic;
  final Duration? frozenElapsed;
  final bool isStopping;
  final bool hasVisibleBody;
  final bool isSyncingBody;
  final VoidCallback? onRetry;
  final AssistantClock? clock;

  @override
  State<AiRunActivity> createState() => _AiRunActivityState();
}

class _AiRunActivityState extends State<AiRunActivity> {
  static final AssistantClock _defaultClock = AssistantClock.system();

  List<AiRunEvent> get events => widget.events;
  bool get isRunning => widget.isRunning;
  AppPalette get palette => widget.palette;
  AppCopy get copy => widget.copy;
  bool? get initialExpanded => widget.initialExpanded;
  ValueChanged<bool>? get onExpandedChanged => widget.onExpandedChanged;
  AssistantClock get _clock => widget.clock ?? _defaultClock;

  List<AiRunEvent>? _projectedEvents;
  bool? _projectedChinese;
  int _projectedLength = -1;
  AiRunEvent? _projectedLast;
  _ProjectedRunActivity _projection = const _ProjectedRunActivity();
  Duration? _projectedEventDuration;

  @override
  Widget build(BuildContext context) {
    if (!isRunning && events.isEmpty && widget.runStatus == null) {
      return const SizedBox.shrink();
    }

    if (!identical(_projectedEvents, events) ||
        _projectedLength != events.length ||
        !identical(_projectedLast, events.lastOrNull) ||
        _projectedChinese != copy.isChinese) {
      _projectedEvents = events;
      _projectedLength = events.length;
      _projectedLast = events.lastOrNull;
      _projectedChinese = copy.isChinese;
      _projection = _projectActivity();
      _projectedEventDuration = _eventSpanDuration();
    }

    final _ProjectedRunActivity projected = _projection;
    final List<_ActivityStep> steps = projected.steps;

    // Resolve terminal status; a completed answer with frozenElapsed stops
    // ticking immediately so subsequent TTS playback is never counted.
    final AiRunStatus? effectiveStatus =
        widget.runStatus ?? projected.terminalStatus;
    final bool bodyCommittedAndFrozen =
        effectiveStatus == AiRunStatus.completed &&
        widget.hasVisibleBody &&
        widget.frozenElapsed != null;
    final bool isActive = isRunning && !bodyCommittedAndFrozen;
    final bool isHealthyCompleted =
        !isActive &&
        effectiveStatus == AiRunStatus.completed &&
        widget.hasVisibleBody;
    final bool isMissingBodyTerminal =
        !isActive &&
        effectiveStatus == AiRunStatus.completed &&
        !widget.hasVisibleBody;

    final Duration? trustworthyCompletedDuration = _resolveCompletedDuration(
      isActive: isActive,
      hasReliableCheckpointSpan:
          widget.startedAt != null &&
          widget.completedAt != null &&
          !widget.completedAt!.isBefore(widget.startedAt!),
    );

    final _SummaryState summary = _resolveSummaryState(
      isActive: isActive,
      isHealthyCompleted: isHealthyCompleted,
      isMissingBodyTerminal: isMissingBodyTerminal,
      effectiveStatus: effectiveStatus,
      projected: projected,
    );

    Widget buildTimeline(bool expandDetails) {
      final List<_ActivityStep> visibleSteps = _timelineStepsForDisplay(
        steps: steps,
        isActive: isActive,
        summaryLabel: summary.label,
      );
      if (visibleSteps.isEmpty) {
        final List<String> activeDetailLines = _activeDetailLinesOnly(
          projected: projected,
          isActive: isActive,
          summaryLabel: summary.label,
        );
        if (activeDetailLines.isNotEmpty) {
          return Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 4),
            child: _ActivityDetailBox(
              lines: activeDetailLines,
              palette: palette,
            ),
          );
        }
        return const SizedBox.shrink();
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: palette.outline.withValues(alpha: isActive ? 0.38 : 0.18),
              width: 1,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int index = 0; index < visibleSteps.length; index++)
                Padding(
                  padding: EdgeInsets.only(
                    bottom: index == visibleSteps.length - 1 ? 0 : 7,
                  ),
                  child: _ActivityStepTile(
                    key: ValueKey<String>(visibleSteps[index].key),
                    step: visibleSteps[index],
                    palette: palette,
                    isChinese: copy.isChinese,
                    isRunning: isActive,
                    isRunCompleted: isHealthyCompleted,
                    forceExpanded: expandDetails,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final bool hasExpandableContent =
        steps.isNotEmpty &&
        (_timelineStepsForDisplay(
              steps: steps,
              isActive: isActive,
              summaryLabel: summary.label,
            ).isNotEmpty ||
            _activeDetailLinesOnly(
              projected: projected,
              isActive: isActive,
              summaryLabel: summary.label,
            ).isNotEmpty);

    final bool isCancelledWithoutBody =
        !isActive &&
        effectiveStatus == AiRunStatus.cancelled &&
        !widget.hasVisibleBody;
    return _AiRunActivityView(
      turnIdentity:
          widget.localTurnId ?? (events.isEmpty ? null : events.first.runId),
      isActive: isActive,
      isHealthyCompleted: isHealthyCompleted,
      summary: summary,
      clock: _clock,
      startedAt: widget.startedAt ?? projected.firstTimestamp,
      startedMonotonic: widget.startedMonotonic,
      completedDuration: trustworthyCompletedDuration,
      fallbackActiveDuration: _projectedEventDuration,
      hasExpandableContent: hasExpandableContent,
      onRetry: (isMissingBodyTerminal || isCancelledWithoutBody)
          ? widget.onRetry
          : null,
      palette: palette,
      copy: copy,
      initialExpanded: initialExpanded,
      onExpandedChanged: onExpandedChanged,
      timelineBuilder: buildTimeline,
    );
  }

  Duration? _resolveCompletedDuration({
    required bool isActive,
    required bool hasReliableCheckpointSpan,
  }) {
    if (isActive) return null;
    if (widget.frozenElapsed != null) {
      return widget.frozenElapsed!.isNegative
          ? Duration.zero
          : widget.frozenElapsed!;
    }
    if (hasReliableCheckpointSpan) {
      return widget.completedAt!.difference(widget.startedAt!);
    }
    // Fall back to event span only when there is no explicit inconsistent
    // checkpoint range and the events carry distinct timestamps.
    if (widget.startedAt == null &&
        widget.completedAt == null &&
        _projectedEventDuration != null) {
      return _projectedEventDuration;
    }
    return null;
  }

  Duration? _eventSpanDuration() {
    if (events.length < 2) return null;
    final List<AiRunEvent> ordered = events.toList(growable: false)
      ..sort((AiRunEvent a, AiRunEvent b) {
        final int sequence = a.sequence.compareTo(b.sequence);
        return sequence != 0 ? sequence : a.timestamp.compareTo(b.timestamp);
      });
    final Duration duration = ordered.last.timestamp.difference(
      ordered.first.timestamp,
    );
    return duration.isNegative ? null : duration;
  }

  _SummaryState _resolveSummaryState({
    required bool isActive,
    required bool isHealthyCompleted,
    required bool isMissingBodyTerminal,
    required AiRunStatus? effectiveStatus,
    required _ProjectedRunActivity projected,
  }) {
    if (isActive) {
      if (widget.isStopping) {
        return _SummaryState(
          kind: _SummaryKind.active,
          label: _text('正在停止', 'Stopping'),
        );
      }
      if (projected.isReconnecting) {
        return _SummaryState(
          kind: _SummaryKind.active,
          label: _text('正在恢复回答', 'Restoring answer'),
        );
      }
      if (projected.isResumingTool) {
        return _SummaryState(
          kind: _SummaryKind.active,
          label: _text('正在续接工具结果', 'Resuming tool results'),
        );
      }
      final _ActivityStep? activeStep = projected.activeStep;
      if (activeStep != null) {
        return _SummaryState(
          kind: _SummaryKind.active,
          label: activeStep.runningTitle,
        );
      }
      if (widget.hasVisibleBody && projected.hasTextStageOrBody) {
        return _SummaryState(
          kind: _SummaryKind.active,
          label: _text('正在生成回答', 'Generating answer'),
        );
      }
      if (projected.steps.isNotEmpty) {
        return _SummaryState(
          kind: _SummaryKind.active,
          label: _text('正在整理回答', 'Organizing answer'),
        );
      }
      return _SummaryState(
        kind: _SummaryKind.active,
        label: _text('正在准备回答', 'Preparing answer'),
      );
    }

    if (isHealthyCompleted) {
      return _SummaryState(
        kind: _SummaryKind.completed,
        label: _text('已完成', 'Completed'),
      );
    }

    if (isMissingBodyTerminal) {
      return widget.isSyncingBody
          ? _SummaryState(
              kind: _SummaryKind.active,
              label: _text('正在同步回答', 'Syncing answer'),
            )
          : _SummaryState(
              kind: _SummaryKind.incomplete,
              label: _text('未收到完整回答', 'Incomplete answer'),
            );
    }

    return switch (effectiveStatus) {
      AiRunStatus.cancelled => _SummaryState(
        kind: _SummaryKind.cancelled,
        label: _text('已停止', 'Stopped'),
      ),
      AiRunStatus.failed => _SummaryState(
        kind: _SummaryKind.failed,
        label: projected.isTimeoutFailure
            ? _text('请求超时', 'Timed out')
            : _text('回答失败', 'Answer failed'),
      ),
      AiRunStatus.incomplete || null => _SummaryState(
        kind: _SummaryKind.incomplete,
        label: _text('未收到完整回答', 'Incomplete answer'),
      ),
      AiRunStatus.completed => _SummaryState(
        kind: _SummaryKind.completed,
        label: _text('已完成', 'Completed'),
      ),
    };
  }

  List<_ActivityStep> _timelineStepsForDisplay({
    required List<_ActivityStep> steps,
    required bool isActive,
    required String summaryLabel,
  }) {
    final visible = <_ActivityStep>[];
    for (final step in steps) {
      if (step.stageId == 'search_game_rules' &&
          visible.lastOrNull?.stageId == step.stageId &&
          step.status == _ActivityStepStatus.completed) {
        while (visible.lastOrNull?.stageId == step.stageId &&
            const {
              _ActivityStepStatus.completed,
              _ActivityStepStatus.failed,
            }.contains(visible.last.status)) {
          visible.removeLast();
        }
      }
      visible.add(step);
    }
    if (!isActive) return visible;
    return visible
        .where(
          (_ActivityStep step) =>
              !(step.status == _ActivityStepStatus.running &&
                  step.runningTitle == summaryLabel),
        )
        .toList(growable: false);
  }

  List<String> _activeDetailLinesOnly({
    required _ProjectedRunActivity projected,
    required bool isActive,
    required String summaryLabel,
  }) {
    if (!isActive) return const <String>[];
    final _ActivityStep? step = projected.activeStep;
    if (step == null || step.runningTitle != summaryLabel) {
      return const <String>[];
    }
    final List<String> lines = <String>[
      ...step.detailLines,
      if (step.detail.trim().isNotEmpty &&
          step.detail.trim() != step.runningTitle.trim())
        step.detail.trim(),
      if (step.expandedDetail?.trim().isNotEmpty ?? false)
        ...step.expandedDetail!
            .split('\n')
            .map((String line) => line.trim())
            .where((String line) => line.isNotEmpty),
    ];
    return lines.toSet().toList(growable: false);
  }

  _ProjectedRunActivity _projectActivity() {
    final Map<String, _ActivityStep> byKey = <String, _ActivityStep>{};
    final Map<String, _ActivityStep> byToolCallId = <String, _ActivityStep>{};
    final Map<String, List<_ActivityStep>> openToolsByName =
        <String, List<_ActivityStep>>{};
    final List<_ActivityStep> ordered = <_ActivityStep>[];
    final List<String> pendingStageIds = <String>[];
    String? lastStageKey;
    _ActivityStep? active;
    _ActivityStep? connectionStep;
    final List<String> connectionDetails = <String>[];
    int toolOccurrenceCounter = 0;
    bool isReconnecting = false;
    bool isResumingTool = false;
    bool isTimeoutFailure = false;
    bool hasTextStageOrBody = false;

    _ActivityStep createStage(String id, {String? customKey}) {
      final _StageMeta meta = _stageMeta(id);
      final String key = customKey ?? 'stage:$id';
      final _ActivityStep step = _ActivityStep(
        key: key,
        stageId: id,
        runningTitle: meta.runningTitle,
        completedTitle: meta.completedTitle,
        failedTitle: meta.failedTitle,
        emptyTitle: meta.emptyTitle,
        unavailableTitle: meta.unavailableTitle,
        unknownTitle: meta.unknownTitle,
        cancelledTitle: meta.cancelledTitle,
        detail: meta.runningDetail,
        defaultDetail: meta.runningDetail,
        icon: meta.icon,
      );
      byKey[key] = step;
      ordered.add(step);
      return step;
    }

    _ActivityStep? stageFor(String id) {
      if (id.trim().isEmpty) return null;
      final String key = 'stage:$id';
      return byKey[key] ?? createStage(id);
    }

    _ActivityStep ensureConnectionStep() {
      return connectionStep ??= (() {
        final _ActivityStep step = _ActivityStep(
          key: 'connection',
          stageId: 'connection',
          runningTitle: _text('正在恢复连接', 'Resuming connection'),
          completedTitle: _text('已恢复连接', 'Connection resumed'),
          failedTitle: _text('恢复连接失败', 'Resume failed'),
          detail: _text('正在恢复连接', 'Restoring the connection'),
          icon: Icons.refresh_rounded,
        );
        ordered.add(step);
        return step;
      })();
    }

    void addCitation(_ActivityStep step, RuleCitation citation) {
      final String key = _citationKey(citation);
      final bool alreadyAdded = step.citations.any(
        (RuleCitation existing) => _citationKey(existing) == key,
      );
      if (!alreadyAdded) step.citations.add(citation);
    }

    void addInspectedSource(_ActivityStep step, RuleCitation citation) {
      final String key = _citationKey(citation);
      final bool alreadyAdded = step.inspectedSources.any(
        (RuleCitation existing) => _citationKey(existing) == key,
      );
      if (!alreadyAdded) step.inspectedSources.add(citation);
    }

    void updateConnection(AiRunEvent event, _ActivityStepStatus status) {
      _ActivityStep? activeStage = active;
      if (activeStage == null) {
        for (final _ActivityStep candidate in ordered.reversed) {
          if (candidate.status == _ActivityStepStatus.running) {
            activeStage = candidate;
            break;
          }
        }
      }
      activeStage ??= ordered.isEmpty ? null : ordered.last;
      final bool mergedIntoStage = activeStage != null;
      final _ActivityStep step = activeStage ?? ensureConnectionStep();
      if (!mergedIntoStage) {
        step.status = status;
      }
      step.connectionActivity = true;
      step.connectionStatus = status;
      final String detail = _readableConnectionDetail(
        event.detail?.trim() ?? event.errorMessage?.trim() ?? '',
      );
      if (event.attempt != null) {
        final int? maxAttempts = event.maxAttempts;
        final String attempt = maxAttempts == null
            ? _text('第 ${event.attempt} 次尝试', 'Attempt ${event.attempt}')
            : _text(
                '第 ${event.attempt} 次尝试（共 $maxAttempts 次）',
                'Attempt ${event.attempt} of $maxAttempts',
              );
        if (!connectionDetails.contains(attempt)) {
          connectionDetails.add(attempt);
        }
      }
      if (detail.isNotEmpty && !connectionDetails.contains(detail)) {
        connectionDetails.add(detail);
      }
      if (connectionDetails.isNotEmpty) {
        step.expandedDetail = connectionDetails.join('\n');
        final String connectionLabel = switch (status) {
          _ActivityStepStatus.failed => _text(
            '无法恢复连接',
            'Unable to restore connection',
          ),
          _ActivityStepStatus.completed => _text(
            '连接已恢复',
            'Connection restored',
          ),
          _ => _text('正在重连', 'Reconnecting'),
        };
        step.detail =
            status == _ActivityStepStatus.running &&
                event.status == 'reconnecting' &&
                event.attempt != null &&
                event.maxAttempts != null
            ? '$connectionLabel ${event.attempt}/${event.maxAttempts}'
            : connectionLabel;
      }
    }

    void startStageNow(String id, {String? detail}) {
      final _StageMeta? meta = _stageMetaOrNull(id);
      if (meta == null) return;
      final String key = 'stage:$id';
      final _ActivityStep step = stageFor(id)!;
      step.status = _ActivityStepStatus.running;
      step.detail = detail ?? meta.runningDetail;
      active = step;
      lastStageKey = key;
      if (id == 'answering') hasTextStageOrBody = true;
    }

    void startStage(String id, {String? detail}) {
      final _StageMeta? meta = _stageMetaOrNull(id);
      if (meta == null) return;
      final String key = 'stage:$id';
      if (active != null &&
          active!.status == _ActivityStepStatus.running &&
          active!.key != key) {
        if (!pendingStageIds.contains(id)) pendingStageIds.add(id);
        return;
      }
      startStageNow(id, detail: detail);
    }

    void updateActive(String? detail) {
      final String value = detail?.trim() ?? '';
      if (active != null && value.isNotEmpty) active!.detail = value;
    }

    void completeStage(String id, AiStageResult? result) {
      final _ActivityStep? step =
          byKey['stage:$id'] ?? (id.trim().isEmpty ? null : stageFor(id));
      if (step == null) return;
      final AiStageStatus? status = result?.status;
      final _StageMeta meta = _stageMeta(id);
      step.stageResult = result;
      if (result != null) {
        for (final RuleCitation citation in result.inspectedSources) {
          addInspectedSource(step, citation);
        }
        for (final RuleCitation citation in result.citations) {
          addCitation(step, citation);
        }
      }
      step.status = switch (status) {
        AiStageStatus.failed ||
        AiStageStatus.incomplete => _ActivityStepStatus.failed,
        AiStageStatus.insufficient ||
        AiStageStatus.unavailable ||
        AiStageStatus.skipped => _ActivityStepStatus.warning,
        _ => _ActivityStepStatus.completed,
      };
      step.detail = _stageSummary(id, status, step, meta);
      step.detailLines = _stageDetailLines(id, status, step, result);
      lastStageKey = step.key;
      if (active?.key == step.key) {
        active = null;
        if (pendingStageIds.isNotEmpty) {
          final String nextStageId = pendingStageIds.removeAt(0);
          startStageNow(nextStageId);
        }
      }
    }

    void startTool(String tool, String? callId) {
      if (_stageMetaOrNull(tool) == null) return;
      isResumingTool = false;
      final String? normalizedCallId = callId?.trim().isNotEmpty == true
          ? callId!.trim()
          : null;
      if (normalizedCallId != null) {
        final _ActivityStep? existing = byToolCallId[normalizedCallId];
        if (existing != null) {
          // Out-of-order late TOOL_CALL_START for an already-completed callId
          // must not revert its terminal result back to running.
          return;
        }
        final _ActivityStep step = createStage(
          tool,
          customKey: 'tool:$tool:$normalizedCallId',
        );
        step.status = _ActivityStepStatus.running;
        byToolCallId[normalizedCallId] = step;
        active = step;
        lastStageKey = step.key;
        return;
      }
      final String uniqueKey = 'tool:$tool#${++toolOccurrenceCounter}';
      final _ActivityStep step = createStage(tool, customKey: uniqueKey);
      step.status = _ActivityStepStatus.running;
      openToolsByName.putIfAbsent(tool, () => <_ActivityStep>[]).add(step);
      active = step;
      lastStageKey = step.key;
    }

    void completeTool(AiRunEvent event) {
      final String tool = event.toolName?.trim() ?? '';
      if (_stageMetaOrNull(tool) == null) return;
      isResumingTool = false;
      final String? normalizedCallId =
          event.toolCallId?.trim().isNotEmpty == true
          ? event.toolCallId!.trim()
          : null;
      _ActivityStep? step;
      if (normalizedCallId != null) {
        final _ActivityStep? existing = byToolCallId[normalizedCallId];
        if (existing != null) {
          if (existing.status != _ActivityStepStatus.running) {
            // Duplicate completion for the same callId: keep original outcome.
            return;
          }
          step = existing;
        } else {
          step = createStage(tool, customKey: 'tool:$tool:$normalizedCallId');
          byToolCallId[normalizedCallId] = step;
        }
      } else {
        final List<_ActivityStep>? queue = openToolsByName[tool];
        if (queue != null && queue.isNotEmpty) {
          step = queue.removeAt(0);
        } else {
          step = createStage(
            tool,
            customKey: 'tool:$tool#${++toolOccurrenceCounter}',
          );
        }
      }

      final String rawStatus = event.status?.trim() ?? '';
      step.status = switch (rawStatus) {
        'succeeded' => _ActivityStepStatus.completed,
        'empty' => _ActivityStepStatus.empty,
        'unavailable' ||
        'insufficient' ||
        'clarify' ||
        'conflict' => _ActivityStepStatus.warning,
        'cancelled' => _ActivityStepStatus.cancelled,
        'failed' => _ActivityStepStatus.failed,
        _ => _ActivityStepStatus.unknown,
      };
      step.isUnavailableOutcome = rawStatus == 'unavailable';
      final String safeDetail = _sanitizeStepDetail(event.detail, step.title);
      step.detail = safeDetail;
      step.detailLines = const <String>[];
      lastStageKey = step.key;
      if (active?.key == step.key) {
        active = null;
        for (final _ActivityStep candidate in ordered.reversed) {
          if (candidate.status == _ActivityStepStatus.running) {
            active = candidate;
            break;
          }
        }
      }
    }

    final String? currentRunId = events.isEmpty ? null : events.first.runId;
    final List<AiRunEvent> orderedEvents =
        events
            .where(
              (AiRunEvent event) =>
                  currentRunId == null || event.runId == currentRunId,
            )
            .toList(growable: false)
          ..sort((AiRunEvent a, AiRunEvent b) {
            final int sequence = a.sequence.compareTo(b.sequence);
            return sequence != 0
                ? sequence
                : a.timestamp.compareTo(b.timestamp);
          });

    final bool hasCompletedEvent = orderedEvents.any(
      (AiRunEvent event) => event.type == AiRunEventType.completed,
    );
    AiRunStatus? terminalStatus;
    if (hasCompletedEvent) {
      terminalStatus = AiRunStatus.completed;
    }

    for (final AiRunEvent event in orderedEvents) {
      final String stageId = event.stageId?.trim() ?? '';
      switch (event.type) {
        case AiRunEventType.stageStarted:
          isResumingTool = false;
          startStage(stageId);
          break;
        case AiRunEventType.stageCompleted:
          completeStage(stageId, event.stageResult);
          break;
        case AiRunEventType.status:
          final String status = event.status?.trim() ?? '';
          if (status == 'resuming_tool') {
            isResumingTool = true;
          } else if (status == 'routing') {
            if (active == null || active!.key == 'stage:routing') {
              startStage(
                'routing',
                detail: _text(
                  '确定是否需要查阅桌游资料',
                  'Deciding whether game sources are needed',
                ),
              );
            }
          } else if (status == 'searching_rules') {
            if (active?.key == 'stage:routing') completeStage('routing', null);
            final String title = event.detail?.trim() ?? '';
            startStage(
              'official',
              detail: title.isEmpty
                  ? _text('正在检索规则资料…', 'Searching the rules…')
                  : _text(
                      '正在检索《$title》规则资料…',
                      'Searching the rules for $title…',
                    ),
            );
          } else if (status == 'evidence_found') {
            if (active?.key == 'stage:official') {
              completeStage('official', null);
            }
            final int? count = int.tryParse(event.detail ?? '');
            startStage(
              'answering',
              detail: count == null
                  ? _text(
                      '已找到规则依据，正在整理回答…',
                      'Found rule evidence. Preparing the answer…',
                    )
                  : _text(
                      '已定位 $count 处规则依据，正在整理回答…',
                      'Found $count rule excerpts. Preparing the answer…',
                    ),
            );
          } else if (status == 'answering') {
            if (active == null || active!.key == 'stage:answering') {
              startStage(
                'answering',
                detail: _text('整合已确认的信息', 'Combining confirmed information'),
              );
            }
          } else if (status == 'web_search') {
            if (active == null || active!.key == 'stage:web') {
              startStage(
                'web',
                detail: _text('正在搜索相关资料', 'Searching relevant sources'),
              );
            }
          } else if (status == 'web_search_completed') {
            if (active?.key == 'stage:web') {
              updateActive(_citationSummary(active!.citationCount, 'web'));
            }
          } else if (status == 'reconnecting') {
            isReconnecting = true;
            updateActive(
              _text('连接暂时中断，正在重试', 'The connection paused; retrying'),
            );
          }
          break;
        case AiRunEventType.toolStarted:
          final String tool = event.toolName?.trim() ?? '';
          if (_stageMetaOrNull(tool) != null) {
            startTool(tool, event.toolCallId);
          }
          if (tool == 'web_search') {
            if (active == null || active!.key == 'stage:web') {
              startStage(
                'web',
                detail: _text('正在搜索相关资料', 'Searching relevant sources'),
              );
            }
          }
          break;
        case AiRunEventType.toolCompleted:
          final String tool = event.toolName?.trim() ?? '';
          if (_stageMetaOrNull(tool) != null) {
            completeTool(event);
          }
          if (tool == 'web_search' && active?.key == 'stage:web') {
            updateActive(_citationSummary(active!.citationCount, 'web'));
          }
          break;
        case AiRunEventType.citationAdded:
          final _ActivityStep? step = stageId.isNotEmpty
              ? byKey['stage:$stageId']
              : active ?? (lastStageKey == null ? null : byKey[lastStageKey]);
          if (step != null) {
            final RuleCitation? citation = event.citation;
            if (citation != null) addCitation(step, citation);
            step.citationCount = step.citations.length;
            step.detail = _citationSummary(step.citations.length, stageId);
          }
          break;
        case AiRunEventType.retry:
          isReconnecting = true;
          updateConnection(event, _ActivityStepStatus.running);
          break;
        case AiRunEventType.responseStreamStarted:
          break;
        case AiRunEventType.responseStreamFailed:
          isReconnecting = true;
          updateConnection(event, _ActivityStepStatus.running);
          break;
        case AiRunEventType.resumeStarted:
          isReconnecting = true;
          updateConnection(event, _ActivityStepStatus.running);
          break;
        case AiRunEventType.resumeCompleted:
          isReconnecting = false;
          updateConnection(event, _ActivityStepStatus.completed);
          break;
        case AiRunEventType.failed:
        case AiRunEventType.incomplete:
        case AiRunEventType.cancelled:
          if (hasCompletedEvent) break;
          isReconnecting = false;
          isResumingTool = false;
          terminalStatus = switch (event.type) {
            AiRunEventType.cancelled => AiRunStatus.cancelled,
            AiRunEventType.incomplete => AiRunStatus.incomplete,
            _ => AiRunStatus.failed,
          };
          final String normalizedErr =
              '${event.errorCode ?? ''} ${event.errorMessage ?? ''}'
                  .toLowerCase();
          if (normalizedErr.contains('timeout') ||
              normalizedErr.contains('timed out')) {
            isTimeoutFailure = true;
          }
          if (active != null) {
            active!.status = event.type == AiRunEventType.cancelled
                ? _ActivityStepStatus.cancelled
                : _ActivityStepStatus.failed;
            final String detail = _readableError(
              event.errorCode,
              event.errorMessage,
            );
            if (detail.isNotEmpty) active!.detail = detail;
            if (detail.isNotEmpty) {
              active!.detailLines = <String>[
                _text('原因：$detail', 'Reason: $detail'),
              ];
            }
            active = null;
            pendingStageIds.clear();
          } else {
            if (connectionStep != null &&
                connectionStep!.status == _ActivityStepStatus.running) {
              updateConnection(
                event,
                event.type == AiRunEventType.cancelled
                    ? _ActivityStepStatus.cancelled
                    : _ActivityStepStatus.failed,
              );
              break;
            }
            final _ActivityStep? lastStep = lastStageKey == null
                ? null
                : byKey[lastStageKey];
            if (lastStep != null && !lastStep.key.startsWith('tool:')) {
              if (lastStep.status != _ActivityStepStatus.warning) {
                lastStep.status = event.type == AiRunEventType.cancelled
                    ? _ActivityStepStatus.cancelled
                    : _ActivityStepStatus.failed;
              }
              final String detail = _readableError(
                event.errorCode,
                event.errorMessage,
              );
              if (detail.isNotEmpty) lastStep.detail = detail;
              if (detail.isNotEmpty) {
                lastStep.detailLines = <String>[
                  _text('原因：$detail', 'Reason: $detail'),
                ];
              }
              break;
            }
            if (connectionStep != null) {
              connectionStep!.status = event.type == AiRunEventType.cancelled
                  ? _ActivityStepStatus.cancelled
                  : _ActivityStepStatus.failed;
              final String detail = _readableError(
                event.errorCode,
                event.errorMessage,
              );
              if (detail.isNotEmpty) connectionStep!.detail = detail;
              break;
            }
            if (lastStep == null) {
              final _ActivityStep step = byKey.putIfAbsent('terminal', () {
                final _ActivityStep value = _ActivityStep(
                  key: 'terminal',
                  stageId: 'terminal',
                  runningTitle: _text('回答未完成', 'Answer incomplete'),
                  completedTitle: _text('回答未完成', 'Answer incomplete'),
                  failedTitle: _text('回答未完成', 'Answer incomplete'),
                  detail: '',
                  icon: Icons.error_outline_rounded,
                );
                ordered.add(value);
                return value;
              });
              step.status = event.type == AiRunEventType.cancelled
                  ? _ActivityStepStatus.cancelled
                  : _ActivityStepStatus.failed;
              step.detail = _readableError(event.errorCode, event.errorMessage);
              if (step.detail.isNotEmpty) {
                step.detailLines = <String>[
                  _text('原因：${step.detail}', 'Reason: ${step.detail}'),
                ];
              }
            }
          }
          break;
        case AiRunEventType.runStarted:
        case AiRunEventType.textDelta:
        case AiRunEventType.outputItem:
        case AiRunEventType.completed:
          break;
      }
    }

    for (final _ActivityStep step in ordered) {
      final AiStageResult? result = step.stageResult;
      if (result == null) continue;
      step.citationCount = step.citations.length;
      step.detail = _stageSummary(
        result.stageId,
        result.status,
        step,
        _stageMeta(result.stageId),
      );
      step.detailLines = _stageDetailLines(
        result.stageId,
        result.status,
        step,
        result,
      );
    }

    if (connectionStep != null) {
      final _ActivityStep pendingConnection = connectionStep!;
      _ActivityStep? connectionStage;
      for (final _ActivityStep step in ordered.reversed) {
        if (step.key != pendingConnection.key &&
            step.status == _ActivityStepStatus.running) {
          connectionStage = step;
          break;
        }
      }
      if (connectionStage == null) {
        for (final _ActivityStep step in ordered.reversed) {
          if (step.key != pendingConnection.key) {
            connectionStage = step;
            break;
          }
        }
      }
      if (connectionStage != null) {
        final String connectionDetail =
            pendingConnection.expandedDetail?.trim() ?? '';
        if (connectionDetail.isNotEmpty) {
          final List<String> mergedLines = <String>[
            if (connectionStage.expandedDetail?.trim().isNotEmpty ?? false)
              ...connectionStage.expandedDetail!.split('\n'),
            ...connectionDetail.split('\n'),
          ];
          connectionStage.expandedDetail = mergedLines.toSet().join('\n');
        }
        if (pendingConnection.status == _ActivityStepStatus.failed) {
          connectionStage.status = _ActivityStepStatus.failed;
          connectionStage.detail = _text(
            '无法恢复连接',
            'Unable to restore connection',
          );
        } else if (pendingConnection.connectionStatus ==
            _ActivityStepStatus.completed) {
          connectionStage.detail = _text('连接已恢复', 'Connection restored');
        }
        ordered.remove(pendingConnection);
      }
    }

    return _ProjectedRunActivity(
      steps: ordered,
      activeStep: active,
      terminalStatus: terminalStatus,
      firstTimestamp: orderedEvents.isEmpty
          ? null
          : orderedEvents.first.timestamp,
      isReconnecting: isReconnecting,
      isResumingTool: isResumingTool,
      isTimeoutFailure: isTimeoutFailure,
      hasTextStageOrBody: hasTextStageOrBody,
    );
  }

  String _sanitizeStepDetail(String? raw, String title) {
    final String value = raw?.trim() ?? '';
    if (value.isEmpty || value == title.trim()) return '';
    // Never surface raw JSON objects/arrays or exception class names in step UI.
    if (value.startsWith('{') ||
        value.startsWith('[') ||
        value.contains('Exception:') ||
        value.contains('Error:')) {
      return '';
    }
    return value;
  }

  _StageMeta? _stageMetaOrNull(String id) {
    if (id.trim().isEmpty) return null;
    return switch (id) {
      'routing' => _StageMeta(
        runningTitle: _text('正在判断问题范围', 'Classifying the request'),
        completedTitle: _text('已判断问题范围', 'Request classified'),
        failedTitle: _text('问题范围判断未完成', 'Request classification incomplete'),
        runningDetail: _text(
          '确定是否需要查阅桌游资料',
          'Deciding whether game sources are needed',
        ),
        icon: Icons.tune_rounded,
      ),
      'official' => _StageMeta(
        runningTitle: _text('正在查阅官方规则', 'Checking official rules'),
        completedTitle: _text('已查阅官方规则', 'Official rules checked'),
        failedTitle: _text('官方规则查阅未完成', 'Official rules lookup incomplete'),
        runningDetail: _text(
          '从当前桌游资料中查找依据',
          'Looking for evidence in the game sources',
        ),
        icon: Icons.menu_book_rounded,
      ),
      'community' => _StageMeta(
        runningTitle: _text('正在查阅社区资料', 'Checking community sources'),
        completedTitle: _text('已查阅社区资料', 'Community sources checked'),
        failedTitle: _text('社区资料查阅未完成', 'Community lookup incomplete'),
        runningDetail: _text(
          '查找补充说明和实际案例',
          'Looking for clarifications and examples',
        ),
        icon: Icons.forum_outlined,
      ),
      'web' => _StageMeta(
        runningTitle: _text('正在搜索相关资料', 'Searching relevant sources'),
        completedTitle: _text('已完成资料搜索', 'Source search completed'),
        failedTitle: _text('资料搜索未完成', 'Source search incomplete'),
        runningDetail: _text(
          '仅在本地资料不足时联网查找',
          'Searching online only when local sources are insufficient',
        ),
        icon: Icons.public_rounded,
      ),
      'answering' || 'general' || 'fallback' => _StageMeta(
        runningTitle: _text('正在生成回答', 'Generating the answer'),
        completedTitle: _text('回答已生成', 'Answer generated'),
        failedTitle: _text('回答未完成', 'Answer incomplete'),
        runningDetail: _text('整合已确认的信息', 'Combining confirmed information'),
        icon: Icons.edit_note_rounded,
      ),
      // Dedicated rule RAG tools (Bug 05/06/07 Section 3 table).
      'get_rule_toc' => _StageMeta(
        runningTitle: _text('正在查看规则目录', 'Checking rulebook contents'),
        completedTitle: _text('已查看规则目录', 'Checked rulebook contents'),
        emptyTitle: _text('未找到规则目录', 'No rulebook contents found'),
        unavailableTitle: _text('规则目录暂不可用', 'Rulebook contents unavailable'),
        failedTitle: _text('未能查看规则目录', 'Could not check rulebook contents'),
        unknownTitle: _text('规则目录状态未知', 'Rulebook contents status unknown'),
        cancelledTitle: _text(
          '已停止查看规则目录',
          'Stopped checking rulebook contents',
        ),
        runningDetail: '',
        icon: Icons.toc_rounded,
      ),
      'search_game_rules' => _StageMeta(
        runningTitle: _text('正在检索规则库', 'Searching rule library'),
        completedTitle: _text('已找到相关规则', 'Found relevant rules'),
        emptyTitle: _text('未找到适用规则', 'No applicable rules found'),
        unavailableTitle: _text('规则库暂不可用', 'Rule library unavailable'),
        failedTitle: _text('未能检索规则库', 'Rule library search failed'),
        unknownTitle: _text('规则检索状态未知', 'Rule search status unknown'),
        cancelledTitle: _text('已停止检索规则库', 'Stopped rule library search'),
        runningDetail: '',
        icon: Icons.menu_book_rounded,
      ),
      'read_rule_sections' => _StageMeta(
        runningTitle: _text('正在精读章节', 'Reading rule sections'),
        completedTitle: _text('已阅读相关章节', 'Read relevant sections'),
        emptyTitle: _text('未找到对应章节', 'No matching sections found'),
        unavailableTitle: _text('规则章节暂不可用', 'Rule sections unavailable'),
        failedTitle: _text('未能读取规则章节', 'Could not read rule sections'),
        unknownTitle: _text('章节读取状态未知', 'Section read status unknown'),
        cancelledTitle: _text('已停止读取章节', 'Stopped reading rule sections'),
        runningDetail: '',
        icon: Icons.article_outlined,
      ),
      'general_web_search' => _StageMeta(
        runningTitle: _text('正在联网搜索', 'Searching the web'),
        completedTitle: _text('已找到网页来源', 'Found web sources'),
        emptyTitle: _text('未找到网页来源', 'No web sources found'),
        unavailableTitle: _text('联网搜索不可用', 'Web search unavailable'),
        failedTitle: _text('联网搜索失败', 'Web search failed'),
        unknownTitle: _text('联网搜索状态未知', 'Web search status unknown'),
        cancelledTitle: _text('已停止联网搜索', 'Web search stopped'),
        runningDetail: '',
        icon: Icons.public_rounded,
      ),
      'web_search_rules' => _StageMeta(
        runningTitle: _text('正在联网核实', 'Verifying online'),
        completedTitle: _text('已核实外部资料', 'Verified external sources'),
        emptyTitle: _text('未能核实外部资料', 'Could not verify external sources'),
        unavailableTitle: _text(
          '未能核实外部资料',
          'Could not verify external sources',
        ),
        failedTitle: _text('未能核实外部资料', 'Could not verify external sources'),
        unknownTitle: _text('外部核实状态未知', 'Online verification status unknown'),
        cancelledTitle: _text('已停止联网核实', 'Stopped online verification'),
        runningDetail: '',
        icon: Icons.public_rounded,
      ),
      'finalize_rule_evidence' => _StageMeta(
        runningTitle: _text('正在核对引用依据', 'Verifying citations'),
        completedTitle: _text('已核对引用依据', 'Citations verified'),
        emptyTitle: _text('未确认引用依据', 'No citations confirmed'),
        unavailableTitle: _text('引用核对暂不可用', 'Citation check unavailable'),
        failedTitle: _text('引用校验失败', 'Citation verification failed'),
        unknownTitle: _text('引用核对状态未知', 'Citation verification status unknown'),
        cancelledTitle: _text('已停止核对引用依据', 'Stopped verifying citations'),
        runningDetail: '',
        icon: Icons.fact_check_outlined,
      ),
      'navigate_to_page' => _StageMeta(
        runningTitle: _text('正在打开页面', 'Opening page'),
        completedTitle: _text('已切换页面', 'Page changed'),
        unavailableTitle: _text('未能切换页面', 'Could not switch page'),
        failedTitle: _text('页面切换未完成', 'Page change incomplete'),
        runningDetail: '',
        icon: Icons.open_in_new_rounded,
      ),
      'list_favorites' ||
      'search_games' ||
      'get_game_details' ||
      'get_current_page' ||
      'get_recent_games' ||
      'get_conversation_history' ||
      'get_comments' ||
      'get_vote_results' => _StageMeta(
        runningTitle: _text('正在查询应用资料', 'Looking up app data'),
        completedTitle: _text('已查询应用资料', 'App data checked'),
        unavailableTitle: _text('应用资料暂不可用', 'App data unavailable'),
        failedTitle: _text('未能查询应用资料', 'App data lookup incomplete'),
        unknownTitle: _text('应用资料查询状态未知', 'App data lookup status unknown'),
        runningDetail: '',
        icon: Icons.search_rounded,
      ),
      'add_favorite' ||
      'remove_favorite' ||
      'cast_game_vote' ||
      'withdraw_game_vote' ||
      'post_game_comment' ||
      'delete_game_comment' ||
      'set_game_expansions' => _StageMeta(
        runningTitle: _text('正在处理应用操作', 'Processing app action'),
        completedTitle: _text('操作已处理', 'Action processed'),
        unavailableTitle: _text('操作暂不可用', 'Action unavailable'),
        failedTitle: _text('操作未完成', 'Action incomplete'),
        cancelledTitle: _text('操作已取消', 'Action cancelled'),
        runningDetail: '',
        icon: Icons.edit_note_rounded,
      ),
      'open_rankings' => _StageMeta(
        runningTitle: _text('正在打开排行榜', 'Opening rankings'),
        completedTitle: _text('已打开排行榜', 'Rankings opened'),
        unavailableTitle: _text('未能打开排行榜', 'Could not open rankings'),
        failedTitle: _text('未能打开排行榜', 'Could not open rankings'),
        runningDetail: '',
        icon: Icons.leaderboard_outlined,
      ),
      'get_favorite_rankings' || 'get_filtered_rankings' => _StageMeta(
        runningTitle: _text('正在查询收藏排行榜', 'Looking up favorite rankings'),
        completedTitle: _text('已查询收藏排行榜', 'Favorite rankings checked'),
        unavailableTitle: _text('排行榜暂不可用', 'Rankings unavailable'),
        failedTitle: _text('排行榜查询未完成', 'Rankings lookup incomplete'),
        runningDetail: '',
        icon: Icons.leaderboard_outlined,
      ),
      _ => null,
    };
  }

  _StageMeta _stageMeta(String id) =>
      _stageMetaOrNull(id) ??
      _StageMeta(
        runningTitle: _text('正在处理', 'Working'),
        completedTitle: _text('已处理', 'Processed'),
        failedTitle: _text('处理未完成', 'Processing incomplete'),
        runningDetail: _text('正在处理当前请求', 'Processing the request'),
        icon: Icons.auto_awesome_rounded,
      );

  String _stageSummary(
    String id,
    AiStageStatus? status,
    _ActivityStep step,
    _StageMeta meta,
  ) {
    return switch (status) {
      AiStageStatus.insufficient =>
        step.inspectedSources.isEmpty
            ? id == 'community'
                  ? _text('未找到有效补充', 'No useful community supplement found')
                  : _text('未找到可直接引用的内容', 'No directly citable content found')
            : id == 'community'
            ? _text(
                '已检查 ${step.inspectedSources.length} 份资料，未找到有效补充',
                'Checked ${step.inspectedSources.length} sources; no useful supplement found',
              )
            : _text(
                '已检查 ${step.inspectedSources.length} 份资料，未找到可直接引用的内容',
                'Checked ${step.inspectedSources.length} sources; no directly citable content found',
              ),
      AiStageStatus.unavailable ||
      AiStageStatus.skipped => _text('当前范围未启用', 'Not enabled for this scope'),
      AiStageStatus.failed ||
      AiStageStatus.incomplete => _text('这一阶段未完成', 'This stage did not finish'),
      AiStageStatus.answered when step.citations.isNotEmpty => _citationSummary(
        step.citations.length,
        id,
      ),
      AiStageStatus.answered when step.inspectedSources.isNotEmpty => _text(
        '已检查 ${step.inspectedSources.length} 份资料',
        'Checked ${step.inspectedSources.length} sources',
      ),
      AiStageStatus.answered when id == 'general' || id == 'fallback' => _text(
        '普通回答已生成',
        'General answer generated',
      ),
      // Never repeat meta.completedTitle as the subtitle.
      _ => '',
    };
  }

  List<String> _stageDetailLines(
    String id,
    AiStageStatus? status,
    _ActivityStep step,
    AiStageResult? result,
  ) {
    final List<String> lines = <String>[];
    final Set<String> confirmedLabels = <String>{
      for (final RuleCitation citation in step.citations)
        ?_citationLabel(citation),
    };
    if (step.inspectedSources.isNotEmpty) {
      lines.add(
        _text(
          '已检查资料：${step.inspectedSources.length} 份',
          'Inspected sources: ${step.inspectedSources.length}',
        ),
      );
      final Set<String> seenInspected = <String>{};
      for (final RuleCitation citation in step.inspectedSources) {
        final String? label = _citationLabel(citation);
        if (label != null &&
            !confirmedLabels.contains(label) &&
            seenInspected.add(label)) {
          lines.add(_text('资料：$label', 'Source: $label'));
        }
      }
    }
    final List<String> citationLines = <String>[];
    final Set<String> seenCitations = <String>{};
    for (final RuleCitation citation in step.citations) {
      final String key =
          '${_citationKey(citation)}|${citation.quote?.trim() ?? ''}';
      if (!seenCitations.add(key)) continue;
      citationLines.addAll(_citationLines(citation));
    }
    if (citationLines.isNotEmpty) {
      lines.add(_text('已确认引用', 'Confirmed citations'));
      lines.addAll(citationLines);
    }
    final String error = _readableError(
      result?.errorCode,
      result?.errorMessage,
    );
    if (error.isNotEmpty &&
        (status == AiStageStatus.failed ||
            status == AiStageStatus.incomplete)) {
      final String errorLine = _text('原因：$error', 'Reason: $error');
      if (!lines.contains(errorLine)) lines.add(errorLine);
    }
    return lines;
  }

  String _citationSummary(int count, String stageId) {
    if (count <= 0) {
      return stageId == 'web'
          ? _text('搜索已完成，未发现可引用来源', 'Search complete; no citable sources found')
          : _text('尚未确认引用', 'No citation confirmed');
    }
    return stageId == 'web'
        ? _text('找到 $count 个可引用来源', '$count citable sources found')
        : _text('确认引用：$count 个来源', 'Confirmed citations: $count sources');
  }

  String _citationKey(RuleCitation citation) => <String>[
    citation.sourceId,
    citation.page?.toString() ?? '',
    citation.section?.trim() ?? '',
    citation.url?.trim() ?? '',
  ].join('|');

  String? _citationLabel(RuleCitation citation) {
    final String title = citation.title?.trim() ?? '';
    if (title.isNotEmpty) return title;
    final String path = citation.path?.trim() ?? '';
    if (path.isNotEmpty) {
      final int slash = path.lastIndexOf(RegExp(r'[\\/]'));
      return slash >= 0 && slash + 1 < path.length
          ? path.substring(slash + 1)
          : path;
    }
    final Uri? uri = Uri.tryParse(citation.url?.trim() ?? '');
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    return null;
  }

  List<String> _citationLines(RuleCitation citation) {
    final List<String> lines = <String>[];
    final String? label = _citationLabel(citation);
    if (label != null) lines.add(_text('资料：$label', 'Source: $label'));
    final String section = citation.section?.trim() ?? '';
    if (section.isNotEmpty) {
      lines.add(_text('章节：$section', 'Section: $section'));
    }
    if (citation.page != null) {
      lines.add(_text('页码：第 ${citation.page} 页', 'Page: ${citation.page}'));
    }
    final String quote = citation.quote?.trim() ?? '';
    if (quote.isNotEmpty) {
      final String shortened = quote.length <= 220
          ? quote
          : '${quote.substring(0, 217)}…';
      lines.add(_text('引用：$shortened', 'Quote: $shortened'));
    }
    final Uri? uri = Uri.tryParse(citation.url?.trim() ?? '');
    if (uri != null && uri.host.isNotEmpty && label != uri.host) {
      lines.add(_text('来源：${uri.host}', 'Domain: ${uri.host}'));
    }
    return lines;
  }

  String _readableConnectionDetail(String value) {
    if (value == 'response.completed 尚未到达' ||
        value.toLowerCase().contains('response.completed')) {
      return _text(
        '响应尚未完成，连接已中断',
        'The response was interrupted before completion',
      );
    }
    if (value == 'Responses stream ended before response.completed.') {
      return _text('响应流在完成前结束', 'The response stream ended before completion');
    }
    if (value.contains('重新建立事件流')) {
      return _text('已重新建立事件流', 'Event stream restored');
    }
    if (value.contains('sequence')) {
      return _text('已从中断位置继续监听', 'Listening again from the interruption point');
    }
    if (value.contains('AiClientException') ||
        value.contains('SocketException') ||
        value.contains('TimeoutException')) {
      return _readableError(null, value);
    }
    return value;
  }

  String _readableError(String? code, String? message) {
    final String normalized = '${code ?? ''} ${message ?? ''}'.toLowerCase();
    if (normalized.trim().isEmpty) return '';
    if (normalized.contains('insufficient_quota') ||
        normalized.contains('额度不足')) {
      return _text('模型服务额度不足', 'Provider quota exhausted');
    }
    final status = RegExp(
      r'\bhttp[ _]([45]\d\d)\b',
    ).firstMatch(normalized)?.group(1);
    if (status != null) {
      return _text('请求失败 (HTTP $status)', 'Request failed (HTTP $status)');
    }
    if (normalized.contains('401') ||
        normalized.contains('403') ||
        normalized.contains('unauthorized') ||
        normalized.contains('api key') ||
        normalized.contains('authentication')) {
      return _text('模型服务鉴权失败', 'Model service authentication failed');
    }
    if (normalized.contains('404') ||
        normalized.contains('model not found') ||
        normalized.contains('model_not_found') ||
        normalized.contains('no such model')) {
      return _text('模型不可用', 'Model unavailable');
    }
    if (normalized.contains('429') ||
        normalized.contains('rate limit') ||
        normalized.contains('too many requests')) {
      return _text('服务商暂时繁忙，请稍后重试', 'Provider is busy; try again later');
    }
    if (normalized.contains('timeout') || normalized.contains('timed out')) {
      return _text('网络请求超时', 'Network request timed out');
    }
    if (normalized.contains('socket') ||
        normalized.contains('network') ||
        normalized.contains('connection') ||
        normalized.contains('dns')) {
      return _text('网络连接失败', 'Network connection failed');
    }
    if (normalized.contains('500') ||
        normalized.contains('502') ||
        normalized.contains('503') ||
        normalized.contains('504') ||
        normalized.contains('server error')) {
      return _text('服务商暂时不可用', 'Provider temporarily unavailable');
    }
    if (normalized.contains('parse') ||
        normalized.contains('json') ||
        normalized.contains('protocol') ||
        normalized.contains('aiclientexception')) {
      return _text('服务商返回了无法识别的响应', 'Provider returned an unreadable response');
    }
    if (normalized.contains('stage stream ended') ||
        normalized.contains('response stream ended') ||
        normalized.contains('response was incomplete') ||
        normalized.contains('response failed') ||
        normalized.contains('without a validated answer')) {
      return _text('回答未完整生成', 'The answer was not fully generated');
    }
    final String readable = message?.trim() ?? '';
    return readable.length > 180 ? '${readable.substring(0, 177)}…' : readable;
  }

  String _text(String zh, String en) => copy.isChinese ? zh : en;
}

class _ProjectedRunActivity {
  const _ProjectedRunActivity({
    this.steps = const <_ActivityStep>[],
    this.activeStep,
    this.terminalStatus,
    this.firstTimestamp,
    this.isReconnecting = false,
    this.isResumingTool = false,
    this.isTimeoutFailure = false,
    this.hasTextStageOrBody = false,
  });

  final List<_ActivityStep> steps;
  final _ActivityStep? activeStep;
  final AiRunStatus? terminalStatus;
  final DateTime? firstTimestamp;
  final bool isReconnecting;
  final bool isResumingTool;
  final bool isTimeoutFailure;
  final bool hasTextStageOrBody;
}

enum _SummaryKind { active, completed, cancelled, incomplete, failed }

class _SummaryState {
  const _SummaryState({required this.kind, required this.label});

  final _SummaryKind kind;
  final String label;
}

class _AiRunActivityView extends StatefulWidget {
  const _AiRunActivityView({
    required this.turnIdentity,
    required this.isActive,
    required this.isHealthyCompleted,
    required this.summary,
    required this.clock,
    required this.startedAt,
    required this.startedMonotonic,
    required this.completedDuration,
    required this.fallbackActiveDuration,
    required this.hasExpandableContent,
    required this.onRetry,
    required this.palette,
    required this.copy,
    this.initialExpanded,
    this.onExpandedChanged,
    required this.timelineBuilder,
  });

  final String? turnIdentity;
  final bool isActive;
  final bool isHealthyCompleted;
  final _SummaryState summary;
  final AssistantClock clock;
  final DateTime? startedAt;
  final Duration? startedMonotonic;
  final Duration? completedDuration;
  final Duration? fallbackActiveDuration;
  final bool hasExpandableContent;
  final VoidCallback? onRetry;
  final AppPalette palette;
  final AppCopy copy;
  final bool? initialExpanded;
  final ValueChanged<bool>? onExpandedChanged;
  final Widget Function(bool expandDetails) timelineBuilder;

  @override
  State<_AiRunActivityView> createState() => _AiRunActivityViewState();
}

class _AiRunActivityViewState extends State<_AiRunActivityView> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initialExpanded ?? !widget.isHealthyCompleted;
  }

  @override
  void didUpdateWidget(covariant _AiRunActivityView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool turnChanged =
        widget.turnIdentity != null &&
        oldWidget.turnIdentity != null &&
        widget.turnIdentity != oldWidget.turnIdentity;
    final bool completedNow =
        !oldWidget.isHealthyCompleted && widget.isHealthyCompleted;
    if (completedNow) {
      _expanded = false;
      final String? completedTurnId = widget.turnIdentity;
      final ValueChanged<bool>? callback = widget.onExpandedChanged;
      if (callback != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_expanded && widget.turnIdentity == completedTurnId) {
            callback(false);
          }
        });
      }
    } else if (turnChanged) {
      _expanded = widget.initialExpanded ?? !widget.isHealthyCompleted;
    } else if (widget.initialExpanded != null &&
        widget.initialExpanded != oldWidget.initialExpanded) {
      _expanded = widget.initialExpanded!;
    }
  }

  void _toggleExpanded() {
    if (!widget.hasExpandableContent) return;
    final bool next = !_expanded;
    setState(() => _expanded = next);
    widget.onExpandedChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _RunSummaryHeader(
          summary: widget.summary,
          isActive: widget.isActive,
          isHealthyCompleted: widget.isHealthyCompleted,
          clock: widget.clock,
          startedAt: widget.startedAt,
          startedMonotonic: widget.startedMonotonic,
          completedDuration: widget.completedDuration,
          fallbackActiveDuration: widget.fallbackActiveDuration,
          expanded: _expanded,
          canToggle: widget.hasExpandableContent,
          onToggle: _toggleExpanded,
          onRetry: widget.onRetry,
          palette: widget.palette,
          copy: widget.copy,
        ),
        if (_expanded && widget.hasExpandableContent)
          widget.timelineBuilder(widget.isHealthyCompleted),
      ],
    );
    if (AppMotion.reduced(context)) return content;
    return AnimatedSize(
      duration: AppMotion.duration(context, AppMotion.content),
      curve: AppMotion.curve,
      alignment: Alignment.topCenter,
      child: content,
    );
  }
}

class _RunSummaryHeader extends StatelessWidget {
  const _RunSummaryHeader({
    required this.summary,
    required this.isActive,
    required this.isHealthyCompleted,
    required this.clock,
    required this.startedAt,
    required this.startedMonotonic,
    required this.completedDuration,
    required this.fallbackActiveDuration,
    required this.expanded,
    required this.canToggle,
    required this.onToggle,
    required this.onRetry,
    required this.palette,
    required this.copy,
  });

  final _SummaryState summary;
  final bool isActive;
  final bool isHealthyCompleted;
  final AssistantClock clock;
  final DateTime? startedAt;
  final Duration? startedMonotonic;
  final Duration? completedDuration;
  final Duration? fallbackActiveDuration;
  final bool expanded;
  final bool canToggle;
  final VoidCallback onToggle;
  final VoidCallback? onRetry;
  final AppPalette palette;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool reducedMotion = AppMotion.reduced(context);
    final TextStyle labelStyle =
        (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: switch (summary.kind) {
            _SummaryKind.failed || _SummaryKind.incomplete => palette.error,
            _SummaryKind.cancelled => palette.warning,
            _SummaryKind.active => palette.textPrimary,
            _SummaryKind.completed => palette.textSecondary,
          },
        );
    final TextStyle timerStyle =
        (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: palette.textSecondary,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        );

    final Widget? leadingIcon = switch (summary.kind) {
      _SummaryKind.active =>
        reducedMotion
            ? Icon(Icons.timelapse_rounded, size: 15, color: palette.primary)
            : SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: palette.primary,
                ),
              ),
      _SummaryKind.failed || _SummaryKind.incomplete => Icon(
        Icons.error_outline_rounded,
        size: 16,
        color: palette.error,
      ),
      _SummaryKind.cancelled => Icon(
        Icons.info_outline_rounded,
        size: 16,
        color: palette.warning,
      ),
      _SummaryKind.completed => null,
    };

    final bool showCompletedDurationOnly =
        isHealthyCompleted && completedDuration != null;

    final Widget rowContent = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        if (leadingIcon != null) ...<Widget>[
          leadingIcon,
          const SizedBox(width: 7),
        ],
        if (!showCompletedDurationOnly)
          Semantics(
            liveRegion: isActive,
            child: Text(summary.label, style: labelStyle),
          ),
        if (isActive || completedDuration != null)
          _LiveElapsedText(
            key: const ValueKey<String>('assistant-run-elapsed'),
            isActive: isActive,
            isChinese: copy.isChinese,
            clock: clock,
            startedAt: startedAt,
            startedMonotonic: startedMonotonic,
            completedDuration: completedDuration,
            fallbackActiveDuration: fallbackActiveDuration,
            prefix: showCompletedDurationOnly ? '' : ' · ',
            style: timerStyle,
          ),
        if (canToggle) ...<Widget>[
          const SizedBox(width: 2),
          Icon(
            expanded
                ? Icons.keyboard_arrow_down_rounded
                : Icons.chevron_right_rounded,
            size: 17,
            color: palette.textSecondary,
          ),
        ],
      ],
    );

    final Widget headerButton = Semantics(
      button: canToggle,
      expanded: canToggle ? expanded : null,
      child: InkWell(
        key: const ValueKey<String>('assistant-run-summary-toggle'),
        onTap: canToggle ? onToggle : null,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          padding: const EdgeInsets.fromLTRB(0, 6, 8, 4),
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth),
                  child: rowContent,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Divider(
                      key: const ValueKey('assistant-run-summary-divider'),
                      color: palette.outline.withValues(alpha: 0.35),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (onRetry == null) {
      return headerButton;
    }

    final bool touch =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return Row(
      children: <Widget>[
        Expanded(child: headerButton),
        const SizedBox(width: 6),
        TextButton(
          key: const ValueKey<String>('assistant-run-summary-retry'),
          onPressed: onRetry,
          style: TextButton.styleFrom(
            minimumSize: Size(touch ? 48 : 0, touch ? 48 : 36),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            tapTargetSize: touch
                ? MaterialTapTargetSize.padded
                : MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(copy.retry),
        ),
      ],
    );
  }
}

/// Isolated 1Hz elapsed ticker widget. Only ticks while active, visible via
/// [TickerMode], and foregrounded via [WidgetsBindingObserver]. Never mutates
/// run events, persists state, triggers scroll, or rebuilds the message list.
class _LiveElapsedText extends StatefulWidget {
  const _LiveElapsedText({
    super.key,
    required this.isActive,
    required this.isChinese,
    required this.clock,
    required this.startedAt,
    required this.startedMonotonic,
    required this.completedDuration,
    required this.fallbackActiveDuration,
    required this.prefix,
    required this.style,
  });

  final bool isActive;
  final bool isChinese;
  final AssistantClock clock;
  final DateTime? startedAt;
  final Duration? startedMonotonic;
  final Duration? completedDuration;
  final Duration? fallbackActiveDuration;
  final String prefix;
  final TextStyle style;

  @override
  State<_LiveElapsedText> createState() => _LiveElapsedTextState();
}

class _LiveElapsedTextState extends State<_LiveElapsedText>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _tickerVisible = true;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool visible = TickerMode.valuesOf(context).enabled;
    final bool becameVisible = !_tickerVisible && visible;
    _tickerVisible = visible;
    _syncTimer();
    if (becameVisible && mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant _LiveElapsedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive ||
        oldWidget.startedMonotonic != widget.startedMonotonic ||
        oldWidget.startedAt != widget.startedAt ||
        oldWidget.clock != widget.clock) {
      _syncTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool resumed = state == AppLifecycleState.resumed;
    if (_appResumed == resumed) return;
    _appResumed = resumed;
    _syncTimer();
    if (resumed && mounted) {
      setState(() {});
    }
  }

  void _syncTimer() {
    final bool shouldTick = widget.isActive && _tickerVisible && _appResumed;
    if (!shouldTick) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Duration? _currentDuration() {
    if (!widget.isActive) {
      return widget.completedDuration;
    }
    if (widget.startedMonotonic != null) {
      final Duration delta =
          widget.clock.monotonicElapsed() - widget.startedMonotonic!;
      return delta.isNegative ? Duration.zero : delta;
    }
    if (widget.startedAt != null) {
      final Duration delta = widget.clock.utcNow().difference(
        widget.startedAt!,
      );
      return delta.isNegative ? Duration.zero : delta;
    }
    return widget.fallbackActiveDuration ?? Duration.zero;
  }

  @override
  Widget build(BuildContext context) {
    final Duration? duration = _currentDuration();
    if (duration == null) return const SizedBox.shrink();
    final String formatted = formatAssistantElapsed(
      duration,
      isChinese: widget.isChinese,
      active: widget.isActive,
    );
    return Text('${widget.prefix}$formatted', style: widget.style);
  }
}

enum _ActivityStepStatus {
  running,
  completed,
  empty,
  warning,
  failed,
  unknown,
  cancelled,
}

class _StageMeta {
  const _StageMeta({
    required this.runningTitle,
    required this.completedTitle,
    required this.failedTitle,
    required this.runningDetail,
    required this.icon,
    this.emptyTitle,
    this.unavailableTitle,
    this.unknownTitle,
    this.cancelledTitle,
  });

  final String runningTitle;
  final String completedTitle;
  final String failedTitle;
  final String? emptyTitle;
  final String? unavailableTitle;
  final String? unknownTitle;
  final String? cancelledTitle;
  final String runningDetail;
  final IconData icon;
}

class _ActivityStep {
  _ActivityStep({
    required this.key,
    required this.stageId,
    required this.runningTitle,
    required this.completedTitle,
    required this.failedTitle,
    required this.detail,
    required this.icon,
    this.emptyTitle,
    this.unavailableTitle,
    this.unknownTitle,
    this.cancelledTitle,
    this.defaultDetail,
  });

  final String key;
  final String stageId;
  final String runningTitle;
  final String completedTitle;
  final String failedTitle;
  final String? emptyTitle;
  final String? unavailableTitle;
  final String? unknownTitle;
  final String? cancelledTitle;
  final IconData icon;
  String detail;
  final String? defaultDetail;
  String? expandedDetail;
  bool connectionActivity = false;
  _ActivityStepStatus? connectionStatus;
  bool isUnavailableOutcome = false;
  List<String> detailLines = <String>[];
  AiStageResult? stageResult;
  final List<RuleCitation> inspectedSources = <RuleCitation>[];
  final List<RuleCitation> citations = <RuleCitation>[];
  int citationCount = 0;
  _ActivityStepStatus status = _ActivityStepStatus.running;

  String get title => switch (status) {
    _ActivityStepStatus.running => runningTitle,
    _ActivityStepStatus.failed => failedTitle,
    _ActivityStepStatus.empty => emptyTitle ?? completedTitle,
    _ActivityStepStatus.warning =>
      isUnavailableOutcome ? (unavailableTitle ?? failedTitle) : completedTitle,
    _ActivityStepStatus.cancelled => cancelledTitle ?? failedTitle,
    _ActivityStepStatus.unknown => unknownTitle ?? completedTitle,
    _ActivityStepStatus.completed => completedTitle,
  };
}

class _ActivityStepTile extends StatefulWidget {
  const _ActivityStepTile({
    super.key,
    required this.step,
    required this.palette,
    required this.isChinese,
    required this.isRunning,
    required this.isRunCompleted,
    required this.forceExpanded,
  });

  final _ActivityStep step;
  final AppPalette palette;
  final bool isChinese;
  final bool isRunning;
  final bool isRunCompleted;
  final bool forceExpanded;

  @override
  State<_ActivityStepTile> createState() => _ActivityStepTileState();
}

class _ActivityStepTileState extends State<_ActivityStepTile> {
  late final ExpansibleController _controller;
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _controller = ExpansibleController();
    _expanded =
        widget.forceExpanded ||
        (widget.isRunning &&
            (widget.step.status == _ActivityStepStatus.running ||
                widget.step.status == _ActivityStepStatus.failed));
  }

  static bool _stepHasDetails(_ActivityStep step) {
    final bool failed = step.status == _ActivityStepStatus.failed;
    final bool genericDetail =
        !failed && step.detail.isNotEmpty && step.detail == step.defaultDetail;
    return genericDetail ||
        step.detailLines.isNotEmpty ||
        (step.expandedDetail?.trim().isNotEmpty ?? false);
  }

  @override
  void didUpdateWidget(covariant _ActivityStepTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool oldHasDetails = _stepHasDetails(oldWidget.step);
    final bool hasDetails = _stepHasDetails(widget.step);
    final _ActivityStepStatus oldStatus = oldWidget.step.status;
    final _ActivityStepStatus status = widget.step.status;
    final bool statusChanged = oldStatus != status;
    final bool runResumed = !oldWidget.isRunning && widget.isRunning;
    final bool runEnded = oldWidget.isRunning && !widget.isRunning;
    final bool completed = !oldWidget.isRunCompleted && widget.isRunCompleted;
    final bool expandedNow = !oldWidget.forceExpanded && widget.forceExpanded;
    final bool collapsedNow = oldWidget.forceExpanded && !widget.forceExpanded;
    if (!hasDetails) {
      _expanded = false;
      return;
    }
    if (!oldHasDetails) {
      _expanded =
          widget.forceExpanded ||
          (widget.isRunning &&
              (status == _ActivityStepStatus.running ||
                  status == _ActivityStepStatus.failed));
      return;
    }

    if (runEnded || completed || collapsedNow) {
      _controller.collapse();
    } else if (expandedNow) {
      _controller.expand();
    } else if (widget.isRunning &&
        (runResumed || statusChanged) &&
        (status == _ActivityStepStatus.running ||
            status == _ActivityStepStatus.failed)) {
      _controller.expand();
    } else if (widget.isRunning &&
        statusChanged &&
        status != _ActivityStepStatus.running &&
        status != _ActivityStepStatus.failed) {
      _controller.collapse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final _ActivityStep step = widget.step;
    final AppPalette palette = widget.palette;
    final bool running =
        widget.isRunning && step.status == _ActivityStepStatus.running;
    final bool failed = step.status == _ActivityStepStatus.failed;
    final bool warningLike =
        step.status == _ActivityStepStatus.warning ||
        step.status == _ActivityStepStatus.empty ||
        step.status == _ActivityStepStatus.cancelled;
    final bool unknown = step.status == _ActivityStepStatus.unknown;
    final bool genericDetail =
        !failed && step.detail.isNotEmpty && step.detail == step.defaultDetail;
    final bool duplicateTitleSubtitle = step.detail.trim() == step.title.trim();
    final bool hasDetails =
        genericDetail ||
        step.detailLines.isNotEmpty ||
        (step.expandedDetail?.trim().isNotEmpty ?? false);
    final ThemeData theme = Theme.of(context);
    final Color accent = failed
        ? palette.error
        : warningLike
        ? palette.warning
        : unknown
        ? palette.textSecondary
        : running
        ? palette.primary
        : palette.success;
    final IconData leadingIcon = failed
        ? Icons.error_outline_rounded
        : warningLike
        ? Icons.info_outline_rounded
        : unknown
        ? Icons.radio_button_unchecked_rounded
        : running
        ? step.icon
        : Icons.check_circle_outline_rounded;
    final bool hideSubtitle =
        step.detail.trim().isEmpty || genericDetail || duplicateTitleSubtitle;

    final Widget leading = SizedBox(
      width: 22,
      child: Icon(leadingIcon, size: 17, color: accent),
    );
    final Widget titleWidget = Text(
      step.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: palette.textPrimary,
        fontWeight: FontWeight.w700,
      ),
    );
    final Widget? subtitleWidget = hideSubtitle
        ? null
        : Text(
            step.detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.textSecondary,
              height: 1.3,
            ),
          );
    if (!hasDetails) {
      return ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        minLeadingWidth: 22,
        leading: leading,
        title: titleWidget,
        subtitle: subtitleWidget,
        trailing: running
            ? Padding(
                padding: const EdgeInsets.only(left: 8, top: 1),
                child: Text(
                  widget.isChinese ? '进行中' : 'Running',
                  style: theme.textTheme.labelSmall?.copyWith(color: accent),
                ),
              )
            : null,
      );
    }

    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        controller: _controller,
        onExpansionChanged: (bool expanded) {
          if (_expanded == expanded || !mounted) return;
          setState(() => _expanded = expanded);
        },
        initiallyExpanded:
            widget.forceExpanded ||
            (widget.isRunning &&
                (step.status == _ActivityStepStatus.running ||
                    step.status == _ActivityStepStatus.failed)),
        tilePadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        childrenPadding: const EdgeInsets.fromLTRB(43, 0, 12, 10),
        leading: leading,
        title: titleWidget,
        subtitle: subtitleWidget,
        trailing: running
            ? Padding(
                padding: const EdgeInsets.only(left: 8, top: 1),
                child: Text(
                  widget.isChinese ? '进行中' : 'Running',
                  style: theme.textTheme.labelSmall?.copyWith(color: accent),
                ),
              )
            : Icon(
                _expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: palette.textSecondary,
              ),
        children: <Widget>[
          _ActivityDetailBox(
            lines: step.expandedDetail?.trim().isNotEmpty ?? false
                ? <String>[
                    ...step.detailLines,
                    if (genericDetail) step.detail,
                    ...step.expandedDetail!.split('\n'),
                  ]
                : <String>[if (genericDetail) step.detail, ...step.detailLines],
            palette: palette,
          ),
        ],
      ),
    );
  }
}

class _ActivityDetailBox extends StatelessWidget {
  const _ActivityDetailBox({required this.lines, required this.palette});

  final List<String> lines;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: palette.surfaceVariant.withValues(alpha: 0.48),
        border: Border(
          left: BorderSide(
            color: palette.outline.withValues(alpha: 0.52),
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int index = 0; index < lines.length; index++)
            Padding(
              padding: EdgeInsets.only(
                bottom: index == lines.length - 1 ? 0 : 4,
              ),
              child: Text(
                lines[index],
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.textSecondary,
                  height: 1.45,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
