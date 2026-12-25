import 'dart:convert';
import 'package:board_game_agent/core/theme/app_palette.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:app_client/app_client.dart';
import 'package:board_game_agent/features/activities/state/activities_provider.dart';
import 'package:board_game_agent/features/community/state/comment_inbox.dart';
import 'package:board_game_agent/features/community/state/game_comments_provider.dart';
import 'package:board_game_agent/ui/shared/comments/comment_mentions.dart';
import 'package:board_game_agent/ui/shared/comments/interaction_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/riverpod_test_harness.dart';

void main() {
  const cid = 'c00000000000000000000000000000001';
  const player = {'author_id': 'a12345678', 'nickname': '雪'};
  const row = {
    'id': cid,
    'author_id': 'a12345678',
    'author': '雪',
    'game_slug': 'cabo',
    'created_at': '2026-12-17T00:00:00Z',
    'text': '远处的回复',
    'is_spoiler': true,
  };
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'mention identity follows Unicode edits and is removed on token changes',
    () {
      final c = MentionController();
      addTearDown(c.dispose);
      c.text = '  😀 @';
      c.selection = TextSelection.collapsed(offset: c.text.length);
      c.insertPlayer(player);
      expect(c.trimmed.single.start, 2);
      expect(c.text, '  😀 @雪 ');
      c.text = '前缀${c.text}';
      expect(c.trimmed.single.start, 6);
      c.text = c.text.replaceFirst('雪', '风');
      expect(c.trimmed, isEmpty);
    },
  );

  testWidgets('pick a public alias and send only its selected span', (
    tester,
  ) async {
    Map? posted;
    final client = AppJsonClient(
      Uri.parse('https://api.test'),
      applicationId: 'board_game_agent',
      client: MockClient((req) async {
        if (req.url.path.endsWith('/players')) {
          expect(req.url.queryParameters['game'], 'cabo');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'items': [player],
              }),
            ),
            200,
          );
        }
        if (req.url.path.endsWith('/commands')) {
          posted = jsonDecode(req.body) as Map;
          return http.Response(
            jsonEncode({'id': posted!['id'], 'status': 'applied'}),
            200,
          );
        }
        return http.Response('{"comments":[]}', 200);
      }),
    );
    addTearDown(client.close);
    final container = createTestProviderContainer();
    final controller = container.read(commentsControllerProvider.notifier);
    controller.bind(
      client: client,
      scope: 'test',
      userId: 'alice',
      token: () async => 'token',
      active: () => true,
      displayName: () => 'Alice',
    );
    final service = controller.service!;
    final c = MentionController();
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextField(
              controller: c,
              onChanged: (_) => c.pick(context, service, 'cabo', null, () {}),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '😀 @');
    await tester.pumpAndSettle();
    await tester.tap(find.text('雪'));
    await tester.pumpAndSettle();
    expect(c.text, '😀 @雪 ');
    await service.publish(game: 'cabo', text: c.text, mentions: c.trimmed);
    await service.synchronize();
    expect(posted!['mentions'], [
      {...player, 'start': 2},
    ]);
    expect(posted!['body'], '😀 @雪');
    await controller.disconnect();
  });

  testWidgets('inbox badges, bounded read set and private spoiler location', (
    tester,
  ) async {
    final ids = <List>[];
    final client = AppJsonClient(
      Uri.parse('https://api.test'),
      applicationId: 'board_game_agent',
      client: MockClient((req) async {
        if (req.url.path.endsWith('/notifications/read')) {
          ids.add(jsonDecode(req.body)['ids'] as List);
          return http.Response('{"updated":1}', 200);
        }
        if (req.url.path.endsWith('/locate/$cid')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({'root': row, 'replies': []})),
            200,
          );
        }
        return http.Response('{"comments":[]}', 200);
      }),
    );
    addTearDown(client.close);
    CommentNotice notice(String id, bool read) => CommentNotice({
      ...row,
      'id': id,
      'comment_id': cid,
      'actor_name': '雪',
      'kind': 'reply',
      'excerpt': '',
      'read_at': read ? '2026-12-18' : null,
    });
    final container = createTestProviderContainer(
      overrides: [
        commentInboxProvider.overrideWith(
          (ref) => AsyncData([notice('first', false), notice('past', true)]),
        ),
      ],
    );
    final controller = container.read(commentsControllerProvider.notifier);
    controller.bind(
      client: client,
      scope: 'test',
      userId: 'alice',
      token: () async => 'token',
      active: () => true,
      displayName: () => 'Alice',
    );
    expect(container.read(unreadActivityCountProvider), 1);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(
            extensions: const [
              AppPaletteThemeExtension(PaletteRegistry.warmwoodStudy),
            ],
          ),
          home: const Scaffold(
            body: SizedBox(
              width: 340,
              height: 340,
              child: InteractionPanel(system: Text('系统')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('互动提醒 (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部已读'));
    await tester.pumpAndSettle();
    expect(ids.single, ['first']);
    await tester.tap(find.text('雪 回复了你').first);
    await tester.pumpAndSettle();
    expect(find.text('包含剧透，点击查看'), findsOneWidget);
    expect(find.text('远处的回复'), findsNothing);
    expect(ids.last, ['first']);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop();
    await tester.pumpAndSettle();
    await openAndroidInteractions(nav, container, {
      'scope': 'different-account',
    });
    expect(nav.canPop(), isFalse);

    // A single Android notification carries enough context even before the
    // primary database has downloaded this particular row.
    final single = openAndroidInteractions(nav, container, {
      'scope': 'test',
      'id': 'new',
      'comment': cid,
      'game': 'cabo',
    });
    await tester.pumpAndSettle();
    expect(find.text('包含剧透，点击查看'), findsOneWidget);
    expect(ids.last, ['new']);
    nav.pop();
    await tester.pumpAndSettle();
    await single;

    final grouped = openAndroidInteractions(nav, container, {'scope': 'test'});
    await tester.pumpAndSettle();
    expect(find.text('互动提醒'), findsOneWidget);
    expect(find.text('雪 回复了你'), findsNWidgets(2));
    nav.pop();
    await tester.pumpAndSettle();
    await grouped;
    await tester.pumpWidget(const SizedBox.shrink());
    await controller.disconnect();
  });
}
