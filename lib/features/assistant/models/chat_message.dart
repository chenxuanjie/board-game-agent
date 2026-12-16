import 'ai_run.dart';
import 'answer_source.dart';
import 'evidence_chunk.dart';
import 'rule_citation.dart';

enum ChatRole { user, assistant }

enum ChatMessageState { complete, streaming, cancelled, incomplete, failed }

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.timestamp,
    this.source,
    List<EvidenceChunk> evidence = const <EvidenceChunk>[],
    List<RuleCitation> citations = const <RuleCitation>[],
    this.state = ChatMessageState.complete,
    this.canRetry = false,
    this.retryPrompt,
    this.runSummary,
  }) : evidence = List<EvidenceChunk>.unmodifiable(evidence),
       citations = List<RuleCitation>.unmodifiable(citations);

  final String id;
  final ChatRole role;
  final String text;
  final DateTime timestamp;
  final AnswerSource? source;
  final List<EvidenceChunk> evidence;
  final List<RuleCitation> citations;
  final ChatMessageState state;
  final bool canRetry;
  final String? retryPrompt;
  final AiRunSummary? runSummary;

  bool get isComplete => state == ChatMessageState.complete;
  bool get isStreaming => state == ChatMessageState.streaming;
  bool get isCancelled => state == ChatMessageState.cancelled;
  bool get isIncomplete => state == ChatMessageState.incomplete;
  bool get isFailed => state == ChatMessageState.failed;
  bool get isInterrupted => isCancelled || isIncomplete;

  ChatMessage copyWith({
    String? text,
    AnswerSource? source,
    bool clearSource = false,
    List<EvidenceChunk>? evidence,
    List<RuleCitation>? citations,
    ChatMessageState? state,
    bool? canRetry,
    String? retryPrompt,
    bool clearRetryPrompt = false,
    AiRunSummary? runSummary,
    bool clearRunSummary = false,
    DateTime? timestamp,
  }) {
    return ChatMessage(
      id: id,
      role: role,
      text: text ?? this.text,
      timestamp: timestamp ?? this.timestamp,
      source: clearSource ? null : (source ?? this.source),
      evidence: evidence ?? this.evidence,
      citations: citations ?? this.citations,
      state: state ?? this.state,
      canRetry: canRetry ?? this.canRetry,
      retryPrompt: clearRetryPrompt ? null : (retryPrompt ?? this.retryPrompt),
      runSummary: clearRunSummary ? null : (runSummary ?? this.runSummary),
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'role': role.name,
      'text': text,
      'timestamp': timestamp.toIso8601String(),
      if (source != null) 'source': source!.code,
      if (evidence.isNotEmpty)
        'evidence': evidence.map((EvidenceChunk item) => item.toMap()).toList(),
      if (citations.isNotEmpty)
        'citations': citations
            .map((RuleCitation item) => item.toMap())
            .toList(),
      // Persist the true lifecycle state; never promote an unfinished draft
      // into a completed answer during serialization.
      'state': state.name,
      if (canRetry) 'canRetry': true,
      if (retryPrompt != null) 'retryPrompt': retryPrompt,
      if (runSummary != null) 'runSummary': runSummary!.toMap(),
    };
  }

  factory ChatMessage.fromMap(Map<String, dynamic> map) {
    final DateTime? timestamp = DateTime.tryParse(
      map['timestamp'] as String? ?? '',
    );
    if (timestamp == null) {
      throw const FormatException('Invalid message timestamp');
    }
    AiRunSummary? runSummary;
    final Object? rawSummary = map['runSummary'];
    if (rawSummary is Map) {
      try {
        final AiRunSummary parsed = AiRunSummary.fromMap(
          Map<String, dynamic>.from(rawSummary),
        );
        if (parsed.assistantMessageId.isNotEmpty || parsed.steps.isNotEmpty) {
          runSummary = parsed;
        }
      } catch (_) {
        runSummary = null;
      }
    }
    return ChatMessage(
      id: map['id'] as String? ?? '',
      role: ChatRole.values.firstWhere(
        (ChatRole role) => role.name == map['role'],
        orElse: () => ChatRole.assistant,
      ),
      text: map['text'] as String? ?? '',
      timestamp: timestamp,
      source: _parseSource(map['source'] as String?),
      evidence: (map['evidence'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(EvidenceChunk.fromMap)
          .toList(),
      citations: (map['citations'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(RuleCitation.fromMap)
          .toList(),
      state: _parseState(map['state'] as String?),
      canRetry: map['canRetry'] as bool? ?? false,
      retryPrompt: map['retryPrompt'] as String?,
      runSummary: runSummary,
    );
  }

  static AnswerSource? _parseSource(String? value) {
    for (final AnswerSource source in AnswerSource.values) {
      if (source.code == value) return source;
    }
    return null;
  }

  static ChatMessageState _parseState(String? value) {
    // Legacy records written before the state field existed omitted it.
    if (value == null || value.trim().isEmpty) {
      return ChatMessageState.complete;
    }
    final String normalized = value.trim();
    for (final ChatMessageState state in ChatMessageState.values) {
      if (state.name == normalized) {
        return state;
      }
    }
    // Any unrecognized future/corrupted state must fail closed to incomplete
    // rather than promoting an unverified turn to complete.
    return ChatMessageState.incomplete;
  }
}
