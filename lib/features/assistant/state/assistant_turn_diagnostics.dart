import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Clock source separating UTC wall timestamps (for cross-process restore)
/// from monotonic elapsed measurements (immune to system clock adjustments).
final class AssistantClock {
  AssistantClock({
    required DateTime Function() utcNow,
    required Duration Function() monotonicElapsed,
  }) : _utcNow = utcNow,
       _monotonicElapsed = monotonicElapsed;

  factory AssistantClock.system() {
    final Stopwatch stopwatch = Stopwatch()..start();
    return AssistantClock(
      utcNow: () => DateTime.now().toUtc(),
      monotonicElapsed: () => stopwatch.elapsed,
    );
  }

  final DateTime Function() _utcNow;
  final Duration Function() _monotonicElapsed;

  DateTime utcNow() => _utcNow();
  Duration monotonicElapsed() => _monotonicElapsed();
}

final assistantClockProvider = Provider<AssistantClock>(
  (Ref ref) => AssistantClock.system(),
);

final assistantTurnDiagnosticsProvider = Provider<AssistantTurnDiagnostics>(
  (Ref ref) => AssistantTurnDiagnostics(clock: ref.watch(assistantClockProvider)),
);

/// Anonymous per-tool timing record without tool arguments or raw payloads.
final class AssistantToolTiming {
  const AssistantToolTiming({
    required this.toolName,
    this.toolCallId,
    required this.startedAtMs,
    this.completedAtMs,
    this.outcomeStatus,
    this.outcomeCode,
  });

  final String toolName;
  final String? toolCallId;
  final int startedAtMs;
  final int? completedAtMs;
  final String? outcomeStatus;
  final String? outcomeCode;

  int? get durationMs =>
      completedAtMs == null ? null : (completedAtMs! - startedAtMs).clamp(0, 1 << 30);
}

/// Anonymous per-turn lifecycle trace used to diagnose blank-body completion,
/// slow first-token waits, and scroll/layout regressions without logging user
/// prompts, answer bodies, secrets, or raw tool arguments.
final class AssistantTurnTrace {
  const AssistantTurnTrace({
    required this.turnId,
    required this.conversationId,
    required this.assistantMessageId,
    required this.attempt,
    required this.startedAtUtc,
    this.correlationId,
    this.firstVisibleTextMs,
    this.firstTextMissingReason,
    this.firstLayoutMs,
    this.firstVisibleInViewportMs,
    this.terminalArrivedMs,
    this.messageReplacedMs,
    this.listPublishedMs,
    this.stoppedMs,
    this.speechStartedMs,
    this.finalBodyNonEmpty = false,
    this.finalBodyLength = 0,
    this.terminalStatus,
    this.scrollFollowingAtCommit,
    this.modelRequestCount = 0,
    this.retryCount = 0,
    this.errorCategory,
    this.toolTimings = const <AssistantToolTiming>[],
  });

  final String turnId;
  final String conversationId;
  final String assistantMessageId;
  final int attempt;
  final DateTime startedAtUtc;
  final String? correlationId;
  final int? firstVisibleTextMs;
  final String? firstTextMissingReason;
  final int? firstLayoutMs;
  final int? firstVisibleInViewportMs;
  final int? terminalArrivedMs;
  final int? messageReplacedMs;
  final int? listPublishedMs;
  final int? stoppedMs;
  final int? speechStartedMs;
  final bool finalBodyNonEmpty;
  final int finalBodyLength;
  final String? terminalStatus;
  final bool? scrollFollowingAtCommit;
  final int modelRequestCount;
  final int retryCount;
  final String? errorCategory;
  final List<AssistantToolTiming> toolTimings;
}

class _MutableTurnTrace {
  _MutableTurnTrace({
    required this.turnId,
    required this.conversationId,
    required this.assistantMessageId,
    required this.attempt,
    required this.startedAtUtc,
    required this.startedMonotonic,
    this.correlationId,
  });

  final String turnId;
  final String conversationId;
  final String assistantMessageId;
  final int attempt;
  final DateTime startedAtUtc;
  final Duration startedMonotonic;
  final String? correlationId;

