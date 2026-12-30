import 'dart:convert';
import 'package:board_game_agent/core/theme/app_palette.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:app_client/app_client.dart';
import 'package:board_game_agent/features/activities/state/activities_provider.dart';
import 'package:board_game_agent/features/community/services/interaction_sync.dart';
import 'package:board_game_agent/features/community/state/comment_inbox.dart';
import 'package:board_game_agent/features/community/state/game_comments_provider.dart';
import 'package:board_game_agent/ui/shared/comments/comment_action_feedback.dart';
import 'package:board_game_agent/ui/shared/comments/comment_composer.dart';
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

  test(
    'CommentNoticeKind parses all 4 kinds and interactionSummary formats them',
    () {
      expect(CommentNoticeKind.parse('reply'), CommentNoticeKind.reply);
      expect(CommentNoticeKind.parse('mention'), CommentNoticeKind.mention);
      expect(CommentNoticeKind.parse('like'), CommentNoticeKind.like);
      expect(CommentNoticeKind.parse('dislike'), CommentNoticeKind.dislike);
      expect(CommentNoticeKind.parse('unknown'), CommentNoticeKind.mention);

      for (final entry in const {
        'reply': '雪 回复了你 · cabo',
        'mention': '雪 提到了你 · cabo',
        'like': '雪 赞了你的评论 · cabo',
        'dislike': '雪 给你的评论竖了中指 · cabo',
      }.entries) {
        final summary = interactionSummary([
          {
            'id': 'n-${entry.key}',
            'total': 1,
            'comment_id': cid,
            'game_slug': 'cabo',
            'kind': entry.key,
            'actor_name': '雪',
            'excerpt': '测试摘录',
            'created_at': '2026-12-29T06:00:00Z',
          },
        ]);
        expect(summary['count'], 1);
        final items = summary['items'] as List;
        expect(items.single['title'], entry.value);
      }
    },
  );

  testWidgets('search automatic player names and send only the selected span', (
    tester,
  ) async {
    Map? posted;
    final client = AppJsonClient(
      Uri.parse('https://api.test'),
      applicationId: 'board_game_agent',
      client: MockClient((req) async {
        if (req.url.path.endsWith('/players')) {
          expect(req.method, 'GET');
          expect(req.url.queryParameters['game'], 'cabo');
          if (req.url.queryParameters['q'] != '雪') {
            return http.Response('{"items":[]}', 200);
          }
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
    expect(find.text('暂无匹配的桌友'), findsOneWidget);
    final search = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, '雪');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '雪'));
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
      'parent_excerpt': '原评摘录',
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
    expect(container.read(unreadActivityCountProvider), 0);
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
            body: SizedBox(width: 390, height: 640, child: InteractionPanel()),
          ),
        ),
      ),
    );
    expect(find.text('互动消息'), findsOneWidget);
    expect(find.byTooltip('桌友发现'), findsNothing);
    expect(find.byIcon(Icons.person_search_outlined), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('原评摘录'), findsNWidgets(2));
    await tester.tap(find.text('全部已读'));
    await tester.pumpAndSettle();
    expect(ids.single, ['first']);
    await tester.tap(find.text('雪').first);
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
    expect(
      find.byKey(const ValueKey('interaction-inbox-page')),
      findsOneWidget,
    );
    expect(find.text('互动消息'), findsOneWidget);
    expect(find.byTooltip('桌友发现'), findsNothing);
    expect(find.byIcon(Icons.person_search_outlined), findsNothing);
    expect(find.text('原评摘录'), findsNWidgets(2));
    nav.pop();
    await tester.pumpAndSettle();
    await grouped;
    await tester.pumpWidget(const SizedBox.shrink());
    await controller.disconnect();
  });

  testWidgets(
    'inbox filters discussion vs reactions, supports inline vote and quick reply',
    (tester) async {
      final readIds = <List>[];
      final commands = <Map<String, dynamic>>[];
      const cidReply = 'c00000000000000000000000000000002';
      const cidOrig = 'c00000000000000000000000000000003';
      final client = AppJsonClient(
        Uri.parse('https://api.test'),
        applicationId: 'board_game_agent',
        client: MockClient((req) async {
          if (req.url.path.endsWith('/notifications/read')) {
            readIds.add(jsonDecode(req.body)['ids'] as List);
            return http.Response('{"updated":1}', 200);
          }
          if (req.url.path.endsWith('/commands')) {
            final payload = jsonDecode(req.body) as Map<String, dynamic>;
            commands.add(payload);
            return http.Response(
              jsonEncode({'id': payload['id'], 'status': 'applied'}),
              200,
            );
          }
          return http.Response('{"comments":[]}', 200);
        }),
      );
      addTearDown(client.close);
      final notices = [
        CommentNotice({
          'id': 'n-reply',
          'comment_id': cidReply,
          'game_slug': 'cabo',
          'kind': 'reply',
          'actor_name': '雪',
          'excerpt': '同意你的策略分析',
          'parent_excerpt': '我觉得前期控分很关键',
          'created_at': '2026-12-29T06:00:00Z',
          'read_at': null,
        }),
        CommentNotice({
          'id': 'n-like',
          'comment_id': cidOrig,
          'game_slug': 'cabo',
          'kind': 'like',
          'actor_name': '阿歪',
          'excerpt': '我觉得前期控分很关键',
          'parent_excerpt': '',
          'created_at': '2026-12-29T05:50:00Z',
          'read_at': null,
        }),
        CommentNotice({
          'id': 'n-dislike',
          'comment_id': cidOrig,
          'game_slug': 'cabo',
          'kind': 'dislike',
          'actor_name': '老K',
          'excerpt': '我觉得前期控分很关键',
          'parent_excerpt': '',
          'created_at': '2026-12-29T05:40:00Z',
          'read_at': null,
        }),
      ];
      final container = createTestProviderContainer(
        overrides: [
          commentInboxProvider.overrideWith((ref) => AsyncData(notices)),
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
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData(
              extensions: const [
                AppPaletteThemeExtension(PaletteRegistry.warmwoodStudy),
              ],
            ),
            home: const InteractionInboxPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('同意你的策略分析'), findsOneWidget);
      expect(find.text('阿歪'), findsOneWidget);
      expect(find.text('老K'), findsOneWidget);
      expect(find.byType(CommentMiddleFingerIcon), findsAtLeastNWidgets(2));
      // Inline quick action pills only appear on reply/mention rows.
      expect(find.text('回复'), findsOneWidget);

      // Filter to reactions only and mark filtered unread as read.
      await tester.tap(
        find.byKey(const ValueKey('interaction-filter-reaction')),
      );
      await tester.pumpAndSettle();
      expect(find.text('同意你的策略分析'), findsNothing);
      expect(find.text('阿歪'), findsOneWidget);
      expect(find.text('老K'), findsOneWidget);
      await tester.tap(find.text('全部已读'));
      await tester.pumpAndSettle();
      expect(readIds.last, ['n-like', 'n-dislike']);

      // Filter to discussion, test inline like vote and quick reply sheet.
      await tester.tap(
        find.byKey(const ValueKey('interaction-filter-discussion')),
      );
      await tester.pumpAndSettle();
      expect(find.text('同意你的策略分析'), findsOneWidget);
      expect(find.text('阿歪'), findsNothing);
      await tester.tap(find.text('赞'));
      await tester.pumpAndSettle();
      expect(
        commands.any(
          (c) =>
              c['action'] == 'vote' &&
              c['comment_id'] == cidReply &&
              c['vote'] == 1,
        ),
        isTrue,
      );

      await tester.tap(find.text('回复'));
      await tester.pumpAndSettle();
      expect(find.byType(CommentComposer), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await controller.disconnect();
    },
  );
}
