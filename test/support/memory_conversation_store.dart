import 'dart:convert';

import 'package:board_game_agent/features/assistant/services/conversation_store.dart';

/// Keeps validated v4 snapshots in this instance only.
class MemoryConversationStore extends ConversationStore {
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
