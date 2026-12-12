import 'dart:async';
import 'dart:convert';

import 'package:app_ai_assistant/model_access.dart';
import 'package:board_game_agent/app/state/assistant_model_catalog.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_conversation.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/board_history_storage.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'catalog coalesces a refresh and ignores an old account result',
    () async {
      final calls = <Completer<List<AiModel>>>[];
      final catalog = AssistantModelCatalog(
        fetch: (_) {
          final call = Completer<List<AiModel>>();
          calls.add(call);
          return call.future;
        },
        presentError: (_) => 'unavailable',
        changed: () {},
      );
      final alice = AiApiConfig.defaultLoomex.copyWith(accountContext: 'alice');
      final bob = alice.copyWith(accountContext: 'bob');
      final first = catalog.refresh(alice);
      expect(identical(first, catalog.refresh(alice)), isTrue);
      final second = catalog.refresh(bob);
      expect(calls, hasLength(2));
      calls[1].complete(const [
        AiModel(id: 'gpt-5.6'),
        AiModel(id: 'unlisted'),
      ]);
      await second;
      calls.first.completeError(StateError('old account'));
      await expectLater(first, throwsStateError);
      expect(catalog.models.single.id, 'gpt-5.6');
      expect(catalog.error, isNull);
      expect(catalog.state, AiModelLoadState.success);
      final late = catalog.refresh(bob);
      catalog.reset();
      calls.last.complete(const [AiModel(id: 'gpt-5.6')]);
      await late;
      expect(catalog.models, isEmpty);
      expect(catalog.state, AiModelLoadState.idle);
    },
  );

  test('a changed authentication header invalidates a provider catalog', () {
    const config = AiApiConfig.defaultOpenAi;
    expect(
      AssistantModelCatalog.sameSource(
        config,
        config.copyWith(apiKeyHeader: 'X-Key'),
      ),
      isFalse,
    );
    expect(
      AssistantModelCatalog.sameSource(config, config.copyWith(model: 'next')),
      isTrue,
    );
  });

  test(
    'guest v4 preserves untouched threads and ignores a failed delete and draft selection',
    () async {
      final store = _Snapshots();
      final history = BoardHistoryStorage(store);
      final now = DateTime.utc(2026);
      AiConversation chat(String id, {bool draft = false}) => AiConversation(
        id: id,
        title: id,
        scope: AiConversationScope.global,
        createdAt: now,
        updatedAt: now,
        messages: [
          if (!draft)
            ChatMessage(
              id: 'm-$id',
              role: ChatRole.user,
              text: 'text',
              timestamp: now,
            ),
        ],
      );
      final chats = {
        'a': chat('a'),
        'b': chat('b'),
        'draft': chat('draft', draft: true),
      };
      await history.persist(chats, selectedId: 'a');
      expect(jsonDecode(store.data!)['version'], 4);
      final first = (await history.readProjection())!;
      expect(first.selection, 'a');
      expect(first.updated.keys, unorderedEquals(['a', 'b']));
      store.fail = true;
      await expectLater(
        history.persist(chats, selectedId: 'b', excludingConversationId: 'a'),
        throwsStateError,
      );
      store.fail = false;
      chats['b']!.title = 'updated';
      await history.persist(chats, selectedId: 'draft', changedIds: {'b'});
      final after = (await history.readProjection())!;
      expect(after.updated['a'], first.updated['a']);
      expect(after.updated['b']['title'], 'updated');
      expect(after.selection, isNull);
      await history.persist(
        chats,
        selectedId: 'b',
        excludingConversationId: 'a',
      );
      expect((await history.readProjection())!.updated.keys, ['b']);
    },
  );
}

class _Snapshots extends ConversationStore {
  String? data;
  bool fail = false;
  @override
  Future<String?> load() async => data;
  @override
  Future<void> save(String payload) async {
    if (fail) throw StateError('write failed');
    data = payload;
  }
}
