import 'dart:convert';

import 'package:board_game_agent/features/assistant/models/ai_conversation.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';

String savedGameConversationSnapshot({
  required String conversationId,
  required String gameId,
}) {
  final timestamp = DateTime.utc(2026);
  final conversation = AiConversation(
    id: conversationId,
    title: 'Rules question',
    scope: AiConversationScope.game,
    gameId: gameId,
    createdAt: timestamp,
    updatedAt: timestamp,
    messages: [
      ChatMessage(
        id: 'rules-question',
        role: ChatRole.user,
        text: 'How does setup work?',
        timestamp: timestamp,
      ),
    ],
  );
  return jsonEncode({
    'version': 4,
    'selectedConversationId': conversationId,
    'conversations': {conversationId: conversation.toMap()},
  });
}

/// Keeps validated v4 snapshots in this instance only.
class MemoryConversationStore extends ConversationStore {
  MemoryConversationStore({super.identityUserId});
  String? value;
  bool fail = false;
  int writes = 0;

  @override
  Future<String?> load() async => value;

  @override
  Future<void> save(String payload) async {
    if (fail) throw StateError('test write failure');
    jsonDecode(payload);
    ++writes;
    value = payload;
  }
}
