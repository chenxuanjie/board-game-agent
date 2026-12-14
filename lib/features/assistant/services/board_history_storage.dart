import 'dart:convert';

import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';

import '../models/ai_conversation.dart';
import 'conversation_store.dart';

typedef BoardHistoryProjection = ({
  Map<String, dynamic> updated,
  Set<String> deleted,
  bool complete,
  String? selection,
});

/// Uses the existing personal database for accounts and v4 JSON for local
/// snapshots. AppController retains the save queue and identity drain barrier.
final class BoardHistoryStorage
    implements
        AssistantHistoryStorage<Map<String, dynamic>, BoardHistoryProjection?> {
  BoardHistoryStorage(this.store);
  final ConversationStore store;
  final _encoded = <String, String>{};

  @override
  Future<BoardHistoryProjection?> readProjection({
    void Function(void Function())? stage,
  }) async {
    const timeout = Duration(seconds: 8);
    final changes = await store.loadChanges(stage: stage).timeout(timeout);
    if (changes != null) {
      return (
        updated: changes.updated,
        deleted: changes.deleted,
        complete: false,
        selection: null,
      );
    }
    final stored = await store.load().timeout(timeout);
    if (stored == null) return null;
    final json = jsonDecode(stored) as Map<String, dynamic>;
    return (
      updated:
          json['conversations'] as Map<String, dynamic>? ?? <String, dynamic>{},
      deleted: const <String>{},
      complete: true,
      selection: (json['selectedConversationId'] as String?)?.trim(),
    );
  }

  void adopt(Map<String, AiConversation> restored) {
    _encoded.clear();
    for (final entry in restored.entries) {
      if (!entry.value.isDraft) {
        _encoded[entry.key] = jsonEncode(entry.value.toMap());
      }
    }
  }

  Future<void> persist(
    Map<String, AiConversation> conversations, {
    required String? selectedId,
    Set<String>? changedIds,
    String? excludingConversationId,
    AiConversation? replacement,
  }) {
    final personal = store.personalStore != null;
    final ids =
        changedIds ??
        (personal && excludingConversationId != null
            ? const <String>[]
            : conversations.keys);
    // Dart 3.11.5's Web compiler crashes on an inline const constructor
    // in the value of a null-aware map entry. Keep the deletion marker here.
    const deletion = AssistantHistoryChange<Map<String, dynamic>>(null);
    final changes = <String, AssistantHistoryChange<Map<String, dynamic>>>{
      for (final id in ids)
        if (id != excludingConversationId &&
            conversations[id]?.isDraft == false)
          id: AssistantHistoryChange(conversations[id]!.toMap()),
      if (!personal)
        for (final id in _encoded.keys)
          if (conversations[id]?.isDraft != false) id: deletion,
      ?excludingConversationId: deletion,
      if (replacement != null && !replacement.isDraft)
        replacement.id: AssistantHistoryChange(replacement.toMap()),
    };
    return saveChanges(
      changes,
      selectedId: conversations[selectedId]?.isDraft == false
          ? selectedId
          : null,
    );
  }

  @override
  Future<void> saveChanges(
    Map<String, AssistantHistoryChange<Map<String, dynamic>>> changes, {
    String? selectedId,
  }) async {
    final batch = AssistantHistoryBatch(changes);
    if (store.personalStore != null) {
      if (!await store.saveChanges(batch.updated, batch.deleted)) {
        throw ConversationSaveException('Personal history store unavailable');
      }
      return;
    }
    // Re-encode only changed threads. Publish the cache after the atomic save.
    final encoded = Map.of(_encoded)
      ..removeWhere((key, _) => batch.deleted.contains(key));
    for (final entry in batch.updated.entries) {
      encoded[entry.key] = jsonEncode(entry.value);
    }
    final metadata = jsonEncode({
      'version': 4,
      'savedAt': DateTime.now().toIso8601String(),
      'selectedConversationId': selectedId,
    });
    final entries = encoded.entries
        .map((entry) => '${jsonEncode(entry.key)}:${entry.value}')
        .join(',');
    await store.save(
      '${metadata.substring(0, metadata.length - 1)},"conversations":{$entries}}',
    );
    _encoded
      ..clear()
      ..addAll(encoded);
  }
}
