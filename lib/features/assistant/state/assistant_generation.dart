part of 'ai_run_provider.dart';

enum _StopReason { user, lifecycle }

class _ChatGenerationState {
  String? userMessageId;
  String? assistantMessageId;
  String? localTurnId;
  int attemptNumber = 0;
  Completer<void>? finished;
  AiApiConfig? requestConfig;
  Completer<void>? _abort;
  bool get isSending => _abort != null;
  _StopReason? _stopReason;
  bool get wasStopped => _stopReason != null;
  bool get isStopping => isSending && _stopReason == _StopReason.user;
  bool terminalCommitted = false;

  bool syntheticRun = false;
  bool checkpointRestored = false;
  AiRunResult? runResult;
  int runSequence = 0;
  String? runId;
  String? contextKey;
  DateTime? runStartedAt;
  DateTime? runCompletedAt;
  DateTime? turnStartedAtUtc;
  Duration? turnStartedMonotonic;
  Duration? frozenElapsed;
  AiRunStatus? runStatus;
  int operationToken = 0;
  int contextEpoch = 0;
  final List<AiRunEvent> runEvents = <AiRunEvent>[];
  final Set<(String, int, AiRunEventType)> eventIds = {};
  List<AiRunEvent>? cachedEvents;
  List<AiRunEvent> get eventSnapshot =>
      cachedEvents ??= List<AiRunEvent>.unmodifiable(runEvents);
  bool useGlobalMode = false;

  Future<void> beginRequest() {
    _stopReason = null;
    terminalCommitted = false;
    frozenElapsed = null;
    final signal = Completer<void>();
    _abort = signal;
    return signal.future;
  }

  void endRequest() {
    _abort = null;
  }

  // Record the first cause before the abort wakes the stream consumer.
  void stop([_StopReason reason = _StopReason.lifecycle]) {
    if (!isSending || wasStopped) return;
    _stopReason = reason;
    final signal = _abort;
    if (signal != null && !signal.isCompleted) signal.complete();
  }

  ChatMessage? stoppedReply(
    ChatMessage draft, {
    required bool promptCommitted,
    required String prompt,
    required AppCopy copy,
    AiRunSummary? runSummary,
  }) {
    final String sanitized = sanitizeAssistantCitationText(draft.text).trim();
    final bool hasText = sanitized.isNotEmpty;
    final bool userStopped = _stopReason == _StopReason.user;
    if (!hasText && (!userStopped || !promptCommitted)) {
      return null;
    }
    // A stopped or lifecycle-interrupted draft must NEVER be promoted to
    // `complete` or carry verified citations/verdict sources.
    return draft.copyWith(
      text: hasText
          ? sanitized
          : copy.localized('已停止生成', 'Generation stopped'),
      state: userStopped
          ? ChatMessageState.cancelled
          : ChatMessageState.incomplete,
      clearSource: true,
      evidence: const <EvidenceChunk>[],
      citations: const <RuleCitation>[],
      canRetry: true,
      retryPrompt: prompt,
      runSummary: runSummary,
    );
  }
}
