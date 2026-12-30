import 'dart:async';
import 'dart:convert';

import 'package:app_ai_assistant/logic.dart'
    show AgentTool, AgentToolDispatcher, AgentToolResult;
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_conversation.dart';
import 'package:board_game_agent/features/assistant/services/app_query_tools.dart';
import 'package:board_game_agent/features/assistant/models/ai_run.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/app_write_tools.dart';
import 'package:board_game_agent/ui/shared/assistant/agent_write_confirmation.dart';
import 'package:board_game_agent/ui/shared/game_ranking_screen.dart';
import 'package:board_game_agent/ui/shared/ranking_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response sse(
  Map input,
  List<Map<String, Object?>> frames, {
  Object? outcome,
}) {
  final ids = {'threadId': input['threadId'], 'runId': input['runId']};
  return http.Response(
    [
      {'type': 'RUN_STARTED', ...ids},
      ...frames,
      {'type': 'RUN_FINISHED', ...ids, 'outcome': ?outcome},
    ].map((frame) => 'data: ${jsonEncode(frame)}\r\n\r\n').join(),
    200,
    headers: {'content-type': 'text/event-stream; charset=utf-8'},
  );
}

const navigation = [
  {
    'type': 'TOOL_CALL_START',
    'toolCallId': 'nav',
    'toolCallName': 'open_rankings',
  },
  {'type': 'TOOL_CALL_ARGS', 'toolCallId': 'nav', 'delta': '{}'},
  {'type': 'TOOL_CALL_END', 'toolCallId': 'nav'},
];
const interrupted = {
  'type': 'interrupt',
  'interrupts': [
    {'id': 'pause', 'toolCallId': 'nav', 'reason': 'client_tool'},
  ],
};

