part of '../app_controller.dart';

class _StreamTextBatcher {
  _StreamTextBatcher(this._onFlush);

  final void Function(String delta) _onFlush;
  final StringBuffer _buffer = StringBuffer();
  Timer? _timer;

  void add(String delta) {
    if (delta.isEmpty) return;
    _buffer.write(delta);
    _timer ??= Timer(const Duration(milliseconds: 40), flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_buffer.isEmpty) return;
    final String delta = _buffer.toString();
    _buffer.clear();
    _onFlush(delta);
  }

  void dispose() {
    flush();
  }
}

enum _StopReason { user, lifecycle }

class _ChatGenerationState {
  String? userMessageId;
  Completer<void>? finished;
  AiApiConfig? requestConfig;
  Completer<void>? _abort;
  bool get isSending => _abort != null;
  _StopReason? _stopReason;
  bool get wasStopped => _stopReason != null;

  bool syntheticRun = false;
  bool checkpointRestored = false;
  AiRunResult? runResult;
  int runSequence = 0;
  String? runId;
  String? contextKey;
  DateTime? runStartedAt;
  DateTime? runCompletedAt;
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
    BoardGameAiAnswer? answer,
  }) {
    final hasText = draft.text.trim().isNotEmpty;
    if (!hasText && (_stopReason != _StopReason.user || !promptCommitted)) {
      return null;
    }
    return draft.copyWith(
      text: hasText
          ? draft.text
          : copy.localized('已停止生成', 'Generation stopped'),
      state: hasText ? ChatMessageState.complete : ChatMessageState.failed,
      source: hasText ? answer?.source : null,
      evidence: hasText ? answer?.evidence : null,
      citations: hasText ? answer?.citations : null,
      canRetry: true,
      retryPrompt: prompt,
    );
  }
}