  int? firstVisibleTextMs;
  String? firstTextMissingReason;
  int? firstLayoutMs;
  int? firstVisibleInViewportMs;
  int? terminalArrivedMs;
  int? messageReplacedMs;
  int? listPublishedMs;
  int? stoppedMs;
  int? speechStartedMs;
  bool finalBodyNonEmpty = false;
  int finalBodyLength = 0;
  String? terminalStatus;
  bool? scrollFollowingAtCommit;
  int modelRequestCount = 1;
  int retryCount = 0;
  String? errorCategory;
  final List<AssistantToolTiming> toolTimings = <AssistantToolTiming>[];

  int elapsedMs(AssistantClock clock) {
    final int delta =
        clock.monotonicElapsed().inMilliseconds - startedMonotonic.inMilliseconds;
    return delta < 0 ? 0 : delta;
  }

  AssistantTurnTrace snapshot() => AssistantTurnTrace(
    turnId: turnId,
    conversationId: conversationId,
    assistantMessageId: assistantMessageId,
    attempt: attempt,
    startedAtUtc: startedAtUtc,
    correlationId: correlationId,
    firstVisibleTextMs: firstVisibleTextMs,
    firstTextMissingReason: firstTextMissingReason,
    firstLayoutMs: firstLayoutMs,
    firstVisibleInViewportMs: firstVisibleInViewportMs,
    terminalArrivedMs: terminalArrivedMs,
    messageReplacedMs: messageReplacedMs,
    listPublishedMs: listPublishedMs,
    stoppedMs: stoppedMs,
    speechStartedMs: speechStartedMs,
    finalBodyNonEmpty: finalBodyNonEmpty,
    finalBodyLength: finalBodyLength,
    terminalStatus: terminalStatus,
    scrollFollowingAtCommit: scrollFollowingAtCommit,
    modelRequestCount: modelRequestCount,
    retryCount: retryCount,
    errorCategory: errorCategory,
    toolTimings: List<AssistantToolTiming>.unmodifiable(toolTimings),
  );
}

/// Bounded in-memory recorder for anonymous assistant turn milestones (S0/Bug 17).
class AssistantTurnDiagnostics {
  AssistantTurnDiagnostics({
    required this.clock,
    this.maxRetainedTurns = 32,
  });

  final AssistantClock clock;
  final int maxRetainedTurns;

  final Map<String, _MutableTurnTrace> _byTurnId = <String, _MutableTurnTrace>{};
  final Map<String, _MutableTurnTrace> _byMessageId =
      <String, _MutableTurnTrace>{};
  final ListQueue<String> _order = ListQueue<String>();

  List<AssistantTurnTrace> get recentTraces => _order
      .map((String id) => _byTurnId[id]?.snapshot())
      .whereType<AssistantTurnTrace>()
      .toList(growable: false);

  AssistantTurnTrace? traceForTurn(String turnId) =>
      _byTurnId[turnId]?.snapshot();

  AssistantTurnTrace? traceForMessage(String messageId) =>
      _byMessageId[messageId]?.snapshot();

  void startTurn({
    required String turnId,
    required String conversationId,
    required String assistantMessageId,
    required int attempt,
    String? correlationId,
    DateTime? startedAtUtc,
    Duration? startedMonotonic,
  }) {
    final _MutableTurnTrace trace = _MutableTurnTrace(
      turnId: turnId,
      conversationId: conversationId,
      assistantMessageId: assistantMessageId,
      attempt: attempt,
      correlationId: correlationId,
      startedAtUtc: startedAtUtc ?? clock.utcNow(),
      startedMonotonic: startedMonotonic ?? clock.monotonicElapsed(),
    );
    _byTurnId[turnId] = trace;
    _byMessageId[assistantMessageId] = trace;
    _order.addLast(turnId);
    while (_order.length > maxRetainedTurns) {
      final String evicted = _order.removeFirst();
      final _MutableTurnTrace? removed = _byTurnId.remove(evicted);
      if (removed != null &&
          identical(_byMessageId[removed.assistantMessageId], removed)) {
        _byMessageId.remove(removed.assistantMessageId);
      }
    }
  }