void main() {
  test('web sources survive recovery without confirming game rules', () {
    final entries = [
      for (final url in [
        'https://example.org/news',
        'https://example.org/news',
        'http://invalid.org',
        'https://user@invalid.org',
      ])
        {'url': url},
    ];
    final live = RuleConfirmation()
      ..start('general_web_search')
      ..complete(
        'general_web_search',
        jsonEncode({
          'status': 'succeeded',
          'code': 'public_web',
          'data': {'citations': entries},
        }),
      );
    final restored = RuleConfirmation()
      ..restore({
        'state': 'completed',
        'messageId': 'm',
        'webSources': entries,
      }, 'm');
    for (final value in [live, restored]) {
      expect(value.webSources.single.permalink, 'https://example.org/news');
      expect(value.required, isFalse);
      expect(value.verified, isFalse);
      expect(value.citations, isEmpty);
    }
  });
  for (final chosen in ['B', 'fake', 'empty', 'missing']) {
    test('AG-UI keeps only confirmed evidence ($chosen)', () async {
      Map<String, Object> citation(String id) => {
        'evidenceId': id,
        'sourceId': 'source-$id',
        'sourceType': 'rulebook',
        'publicationRevision': 5,
        'page': 2,
      };
      final ids = chosen == 'empty' ? <String>[] : [chosen];
      final confirmed = {
        'answerStatus': 'answered',
        'publicationRevision': 5,
        'usedEvidenceIds': ids,
        'citations': ids.map(citation).toList(),
      };
      List<Map<String, Object?>> tool(String name, String code, Map data) => [
        {'type': 'TOOL_CALL_START', 'toolCallId': name, 'toolCallName': name},
        {'type': 'TOOL_CALL_END', 'toolCallId': name},
        {
          'type': 'TOOL_CALL_RESULT',
          'toolCallId': name,
          'content': jsonEncode({
            'status': 'succeeded',
            'code': code,
            'data': data,
          }),
        },
      ];
      final client = MockClient(
        (request) async => sse(jsonDecode(request.body) as Map, [
          ...tool('search_game_rules', 'rule_evidence', {
            'citations': [citation('A'), citation('B')],
          }),
          if (chosen != 'missing')
            ...tool(
              'finalize_rule_evidence',
              'rule_evidence_finalized',
              confirmed,
            ),
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': 'ruling'},
        ]),
      );
      final agent = AgUiConversation(
        client,
        openRankings: (_) async => RankingOpenResult.unavailable,
      );
      addTearDown(agent.close);
      final events = await agent
          .stream(
            conversation: 'alice:chat',
            messageId: 'user',
            prompt: 'rules',
            language: AppLanguage.en,
            abortTrigger: null,
          )
          .toList();
      final answer = events.last.answer!;
      if (chosen == 'B') {
        expect(answer.text, 'ruling');
        expect(answer.citations.single.sourceId, 'source-B');
        final restored = RuleConfirmation()
          ..restore({
            ...confirmed,
            'state': 'completed',
            'messageId': 'user',
          }, 'user');
        expect(
          restored.citations.single.toMap(),
          answer.citations.single.toMap(),
        );
      } else {
        expect(answer.citations, isEmpty);
        expect(events.map((e) => e.delta).join(), isNot(contains('ruling')));
      }
    });
  }

  for (final scenario in ['foreign run', 'unknown call', 'replayed call']) {
    test('rejects $scenario before another navigation can run', () async {
      var actions = 0;
      var posts = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/cancel')) return http.Response('', 204);
        final input = jsonDecode(request.body) as Map;
        posts++;
        if (scenario == 'foreign run') input['runId'] = 'wrong';
        return sse(
          input,
          scenario == 'unknown call' ? [] : navigation,
          outcome: interrupted,
        );
      });
      addTearDown(client.close);
      final agent = AgUiConversation(
        client,
        openRankings: (_) async {
          actions++;
          return RankingOpenResult.opened;
        },
      );
      final events = await agent
          .stream(
            conversation: 'alice:chat',
            messageId: 'user',
            prompt: 'Open rankings',
            language: AppLanguage.en,
            abortTrigger: null,
          )
          .toList();
      expect(events.last.isFailure, isTrue);
      expect(actions, scenario == 'replayed call' ? 1 : 0);
      expect(posts, actions + 1);
    });
  }

  test(
    'a rebuilt client resumes a saved receipt without executing navigation again',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlutterSecureStorage.setMockInitialValues({});
      const storage = FlutterSecureStorage();
      final threads = <String>[];
      var navigations = 0;
      var posts = 0;
      var crashedOffline = false;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          if (crashedOffline) {
            throw http.ClientException('offline until restart');
          }
          threads.add(request.url.pathSegments.last);
          return posts == 0
              ? http.Response('{}', 404)
              : http.Response(
                  jsonEncode({
                    'state': 'waiting',
                    'messageId': 'user',
                    'interrupt': {'id': 'pause'},
                  }),
                  200,
                );
        }
        final input = jsonDecode(request.body) as Map;
        posts++;
        if (posts == 1) return sse(input, navigation, outcome: interrupted);
        if (posts == 2) {
          crashedOffline = true;
          throw http.ClientException('connection lost');
        }
        expect(input['resume'], [
          {
            'interruptId': 'pause',
            'status': 'resolved',
            'payload': {'status': 'opened'},
          },
        ]);
        return sse(input, [
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': 'Opened'},
        ]);
      });
      AgUiConversation create() => AgUiConversation(
        client,
        receiptStorage: storage,
        openRankings: (_) async {
          navigations++;
          return RankingOpenResult.opened;
        },
      );
      Future<String?> chat(AgUiConversation agent) async =>
          (await agent
                  .stream(
                    conversation: 'alice:conversation',
                    messageId: 'user',
                    prompt: 'Open rankings',
                    language: AppLanguage.en,
                    abortTrigger: null,
                  )
                  .last)
              .answer
              ?.text;
      expect(await chat(create()), isNull);
      crashedOffline = false;
      expect(await chat(create()), 'Opened');
      expect(threads.toSet(), hasLength(1));
      expect(navigations, 1);
      client.close();
    },
  );

  test('only destructive comment deletion needs a second confirmation', () {
    expect(AppWriteKind.values.where((kind) => kind.requiresConfirmation), [
      AppWriteKind.deleteComment,
    ]);
  });

  testWidgets(
    'comment deletion displays the target and waits for confirmation',
    (tester) async {
      final key = GlobalKey<NavigatorState>();
      final confirmation = AgentWriteConfirmation()
        ..resolveNavigator = () => key.currentState;
      await tester.pumpWidget(
        MaterialApp(navigatorKey: key, home: const Scaffold()),
      );

      Future<bool?> ask() => confirmation.showDeleteComment(
        gameTitle: 'Cabo',
        comment: 'Original comment',
        language: AppLanguage.en,
        abort: Completer<void>().future,
      );

      final declined = ask();
      await tester.pumpAndSettle();
      expect(find.textContaining('Cabo'), findsOneWidget);
      expect(find.text('Original comment'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await declined, isFalse);

      final accepted = ask();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(await accepted, isTrue);
    },
  );

  test('queries and opens rankings only on a correlated interrupt', () async {
    final payloads = <Map<String, dynamic>>[];
    var opens = 0;
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      payloads.add(body);
      return switch (payloads.length) {
        1 => sse(body, navigation, outcome: interrupted),
        2 => sse(body, [
          {
            'type': 'TOOL_CALL_START',
            'toolCallId': 'rank',
            'toolCallName': 'get_favorite_rankings',
          },
          {'type': 'TOOL_CALL_RESULT', 'toolCallId': 'rank'},
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': 'Cabo 第一名'},
        ]),
        _ => sse(body, [
          ...navigation,
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': '1 人收藏'},
        ]),
      };
    });
    final agent = AgUiConversation(
      client,
      openRankings: (_) async {
        opens++;
        return RankingOpenResult.opened;
      },
    );
    final first = await agent
        .stream(
          conversation: 'alice:chat',
          messageId: 'message-one',
          prompt: '打开排行榜，然后告诉我第一名',
          language: AppLanguage.zhHans,
          abortTrigger: null,
        )
        .toList();
    expect(first.last.answer?.text, 'Cabo 第一名');
    expect(opens, 1);
    expect(payloads[1]['messages'], isEmpty);
    expect(payloads[1]['runId'], isNot(payloads[0]['runId']));
    expect(payloads[1]['resume'], [
      {
        'interruptId': 'pause',
        'status': 'resolved',
        'payload': {'status': 'opened'},
      },
    ]);
    final second = await agent
        .stream(
          conversation: 'alice:chat',
          messageId: 'message-two',
          prompt: '有多少人收藏？',
          language: AppLanguage.zhHans,
          abortTrigger: null,
        )
        .toList();
    expect(second.last.answer?.text, '1 人收藏');
    expect(payloads.map((p) => p['threadId']).toSet(), hasLength(1));
    expect(opens, 1);
    client.close();
  });

  test(
    'filtered reads and navigation can compose through two interrupts',
    () async {
      final payloads = <Map<String, dynamic>>[];
      final executed = <String>[];
      http.Response pause(
        Map input,
        String name,
        String id,
        Map<String, Object?> arguments,
      ) => sse(
        input,
        [
          {'type': 'TOOL_CALL_START', 'toolCallId': id, 'toolCallName': name},
        ],
        outcome: {
          'type': 'interrupt',
          'interrupts': [
            {
              'id': 'pause-$id',
              'toolCallId': id,
              'reason': 'client_tool',
              'metadata': {
                'langgraph': {
                  'raw': {'tool': name, 'arguments': arguments},
                },
              },
            },
          ],
        },
      );
      final client = MockClient((request) async {
        final input = jsonDecode(request.body) as Map<String, dynamic>;
        payloads.add(input);
        return switch (payloads.length) {
          1 => pause(input, 'list_favorites', 'read', {'players': 4}),
          2 => pause(input, 'navigate_to_page', 'open', {'game_id': 'cabo'}),
          _ => sse(input, [
            {'type': 'TEXT_MESSAGE_CONTENT', 'delta': 'Opened Cabo.'},
          ]),
        };
      });
      addTearDown(client.close);
      final agent = AgUiConversation(
        client,
        openRankings: (_) async => RankingOpenResult.unavailable,
        bindTools: (_, _, _, _) => AgentToolDispatcher([
          AgentTool(
            name: 'list_favorites',
            validate: (args) => args['players'] == 4,
            authorize: () => true,
            execute: (args, _) async {
              executed.add('read');
              return const AgentToolResult.success(
                'data_read',
                data: {'game_id': 'cabo'},
              );
            },
          ),
          AgentTool(
            name: 'navigate_to_page',
            validate: (args) => args['game_id'] == 'cabo',
            authorize: () => true,
            execute: (args, _) async {
              executed.add('open');
              return const AgentToolResult.success('opened');
            },
          ),
        ]),
      );
      final updates = await agent
          .stream(
            conversation: 'account:chat',
            messageId: 'message',
            prompt: '从我的收藏里找一款四人桌游并打开',
            language: AppLanguage.zhHans,
            abortTrigger: null,
          )
          .toList();
      expect(executed, ['read', 'open']);
      expect(updates.last.answer?.text, 'Opened Cabo.');
      expect(payloads[1]['resume'].single['payload']['data'], {
        'game_id': 'cabo',
      });
      expect(payloads[2]['resume'].single['payload']['code'], 'opened');
      expect(payloads.map((p) => p['threadId']).toSet(), hasLength(1));
    },
  );

  test(
    'history counts retained questions and rejects stale account scope',
    () async {
      var scope = 'alice';
      ChatMessage message(String id, ChatRole role, String text) => ChatMessage(
        id: id,
        role: role,
        text: text,
        timestamp: DateTime.utc(2026),
      );
      final tools = AppQueryTools(
        catalog: () => [],
        favorites: () => [],
        rankings: () => [],
        isCurrentRun: (_) => true,
        accountScope: () => scope,
      );
      final dispatcher = AgentToolDispatcher(
        tools.bind(
          conversationId: 'chat',
          prompt: '多少个问题？',
          history: [
            message('1', ChatRole.user, 'How many players?'),
            message('2', ChatRole.assistant, 'Four.'),
            message('3', ChatRole.user, '多少个问题？'),
          ],
        ),
      );
      final stop = Completer<void>();
      final count = await dispatcher
          .prepare('get_conversation_history', 'one', {'limit': 0})
          .execute(stop.future);
      expect(count.data?['total'], 1);
      expect(count.data?['turns'], isNull);
      scope = 'bob';
      final stale = await dispatcher
          .prepare('get_conversation_history', 'two', {})
          .execute(stop.future);
      expect(stale.code, 'permission_denied');
    },
  );

  test(
    'cancellation during navigation closes paused run without resuming',
    () async {
      final stop = Completer<void>();
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path.endsWith('/cancel')) return http.Response('', 204);
        final body = jsonDecode(request.body) as Map;
        return sse(body, navigation, outcome: interrupted);
      });
      final agent = AgUiConversation(
        client,
        openRankings: (abort) async {
          stop.complete();
          await abort;
          return RankingOpenResult.unavailable;
        },
      );
      final updates = await agent
          .stream(
            conversation: 'alice:chat',
            messageId: 'message',
            prompt: '打开排行榜',
            language: AppLanguage.zhHans,
            abortTrigger: stop.future,
          )
          .toList();
      expect(updates.every((event) => !event.isDone), isTrue);
      expect(paths, ['/v1/agent', matches(r'^/v1/agent/.+/runs/.+/cancel$')]);
      client.close();
    },
  );

  testWidgets('navigation confirms the existing route after a visible frame', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final navigation = RankingNavigation()
      ..resolveNavigator = () => navigator.currentState;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Chat')),
        routes: {
          GameRankingScreen.routeName: (context) => RankingNavigation.observe(
            context,
            const Scaffold(body: Text('Rankings')),
          ),
        },
      ),
    );
    final abort = Completer<void>();
    final opened = navigation.open(abort.future);
    await tester.pumpAndSettle();
    expect(await opened, RankingOpenResult.opened);
    expect(find.text('Rankings'), findsOneWidget);
    expect(await navigation.open(abort.future), RankingOpenResult.alreadyOpen);
  });

  test(
    'AG-UI strips split-chunk citation markers, sanitizes outgoing history, and preserves confirmed citations',
    () async {
      Map<String, Object> citation(String id, int page, String section) => {
        'evidenceId': id,
        'sourceId': 'source-$id',
        'sourceType': 'rulebook',
        'publicationRevision': 2,
        'page': page,
        'section': section,
      };
      final c1 = citation('E9a1b2c3d4e01', 2, '攻击牌');
      final c2 = citation('E9a1b2c3d4e02', 2, '跳过牌');
      final c3 = citation('E9a1b2c3d4e03', 3, '叠加规则');
      final confirmed = {
        'answerStatus': 'answered',
        'publicationRevision': 2,
        'usedEvidenceIds': ['E9a1b2c3d4e01', 'E9a1b2c3d4e02', 'E9a1b2c3d4e03'],
        'citations': [c1, c2, c3],
      };
      final sentPayloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentPayloads.add(body);
        return sse(body, [
          {
            'type': 'TOOL_CALL_START',
            'toolCallId': 'call-search',
            'toolCallName': 'search_game_rules',
          },
          {
            'type': 'TOOL_CALL_RESULT',
            'toolCallId': 'call-search',
            'content': jsonEncode({
              'status': 'succeeded',
              'code': 'rule_evidence',
              'data': {
                'official_matches': [
                  {'id': 1},
                  {'id': 2},
                  {'id': 3},
                ],
                'citations': [c1, c2, c3],
              },
            }),
          },
          {
            'type': 'TOOL_CALL_START',
            'toolCallId': 'call-fin',
            'toolCallName': 'finalize_rule_evidence',
          },
          {
            'type': 'TOOL_CALL_RESULT',
            'toolCallId': 'call-fin',
            'content': jsonEncode({
              'status': 'succeeded',
              'code': 'rule_evidence_finalized',
              'data': confirmed,
            }),
          },
          // Split PUA and bracket markers across multiple deltas.
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': '攻击牌效果\uE200ci'},
          {
            'type': 'TEXT_MESSAGE_CONTENT',
            'delta': 'te\uE202E9a1b2c3d4e01\uE201',
          },
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': '：立刻结束回合 [[E9a1b2'},
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': 'c3d4e02]]，并叠加 [E01]。'},
        ]);
      });
      final agent = AgUiConversation(
        client,
        openRankings: (_) async => RankingOpenResult.unavailable,
      );
      addTearDown(agent.close);

      final events = await agent
          .stream(
            conversation: 'alice:ek',
            messageId: 'msg-2',
            prompt: '攻击牌是什么效果？',
            language: AppLanguage.zhHans,
            abortTrigger: null,
            history: [
              ChatMessage(
                id: 'msg-0',
                role: ChatRole.user,
                text: '用户提到的 [E01] 保留',
                timestamp: DateTime.utc(2026, 12, 16, 10),
              ),
              ChatMessage(
                id: 'msg-1',
                role: ChatRole.assistant,
                text: '旧回答含标记 \uE200cite\uE202E9a1b2c3d4e01\uE201 与 [[E01]]。',
                timestamp: DateTime.utc(2026, 12, 16, 10, 1),
              ),
            ],
          )
          .toList();

      // Outgoing wire history keeps user brackets verbatim and strips assistant markers.
      final wireHistory = sentPayloads.single['history'] as List;
      expect(wireHistory[0]['content'], '用户提到的 [E01] 保留');
      expect(wireHistory[1]['content'], '旧回答含标记 与。');

      // Every live delta is clean.
      for (final event in events) {
        expect(event.delta, isNot(contains('\uE200')));
        expect(event.delta, isNot(contains('E9a1b2c3d4e01')));
      }
      final answer = events.last.answer!;
      expect(answer.text, '攻击牌效果：立刻结束回合，并叠加。');
      expect(answer.source, AnswerSource.rulebook);
      expect(answer.citations, hasLength(3));

      // Tool events carry callId and verified counts.
      final toolCompleted = events
          .map((e) => e.runEvent)
          .whereType<AiRunEvent>()
          .where((e) => e.type == AiRunEventType.toolCompleted)
          .toList();
      expect(toolCompleted.map((e) => e.toolCallId), [
        'call-search',
        'call-fin',
      ]);
      expect(toolCompleted[0].status, 'succeeded');
      expect(toolCompleted[0].detail, '找到 3 条相关规则');
      expect(toolCompleted[1].status, 'succeeded');
      expect(toolCompleted[1].detail, '确认采用 3 条依据');
    },
  );

  test(
    'parseAgUiToolOutcome classifies error codes, empty hits, insufficient, and corrupted JSON safely',
    () {
      expect(
        parseAgUiToolOutcome(
          'web_search_rules',
          '{"status":"failed","code":"web_search_unverified","data":{}}',
          localized: true,
        ).status,
        'unavailable',
      );
      expect(
        parseAgUiToolOutcome(
          'search_game_rules',
          '{"status":"failed","code":"ruleset_unavailable","data":{}}',
          localized: true,
        ).status,
        'unavailable',
      );
      expect(
        parseAgUiToolOutcome(
          'finalize_rule_evidence',
          '{"status":"failed","code":"invalid_rule_evidence","data":{}}',
          localized: true,
        ).status,
        'failed',
      );
      expect(
        parseAgUiToolOutcome(
          'search_game_rules',
          '{"status":"succeeded","code":"rule_evidence","data":{"official_matches":[],"community_matches":[],"web_matches":[],"citations":[]}}',
          localized: true,
        ).status,
        'empty',
      );
      final insufficient = parseAgUiToolOutcome(
        'finalize_rule_evidence',
        '{"status":"succeeded","code":"rule_evidence_finalized","data":{"answerStatus":"insufficient","usedEvidenceIds":[],"citations":[]}}',
        localized: true,
      );
      expect(insufficient.status, 'insufficient');
      expect(insufficient.detail, '当前资料依据不足');

      final broken = parseAgUiToolOutcome(
        'search_game_rules',
        '{corrupted json',
        localized: true,
      );
      expect(broken.status, 'failed');
      expect(broken.code, 'malformed_tool_result');
      expect(broken.detail, isNot(contains('{')));

      expect(
        parseAgUiToolOutcome(
          'get_favorite_rankings',
          null,
          localized: true,
        ).status,
        'unknown',
      );
    },
  );
}
