import 'dart:async';
import 'dart:convert';

import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_conversation.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_transport.dart';
import 'package:board_game_agent/ui/shared/game_ranking_screen.dart';
import 'package:board_game_agent/ui/shared/ranking_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
      AgUiTransport(client),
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
        AgUiTransport(client),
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
}
