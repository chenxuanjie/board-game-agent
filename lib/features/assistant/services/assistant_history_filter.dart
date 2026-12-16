import '../models/chat_message.dart';
import 'citation_text_sanitizer.dart';

/// A clean, model-safe conversation history turn shared by account AG-UI and
/// BYOK providers.
class ModelHistoryMessage {
  const ModelHistoryMessage({
    required this.id,
    required this.role,
    required this.text,
  });

  final String id;
  final ChatRole role;
  final String text;
}

const Set<String> _localPlaceholderReplies = <String>{
  '已停止生成',
  'Generation stopped',
  '未收到完整回答，请重试。',
  'Did not receive a complete answer. Try again.',
};

/// Returns whether an assistant message is safe to include in outgoing model
/// conversation history.
///
/// Only completed, non-retryable assistant replies with non-empty sanitized
/// text are eligible. Streaming drafts, cancelled/incomplete fragments, failed
/// notices, and empty placeholders are excluded.
bool isAssistantMessageHistoryEligible(ChatMessage message) {
  if (message.role != ChatRole.assistant) return false;
  if (message.state != ChatMessageState.complete) return false;
  if (message.canRetry) return false;
  final String clean = sanitizeAssistantCitationText(message.text).trim();
  if (clean.isEmpty) return false;
  if (_localPlaceholderReplies.contains(clean)) return false;
  return true;
}

/// Filters conversation history for outgoing model requests.
///
/// Shared by account AG-UI, BYOK chat-completions, and BYOK Responses paths:
/// - Keeps valid completed Q&A pairs and distinct user follow-ups.
/// - Excludes streaming, cancelled, incomplete, failed, retryable, and empty
///   assistant messages, and strips internal citation markup from assistant
///   replies.
/// - Collapses consecutive identical user prompts left behind by failed retry
///   copies.
/// - When [excludeFromMessageId] is set (AG-UI), stops before that user message
///   and trims any trailing duplicate of [currentPrompt] so the current prompt
///   is transmitted only once.
/// - When [appendCurrentPrompt] is true (BYOK), ensures [currentPrompt] appears
///   exactly once at the tail.
List<ModelHistoryMessage> filterModelConversationHistory(
  List<ChatMessage> history, {
  String? excludeFromMessageId,
  String? currentPrompt,
  bool appendCurrentPrompt = false,
  int? maxHistoryMessages,
  int? maxMessages,
}) {
  final Iterable<ChatMessage> source = excludeFromMessageId == null
      ? history
      : history.takeWhile((ChatMessage m) => m.id != excludeFromMessageId);

  final List<ModelHistoryMessage> filtered = <ModelHistoryMessage>[];
  for (final ChatMessage message in source) {
    if (message.role == ChatRole.user) {
      final String text = message.text.trim();
      if (text.isEmpty) continue;
      // Drop consecutive duplicate user messages left behind after a failed
      // assistant turn was removed.
      if (filtered.isNotEmpty &&
          filtered.last.role == ChatRole.user &&
          filtered.last.text == text) {
        filtered[filtered.length - 1] = ModelHistoryMessage(
          id: message.id,
          role: ChatRole.user,
          text: text,
        );
        continue;
      }
      filtered.add(
        ModelHistoryMessage(
          id: message.id,
          role: ChatRole.user,
          text: text,
        ),
      );
      continue;
    }

    if (!isAssistantMessageHistoryEligible(message)) continue;
    final String clean = sanitizeAssistantCitationText(message.text).trim();
    filtered.add(
      ModelHistoryMessage(
        id: message.id,
        role: ChatRole.assistant,
        text: clean,
      ),
    );
  }

  final String trimmedPrompt = currentPrompt?.trim() ?? '';
  if (trimmedPrompt.isNotEmpty) {
    // Strip any trailing duplicate of the current prompt so it is never sent
    // twice (either when AG-UI transmits the prompt separately or when BYOK
    // appends it below).
    while (filtered.isNotEmpty &&
        filtered.last.role == ChatRole.user &&
        filtered.last.text == trimmedPrompt) {
      filtered.removeLast();
    }
  }

  if (maxHistoryMessages != null &&
      maxHistoryMessages > 0 &&
      filtered.length > maxHistoryMessages) {
    filtered.removeRange(0, filtered.length - maxHistoryMessages);
  }

  if (appendCurrentPrompt && trimmedPrompt.isNotEmpty) {
    filtered.add(
      ModelHistoryMessage(
        id: excludeFromMessageId ?? '',
        role: ChatRole.user,
        text: trimmedPrompt,
      ),
    );
  }

  if (maxMessages != null &&
      maxMessages > 0 &&
      filtered.length > maxMessages) {
    return List<ModelHistoryMessage>.unmodifiable(
      filtered.sublist(filtered.length - maxMessages),
    );
  }
  return List<ModelHistoryMessage>.unmodifiable(filtered);
}