  void recordFirstVisibleText(String turnId) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null || trace.firstVisibleTextMs != null) return;
    trace.firstVisibleTextMs = trace.elapsedMs(clock);
    trace.firstTextMissingReason = null;
  }

  void recordToolStarted(
    String turnId, {
    required String toolName,
    String? toolCallId,
  }) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null) return;
    trace.toolTimings.add(
      AssistantToolTiming(
        toolName: toolName,
        toolCallId: toolCallId,
        startedAtMs: trace.elapsedMs(clock),
      ),
    );
  }

  void recordToolCompleted(
    String turnId, {
    required String toolName,
    String? toolCallId,
    String? outcomeStatus,
    String? outcomeCode,
  }) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null) return;
    final int nowMs = trace.elapsedMs(clock);
    int index = -1;
    if (toolCallId != null && toolCallId.isNotEmpty) {
      index = trace.toolTimings.lastIndexWhere(
        (AssistantToolTiming item) => item.toolCallId == toolCallId,
      );
    }
    if (index < 0) {
      index = trace.toolTimings.lastIndexWhere(
        (AssistantToolTiming item) =>
            item.toolName == toolName && item.completedAtMs == null,
      );
    }
    if (index >= 0) {
      final AssistantToolTiming existing = trace.toolTimings[index];
      trace.toolTimings[index] = AssistantToolTiming(
        toolName: existing.toolName,
        toolCallId: existing.toolCallId ?? toolCallId,
        startedAtMs: existing.startedAtMs,
        completedAtMs: nowMs,
        outcomeStatus: outcomeStatus,
        outcomeCode: outcomeCode,
      );
    } else {
      trace.toolTimings.add(
        AssistantToolTiming(
          toolName: toolName,
          toolCallId: toolCallId,
          startedAtMs: nowMs,
          completedAtMs: nowMs,
          outcomeStatus: outcomeStatus,
          outcomeCode: outcomeCode,
        ),
      );
    }
  }

  void recordRetry(String turnId) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null) return;
    trace.retryCount += 1;
    trace.modelRequestCount += 1;
  }

  void recordStopped(String turnId) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null || trace.stoppedMs != null) return;
    trace.stoppedMs = trace.elapsedMs(clock);
  }

  void recordTerminalArrived(
    String turnId, {
    required String status,
    required int bodyLength,
    String? errorCategory,
  }) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null) return;
    trace.terminalArrivedMs ??= trace.elapsedMs(clock);
    trace.terminalStatus = status;
    trace.finalBodyLength = bodyLength;
    trace.finalBodyNonEmpty = bodyLength > 0;
    trace.errorCategory = errorCategory;
    if (trace.firstVisibleTextMs == null) {
      trace.firstTextMissingReason ??= bodyLength > 0
          ? 'committed_without_stream_delta'
          : errorCategory ?? status;
    }
  }

  void recordMessageReplaced(String turnId, {required int bodyLength}) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null) return;
    trace.messageReplacedMs = trace.elapsedMs(clock);
    trace.finalBodyLength = bodyLength;
    trace.finalBodyNonEmpty = bodyLength > 0;
    if (bodyLength > 0 &&
        trace.firstVisibleTextMs == null &&
        (trace.terminalStatus == null || trace.terminalStatus == 'completed')) {
      trace.firstVisibleTextMs = trace.messageReplacedMs;
      trace.firstTextMissingReason = null;
    }
  }

  void recordListPublished(String turnId, {bool? scrollFollowing}) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null) return;
    trace.listPublishedMs = trace.elapsedMs(clock);
    if (scrollFollowing != null) {
      trace.scrollFollowingAtCommit = scrollFollowing;
    }
    debugPrint(
      '[chat-trace] corr=${trace.correlationId} turn=${trace.turnId} '
      'status=${trace.terminalStatus} bodyLen=${trace.finalBodyLength} '
      'firstTextMs=${trace.firstVisibleTextMs} missing=${trace.firstTextMissingReason} '
      'terminalMs=${trace.terminalArrivedMs} replacedMs=${trace.messageReplacedMs} '
      'publishedMs=${trace.listPublishedMs} tools=${trace.toolTimings.length} '
      'retries=${trace.retryCount}',
    );
  }

  void recordMessageLaidOut(
    String messageId, {
    required bool visibleInViewport,
    bool? scrollFollowing,
  }) {
    final _MutableTurnTrace? trace = _byMessageId[messageId];
    if (trace == null) return;
    final int nowMs = trace.elapsedMs(clock);
    trace.firstLayoutMs ??= nowMs;
    if (visibleInViewport) {
      trace.firstVisibleInViewportMs ??= nowMs;
    }
    if (scrollFollowing != null) {
      trace.scrollFollowingAtCommit ??= scrollFollowing;
    }
  }

  void recordSpeechStarted(String turnId) {
    final _MutableTurnTrace? trace = _byTurnId[turnId];
    if (trace == null || trace.speechStartedMs != null) return;
    trace.speechStartedMs = trace.elapsedMs(clock);
  }
}
