import 'dart:async';
import 'dart:convert';

import 'package:app_client/app_client.dart';
import 'package:board_game_agent/core/theme/app_palette.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/community/models/game_comment.dart';
import 'package:board_game_agent/features/community/services/community_media_service.dart';
import 'package:board_game_agent/features/community/services/game_comments_service.dart';
import 'package:board_game_agent/ui/shared/comments/comment_action_feedback.dart';
import 'package:board_game_agent/ui/shared/comments/comment_composer.dart';
import 'package:board_game_agent/ui/shared/community/community_emoji_catalog.dart';
import 'package:board_game_agent/ui/shared/community/community_emoji_font.dart';
import 'package:board_game_agent/ui/shared/community/community_media_uploader.dart';
import 'package:board_game_agent/ui/shared/favorite_feedback.dart';
import 'package:board_game_agent/ui/shared/game_comments.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/riverpod_test_harness.dart';

// 1x1 transparent PNG bytes for deterministic zero-network image rendering.
final Uint8List kPng1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==',
);

http.Response _jsonResponse(Object data, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('CommunityMediaService', () {
    test('resolves URLs preserving Web /api/ prefix and native root', () {
      final webClient = AppJsonClient(
        Uri.parse('https://web.example.test'),
        baseUri: Uri.parse('https://web.example.test/api/'),
        applicationId: 'board_game_agent',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(webClient.close);
      final webMedia = CommunityMediaService(client: webClient);
      addTearDown(webMedia.dispose);
      expect(
        webMedia
            .resolveMediaUri(
              '/v1/apps/board_game_agent/community/media/m00000000000000000000000000000001?variant=thumb',
            )
            .toString(),
        'https://web.example.test/api/v1/apps/board_game_agent/community/media/m00000000000000000000000000000001?variant=thumb',
      );
      expect(
        webMedia.uploadUri.toString(),
        'https://web.example.test/api/v1/apps/board_game_agent/community/media',
      );

      final nativeClient = AppJsonClient(
        Uri.parse('https://nas.example.test'),
        applicationId: 'board_game_agent',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(nativeClient.close);
      final nativeMedia = CommunityMediaService(client: nativeClient);
      addTearDown(nativeMedia.dispose);
      expect(
        nativeMedia
            .resolveMediaUri(
              '/v1/apps/board_game_agent/community/media/m00000000000000000000000000000001?variant=full',
            )
            .toString(),
        'https://nas.example.test/v1/apps/board_game_agent/community/media/m00000000000000000000000000000001?variant=full',
      );
    });

    test(
      'private draft thumbnails use only the signed-in application endpoint',
      () async {
        final api = AppJsonClient(
          Uri.parse('https://api.test'),
          applicationId: 'board_game_agent',
          client: MockClient((_) async => http.Response('{}', 200)),
        );
        addTearDown(api.close);
        final media = CommunityMediaService(
          client: api,
          token: () async => 'token',
          httpClientFactory: () => MockClient((request) async {
            expect(
              request.url.toString(),
              'https://api.test/v1/apps/board_game_agent/community/media/${_UiFixture.m1}?variant=thumb',
            );
            expect(request.headers['Authorization'], 'Bearer token');
            return http.Response.bytes([1, 2], 200);
          }),
        );
        addTearDown(media.dispose);
        expect(await media.draftThumbnail(_UiFixture.m1), [1, 2]);
        await expectLater(
          media.draftThumbnail('https://other.test/'),
          throwsStateError,
        );
      },
    );

    test('enforces max 3 concurrent uploads, size cap, and retry', () async {
      var inFlight = 0;
      var peak = 0;
      final gates = <Completer<http.Response>>[];
      final jsonClient = AppJsonClient(
        Uri.parse('https://api.test'),
        applicationId: 'board_game_agent',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(jsonClient.close);
      final mediaService = CommunityMediaService(
        client: jsonClient,
        token: () async => 'token',
        maxConcurrentUploads: 3,
        httpClientFactory: () => MockClient((request) async {
          inFlight++;
          if (inFlight > peak) peak = inFlight;
          final gate = Completer<http.Response>();
          gates.add(gate);
          try {
            return await gate.future;
          } finally {
            inFlight--;
          }
        }),
      );
      addTearDown(mediaService.dispose);

      // Oversized payload fails before HTTP.
      await expectLater(
        mediaService.uploadBytes(Uint8List(10 * 1024 * 1024 + 1)),
        throwsA(isA<AppClientFailure>()),
      );

      final uploads = [
        for (var i = 0; i < 6; i++) mediaService.uploadBytes(kPng1x1),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(peak, 3);
      expect(gates, hasLength(3));
      for (var i = 0; i < 3; i++) {
        final id = 'm${(i + 1).toString().padLeft(32, '0')}';
        gates[i].complete(
          http.Response(
            jsonEncode({
              'id': id,
              'width': 100,
              'height': 100,
              'mime_type': 'image/webp',
              'thumb_url':
                  '/v1/apps/board_game_agent/community/media/$id?variant=thumb',
              'full_url':
                  '/v1/apps/board_game_agent/community/media/$id?variant=full',
            }),
            200,
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(peak, 3);
      expect(gates, hasLength(6));
      for (var i = 3; i < 6; i++) {
        final id = 'm${(i + 1).toString().padLeft(32, '0')}';
        gates[i].complete(
          http.Response(
            jsonEncode({
              'id': id,
              'width': 100,
              'height': 100,
              'mime_type': 'image/webp',
              'thumb_url':
                  '/v1/apps/board_game_agent/community/media/$id?variant=thumb',
              'full_url':
                  '/v1/apps/board_game_agent/community/media/$id?variant=full',
            }),
            200,
          ),
        );
      }
      final results = await Future.wait(uploads);
      expect(results, hasLength(6));
    });
  });

  group('GameCommentsService v2', () {
    test(
      'supports 9-photo publish, pure-photo reply, edit locking rating, mutually exclusive votes, filters and cursor pagination',
      () async {
        final sentCommands = <Map<String, dynamic>>[];
        final getQueries = <Uri>[];
        const c1 = 'c00000000000000000000000000000001';
        const c2 = 'c00000000000000000000000000000002';
        const r1 = 'c00000000000000000000000000000011';
        const r2 = 'c00000000000000000000000000000012';
        const r3 = 'c00000000000000000000000000000013';

        var invalidateCursor = true;
        var c1Text = '初始长评';
        String? c1EditedAt;
        var c1Likes = 5;
        var c1Vote = 0;

        final api = AppJsonClient(
          Uri.parse('https://api.test'),
          applicationId: 'board_game_agent',
          client: MockClient((request) async {
            if (request.method == 'POST') {
              final cmd = jsonDecode(request.body) as Map<String, dynamic>;
              sentCommands.add(cmd);
              if (cmd['action'] == 'edit' && cmd['comment_id'] == c1) {
                expect(cmd.containsKey('rating'), isFalse);
                expect(cmd.containsKey('media_ids'), isFalse);
                c1Text = cmd['body'] as String;
                c1EditedAt = '2026-12-23T12:00:00Z';
              } else if (cmd['action'] == 'vote' && cmd['comment_id'] == c1) {
                final nextVote = cmd['vote'] as int;
                c1Likes += (nextVote == 1 ? 1 : 0) - (c1Vote == 1 ? 1 : 0);
                c1Vote = nextVote;
              }
              return _jsonResponse({'id': cmd['id'], 'status': 'applied'});
            }
            getQueries.add(request.url);
            if (request.url.path.endsWith('/$c1/replies')) {
              final cursor = request.url.queryParameters['cursor'];
              if (cursor == null) {
                return _jsonResponse({
                  'root_id': c1,
                  'total_count': 3,
                  'replies': [
                    _replyRow(r1, c1, '第一条回复'),
                    _replyRow(r2, c1, '第二条回复', parentAuthor: 'Alice'),
                  ],
                  'next_cursor': 'reply-page-2',
                });
              }
              return _jsonResponse({
                'root_id': c1,
                'total_count': 3,
                'replies': [_replyRow(r3, c1, '第三条回复')],
                'next_cursor': null,
              });
            }
            final cursor = request.url.queryParameters['cursor'];
            if (cursor == 'page-2' && invalidateCursor) {
              invalidateCursor = false;
              return _jsonResponse({'detail': 'comment_page_changed'}, 409);
            }
            if (cursor == 'page-2') {
              return _jsonResponse({
                'comments': [_rootRow(c2, '第二页评论', rating: 6)],
                'total_count': 2,
                'ratings': {
                  'count': 2,
                  'average': 7.5,
                  'distribution': {'9': 1, '6': 1},
                },
                'next_cursor': null,
              });
            }
            return _jsonResponse({
              'comments': [
                _rootRow(
                  c1,
                  c1Text,
                  rating: 9,
                  editedAt: c1EditedAt,
                  likes: c1Likes,
                  myVote: c1Vote,
                  replyCount: 3,
                  previewReplies: [
                    _replyRow(r1, c1, '第一条回复'),
                    _replyRow(r2, c1, '第二条回复', parentAuthor: 'Alice'),
                  ],
                ),
              ],
              'total_count': 2,
              'ratings': {
                'count': 2,
                'average': 7.5,
                'distribution': {'9': 1, '6': 1},
              },
              'next_cursor': 'page-2',
            });
          }),
        );
        addTearDown(api.close);

        final service = GameCommentsService(
          client: api,
          scope: 'alice',
          uid: 'alice',
          token: () async => 'token',
          isActive: () => true,
          displayName: () => 'Alice',
        );
        addTearDown(service.dispose);
        service.watchGame('puerto-rico');
        await service.synchronize();

        expect(service.ratingsFor('puerto-rico').average, 7.5);
        expect(service.hasMoreFor('puerto-rico'), isTrue);
        await service.loadMore('puerto-rico');
        expect(invalidateCursor, isFalse);
        expect(service.error, isNull);
        expect(service.feedComments('puerto-rico').map((c) => c.id), [c1, c2]);
        expect(service.hasMoreFor('puerto-rico'), isFalse);

        // Edit text only (rating locked).
        final first = service.feedComments('puerto-rico').first;
        await service.edit(comment: first, text: '修改后的长评', isSpoiler: true);
        expect(
          service.feedComments('puerto-rico').first.operation.text,
          '修改后的长评',
        );
        expect(
          service.feedComments('puerto-rico').first.operation.isEdited,
          isTrue,
        );

        // Vote mutual exclusion: like -> dislike -> clear.
        await service.toggleLike(service.feedComments('puerto-rico').first);
        expect(service.feedComments('puerto-rico').first.likes, 6);
        expect(
          service.feedComments('puerto-rico').first.myVote,
          CommentVote.like,
        );
        await service.toggleDislike(service.feedComments('puerto-rico').first);
        expect(service.feedComments('puerto-rico').first.likes, 5);
        expect(
          service.feedComments('puerto-rico').first.myVote,
          CommentVote.dislike,
        );
        await service.toggleDislike(service.feedComments('puerto-rico').first);
        expect(
          service.feedComments('puerto-rico').first.myVote,
          CommentVote.none,
        );

        // Lazy nested replies pagination.
        await service.loadReplies('puerto-rico', c1);
        expect(service.repliesFor('puerto-rico', c1).map((r) => r.id), [
          r1,
          r2,
        ]);
        expect(service.replyThreadFor(c1).hasMore, isTrue);
        await service.loadReplies('puerto-rico', c1, more: true);
        expect(service.repliesFor('puerto-rico', c1).map((r) => r.id), [
          r1,
          r2,
          r3,
        ]);
        expect(service.replyThreadFor(c1).hasMore, isFalse);

        await service.synchronize();
        expect(service.feedComments('puerto-rico').map((c) => c.id), [c1, c2]);
        expect(service.replyThreadFor(c1).replies.map((r) => r.id), [
          r1,
          r2,
          r3,
        ]);

        // 9 photos root publish + pure-photo reply.
        final ninePhotos = [
          for (var i = 0; i < 9; i++)
            CommentMedia(
              id: 'm${(i + 1).toString().padLeft(32, '0')}',
              width: 800,
              height: 600,
              thumbUrl:
                  '/v1/apps/board_game_agent/community/media/m${(i + 1).toString().padLeft(32, '0')}?variant=thumb',
              fullUrl:
                  '/v1/apps/board_game_agent/community/media/m${(i + 1).toString().padLeft(32, '0')}?variant=full',
            ),
        ];
        await service.publish(
          game: 'puerto-rico',
          text: '',
          rating: 10,
          media: ninePhotos,
          isSpoiler: true,
        );
        await service.publish(
          game: 'puerto-rico',
          text: '',
          parent: c1,
          media: [ninePhotos.first],
        );
        await service.synchronize();
        final photoPub = sentCommands.firstWhere(
          (c) => c['action'] == 'publish' && c['parent_id'] == null,
        );
        expect((photoPub['media_ids'] as List), hasLength(9));
        expect(photoPub['is_spoiler'], isTrue);

        // Server filter query parameters (root feed query, before gentle reply refresh).
        await service.setQuery(
          'puerto-rico',
          const CommentQuery(
            sort: CommentSort.latest,
            filter: CommentFilter.photos,
          ),
        );
        final rootFeedQuery = getQueries.lastWhere(
          (uri) => uri.path.endsWith('/puerto-rico'),
        );
        expect(rootFeedQuery.queryParameters['sort'], 'latest');
        expect(rootFeedQuery.queryParameters['filter'], 'photos');
        // Photos filter excludes text-only comments (c1 has no media) while keeping
        // filter-independent own-root knowledge intact.
        expect(service.feedComments('puerto-rico'), isEmpty);
        expect(service.hasOwnRootComment('puerto-rico'), isTrue);
      },
    );

    test(
      'filters and sorts locally as fallback if connected to a pre-v2 server response',
      () async {
        final api = AppJsonClient(
          Uri.parse('https://api.test'),
          applicationId: 'board_game_agent',
          client: MockClient((request) async {
            // Simulate an older v1 server that ignores sort/filter and omits total_count.
            return _jsonResponse({
              'comments': [
                {
                  ..._rootRow(
                    'c00000000000000000000000000000021',
                    '老热评',
                    rating: 9,
                    likes: 20,
                  ),
                  'created_at': '2026-12-20T10:00:00Z',
                },
                {
                  ..._rootRow(
                    'c00000000000000000000000000000022',
                    '新吐槽带图',
                    authorId: 'bob',
                    author: 'Bob',
                    rating: 5,
                    likes: 1,
                    media: [
                      {
                        'id': 'm00000000000000000000000000000022',
                        'width': 800,
                        'height': 600,
                        'thumb_url':
                            '/v1/apps/board_game_agent/community/media/m00000000000000000000000000000022?variant=thumb',
                        'full_url':
                            '/v1/apps/board_game_agent/community/media/m00000000000000000000000000000022?variant=full',
                      },
                    ],
                  ),
                  'created_at': '2026-12-23T10:00:00Z',
                },
              ],
              'next_cursor': null,
            });
          }),
        );
        addTearDown(api.close);

        final service = GameCommentsService(
          client: api,
          scope: 'alice',
          uid: 'alice',
          token: () async => 'token',
          isActive: () => true,
          displayName: () => 'Alice',
        );
        addTearDown(service.dispose);
        service.watchGame('puerto-rico');
        await service.synchronize();

        // Default hot puts 20-like comment first.
        expect(service.feedComments('puerto-rico').map((c) => c.id), [
          'c00000000000000000000000000000021',
          'c00000000000000000000000000000022',
        ]);
        expect(service.hasOwnRootComment('puerto-rico'), isTrue);

        // Latest puts newer comment first.
        await service.setQuery(
          'puerto-rico',
          const CommentQuery(sort: CommentSort.latest),
        );
        expect(service.feedComments('puerto-rico').map((c) => c.id), [
          'c00000000000000000000000000000022',
          'c00000000000000000000000000000021',
        ]);

        // Photos filter keeps only the photo comment, while still remembering Alice commented.
        await service.setQuery(
          'puerto-rico',
          const CommentQuery(filter: CommentFilter.photos),
        );
        expect(service.feedComments('puerto-rico').map((c) => c.id), [
          'c00000000000000000000000000000022',
        ]);
        expect(service.hasOwnRootComment('puerto-rico'), isTrue);

        // High 8+ filter keeps only rating >= 8.
        await service.setQuery(
          'puerto-rico',
          const CommentQuery(filter: CommentFilter.high),
        );
        expect(service.feedComments('puerto-rico').map((c) => c.id), [
          'c00000000000000000000000000000021',
        ]);

        // Low filter keeps only rating <= 6.
        await service.setQuery(
          'puerto-rico',
          const CommentQuery(filter: CommentFilter.low),
        );
        expect(service.feedComments('puerto-rico').map((c) => c.id), [
          'c00000000000000000000000000000022',
        ]);
      },
    );
  });

  group('GameCommentsPanel & GameCommentsPage UI', () {
    for (final palette in [
      PaletteRegistry.warmwoodStudy,
      PaletteRegistry.spatialCinema,
    ]) {
      testWidgets(
        'desktop flow: rating bucket, filter, 9-photo composer, inline edit, dislike, spoiler, lightbox, in-place reply (${palette.nameEn})',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final fixture = _UiFixture();
          addTearDown(fixture.dispose);

          await tester.pumpWidget(
            wrapWithTestProviderScope(
              child: MaterialApp(
                theme: ThemeData(
                  extensions: [AppPaletteThemeExtension(palette)],
                ),
                home: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: GameCommentsPanel(
                      gameSlug: 'puerto-rico',
                      gameTitle: '波多黎各',
                      service: fixture.service,
                      imagePicker: (remaining) async => [
                        PickedCommunityImage(name: 'board.png', bytes: kPng1x1),
                      ],
                      thumbBuilder: (_, media) => Image.memory(
                        kPng1x1,
                        fit: BoxFit.cover,
                        key: ValueKey('thumb-${media.id}'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await _settle(tester);

          // 1. Apple rating summary renders average & interactive bar.
          expect(
            find.byKey(const ValueKey('rating-summary-header')),
            findsOneWidget,
          );
          expect(find.text('9.1'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('rating-bar-9–10 分')));
          await _settle(tester);
          expect(fixture.lastQueryUri?.queryParameters['rating_min'], '9');
          expect(fixture.lastQueryUri?.queryParameters['rating_max'], '10');
          await tester.tap(find.byKey(const ValueKey('rating-bucket-clear')));
          await _settle(tester);

          // 2. Spoiler comment hides content until tapped.
          expect(find.text('含策略剧透 · 点击查看内容'), findsOneWidget);
          expect(find.text('终局定式剧透正文'), findsNothing);
          final spoilerBtn = find.byKey(
            const ValueKey('comment-spoiler-${_UiFixture.c2}'),
          );
          await tester.ensureVisible(spoilerBtn);
          await tester.tap(spoilerBtn);
          await _settle(tester);
          expect(find.text('终局定式剧透正文'), findsOneWidget);

          // 3. Author-only ⋯ menu -> inline edit without rating modification.
          final menuBtn = find.byKey(
            const ValueKey('comment-menu-${_UiFixture.c1}'),
          );
          await tester.ensureVisible(menuBtn);
          await tester.tap(menuBtn);
          await _settle(tester);
          await tester.tap(find.text('编辑正文'));
          await _settle(tester);
          expect(find.textContaining('评分与配图已锁定'), findsOneWidget);
          final editInput = find.byKey(
            const ValueKey('comment-edit-input-${_UiFixture.c1}'),
          );
          await tester.ensureVisible(editInput);
          await tester.enterText(editInput, '已原地修改的正文内容');
          final editSave = find.byKey(
            const ValueKey('comment-edit-save-${_UiFixture.c1}'),
          );
          await tester.ensureVisible(editSave);
          await tester.tap(editSave);
          await _settle(tester);
          expect(find.text('已原地修改的正文内容'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('comment-edited-${_UiFixture.c1}')),
            findsOneWidget,
          );

          // 4. Like / Dislike mutual exclusion (dislike shows no public count).
          final dislikeBtn = find.byKey(
            const ValueKey('comment-dislike-${_UiFixture.c1}'),
          );
          await tester.ensureVisible(dislikeBtn);
          await tester.tap(dislikeBtn);
          await _settle(tester);
          expect(fixture.sentCommands.last['action'], 'vote');
          expect(fixture.sentCommands.last['vote'], -1);

          // 5. Tap photo thumbnail opens lightbox; Esc closes cleanly.
          final photoTile = find.byKey(
            const ValueKey('community-media-tile-${_UiFixture.m1}'),
          );
          await tester.ensureVisible(photoTile);
          await tester.tap(photoTile);
          await _settle(tester);
          expect(
            find.byKey(const ValueKey('community-photo-lightbox')),
            findsOneWidget,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await _settle(tester);
          expect(
            find.byKey(const ValueKey('community-photo-lightbox')),
            findsNothing,
          );

          // 6. In-place expand replies + inline reply bar with photo.
          final expandBtn = find.byKey(
            const ValueKey('expand-replies-${_UiFixture.c1}'),
          );
          await tester.ensureVisible(expandBtn);
          await tester.tap(expandBtn);
          await _settle(tester);
          expect(find.textContaining('第三条楼中楼回复'), findsOneWidget);

          final replyBtn = find.byKey(
            const ValueKey('comment-reply-${_UiFixture.c1}'),
          );
          await tester.ensureVisible(replyBtn);
          await tester.tap(replyBtn);
          await _settle(tester);
          await tester.enterText(
            find.byKey(const ValueKey('inline-reply-input-${_UiFixture.c1}')),
            '带图楼中楼回复',
          );
          await tester.tap(
            find.byKey(const ValueKey('inline-reply-photo-${_UiFixture.c1}')),
          );
          await _settle(tester);
          final draft = await fixture.service.readDraft(
            'puerto-rico',
            _UiFixture.c1,
          );
          expect(draft?['text'], '带图楼中楼回复');
          expect(draft?['media'], hasLength(1));
          await tester.tap(
            find.byKey(const ValueKey('inline-reply-send-${_UiFixture.c1}')),
          );
          await _settle(tester);
          final replyPub = fixture.sentCommands.lastWhere(
            (c) => c['action'] == 'publish' && c['parent_id'] == _UiFixture.c1,
          );
          expect(replyPub['body'], '带图楼中楼回复');
          expect((replyPub['media_ids'] as List), hasLength(1));

          // 7. Because Alice already commented (c1), the root composer is completely hidden
          // (no redundant "already commented" banner).
          expect(find.byKey(const ValueKey('comment-input')), findsNothing);
          expect(
            find.byKey(const ValueKey('comment-already-posted-bar')),
            findsNothing,
          );

          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }

    testWidgets(
      'desktop composer uploads photo, opens emoji drawer, publishes, and hides once posted',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fixture = _UiFixture(currentUid: 'charlie');
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: ThemeData(
                extensions: const [
                  AppPaletteThemeExtension(PaletteRegistry.warmwoodStudy),
                ],
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: fixture.service,
                    imagePicker: (remaining) async => [
                      PickedCommunityImage(name: 'board.png', bytes: kPng1x1),
                    ],
                    thumbBuilder: (_, media) => Image.memory(
                      kPng1x1,
                      fit: BoxFit.cover,
                      key: ValueKey('thumb-${media.id}'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // Starts collapsed (Bilibili idle state: toolbar hidden until focused).
        expect(find.byKey(const ValueKey('comment-photo-pick')), findsNothing);
        expect(find.byKey(const ValueKey('comment-send')), findsNothing);

        // Tapping input smoothly expands inline toolbar without any empty photo brick.
        await tester.tap(find.byKey(const ValueKey('comment-input')));
        await _settle(tester);

        final pickBtn = find.byKey(const ValueKey('comment-photo-pick'));
        expect(pickBtn, findsOneWidget);
        await tester.ensureVisible(pickBtn);
        await tester.tap(pickBtn);
        await _settle(tester);
        await tester.tap(find.byKey(const ValueKey('comment-emoji-toggle')));
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('community-emoji-picker')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('comment-send')));
        await _settle(tester);
        final purePhotoPub = fixture.sentCommands.last;
        expect(purePhotoPub['action'], 'publish');
        expect((purePhotoPub['media_ids'] as List), hasLength(1));

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'half-screen desktop (660px) uses inline two-stage composer instead of mobile modal sheet',
      (tester) async {
        tester.view.physicalSize = const Size(660, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fixture = _UiFixture(currentUid: 'charlie');
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: ThemeData(
                extensions: const [
                  AppPaletteThemeExtension(PaletteRegistry.warmwoodStudy),
                ],
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: fixture.service,
                    thumbBuilder: (_, media) => Image.memory(kPng1x1),
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        expect(find.byKey(const ValueKey('comment-input')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('mobile-inline-comment-trigger')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'mobile GameCommentsPage sticky bar opens ultra-light dock at 390px and 200% text scale with reduced motion',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fixture = _UiFixture(currentUid: 'charlie');
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: ThemeData(
                extensions: const [
                  AppPaletteThemeExtension(PaletteRegistry.warmwoodStudy),
                ],
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: GameCommentsPage(
                gameSlug: 'puerto-rico',
                gameTitle: '波多黎各',
                service: fixture.service,
                thumbBuilder: (_, media) => Image.memory(kPng1x1),
              ),
            ),
          ),
        );
        await _settle(tester);

        final stickyTrigger = find.byKey(
          const ValueKey('mobile-comment-sticky-trigger'),
        );
        expect(stickyTrigger, findsOneWidget);
        await tester.tap(stickyTrigger);
        await _settle(tester);
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byKey(const ValueKey('comment-input')), findsOneWidget);
        expect(find.byKey(const ValueKey('comment-send')), findsOneWidget);
        // No heavy form header or giant warning text in the v4 mobile dock.
        expect(find.text('点击星星评分（发布后不可修改）'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'visual parity regressions: coral liked icon, zero empty photo brick in mobile dock, and Smileys initial emoji tab',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fixture = _UiFixture(currentUid: 'charlie');
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: ThemeData(
                extensions: const [
                  AppPaletteThemeExtension(PaletteRegistry.warmwoodStudy),
                ],
              ),
              home: GameCommentsPage(
                gameSlug: 'puerto-rico',
                gameTitle: '波多黎各',
                service: fixture.service,
                thumbBuilder: (_, media) => Image.memory(kPng1x1),
              ),
            ),
          ),
        );
        await _settle(tester);

        // 1. Like c1 and verify active FavoriteFeedbackIcon receives primary coral color (never black/null).
        await tester.tap(
          find.byKey(const ValueKey('comment-like-${_UiFixture.c1}')),
        );
        await _settle(tester);
        final likeIcon = tester.widget<FavoriteFeedbackIcon>(
          find.descendant(
            of: find.byKey(const ValueKey('comment-like-${_UiFixture.c1}')),
            matching: find.byType(FavoriteFeedbackIcon),
          ),
        );
        expect(likeIcon.selected, isTrue);
        expect(likeIcon.color, PaletteRegistry.warmwoodStudy.primary);

        // 2. Open ultra-light Mobile dock at 390px: no modal title header, no empty photo tile.
        await tester.tap(
          find.byKey(const ValueKey('mobile-comment-sticky-trigger')),
        );
        await _settle(tester);
        expect(find.text('写评论'), findsNothing);
        expect(
          find.byKey(const ValueKey('comment-photo-pick')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('comment-send')), findsOneWidget);

        // 3. Open curated emoji picker and verify default tab is Smileys (表情) with all categories.
        await tester.tap(find.byKey(const ValueKey('comment-emoji-toggle')));
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('community-emoji-grid-smileys')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('emoji-tab-recent')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('emoji-tab-boardgames')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'failed publish stays mounted mid-flight, shows no ghost row, reverts straight to draft with alert dialog, and never shows 重试发送',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final attempts = <String>[];
        var failCommand = true;
        Completer<http.Response>? inFlightPost;
        final client = AppJsonClient(
          Uri.parse('https://api.test'),
          applicationId: 'board_game_agent',
          client: MockClient((request) async {
            if (request.method == 'POST') attempts.add(request.body);
            if (request.method == 'POST' && failCommand) {
              inFlightPost = Completer<http.Response>();
              return inFlightPost!.future;
            }
            if (request.method == 'POST') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              return _jsonResponse({'id': body['id'], 'status': 'applied'});
            }
            return _jsonResponse({
              'comments': const [],
              'next_cursor': null,
              'total_count': 0,
              'my_root_comment_id': null,
              'ratings': {
                'count': 0,
                'average': null,
                'distribution': {for (var i = 1; i <= 10; i++) '$i': 0},
              },
            });
          }),
        );
        final service = GameCommentsService(
          client: client,
          scope: 'shane',
          uid: 'shane',
          isActive: () => true,
          displayName: () => 'Shane',
          token: () async => 'tok',
        );
        addTearDown(() {
          service.dispose();
          client.close();
        });

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: ThemeData(
                extensions: const [
                  AppPaletteThemeExtension(PaletteRegistry.warmwoodStudy),
                ],
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: service,
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // Expand composer, type content, and tap 发布 while POST stays in-flight across frames.
        await tester.tap(find.byKey(const ValueKey('comment-input')));
        await _settle(tester);
        await tester.enterText(
          find.byKey(const ValueKey('comment-input')),
          'dde的最爱😁',
        );
        await _settle(tester);
        await tester.tap(find.byKey(const ValueKey('comment-send')));
        await _settle(tester);

        // Mid-flight check: composer MUST stay mounted & NO ghost comment appears in feed!
        expect(find.byKey(const ValueKey('comment-input')), findsOneWidget);
        expect(find.text('Shane'), findsNothing);
        expect(inFlightPost, isNotNull);

        // Now resolve POST with 503 failure.
        inFlightPost!.complete(
          _jsonResponse({'detail': 'service_unavailable'}, 503),
        );
        await _settle(tester);

        // 1. Non-blocking auto-dismissing top toast notifies user (no blocking AlertDialog!).
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.byKey(const ValueKey('app-failure-notice')),
          findsOneWidget,
        );
        expect(find.textContaining('内容已退回草稿'), findsOneWidget);

        // 2. Zero top retry banner, zero ghost row in the feed, zero 待重试, zero 重试发送.
        expect(find.textContaining('本机内容已保留'), findsNothing);
        expect(find.text('待重试'), findsNothing);
        expect(find.text('重试发送'), findsNothing);
        expect(find.text('Shane'), findsNothing);
        expect(service.pending, isFalse);
        expect(service.error, isNull);

        // 3. Composer remains immediately interactive (no modal dismissal needed!) with intact draft.
        final input = find.byKey(const ValueKey('comment-input'));
        expect(input, findsOneWidget);
        expect(find.text('发布'), findsOneWidget);
        expect(tester.widget<TextField>(input).enabled, isTrue);
        expect(tester.widget<TextField>(input).controller!.text, 'dde的最爱😁');
        final savedDraft = await tester.runAsync(
          () => service.readDraft('puerto-rico', null),
        );
        expect(savedDraft?['text'], 'dde的最爱😁');
        expect(savedDraft?['enqueued'], isFalse);
        expect(savedDraft?['id'], jsonDecode(attempts.single)['id']);

        // 4. Retrying send after recovery succeeds cleanly; verify notice auto-dismisses.
        failCommand = false;
        await tester.tap(find.byKey(const ValueKey('comment-send')));
        await _settle(tester);
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const ValueKey('app-failure-notice')), findsNothing);
        expect(attempts, [attempts.first, attempts.first]);
        expect(await service.readDraft('puerto-rico', null), isNull);
        expect(service.pending, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'filter bar keeps only 热门/最新 on one row at 390px, popup menu uses AppTheme, and own reply stays compact with top-aligned ⋯',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Verify AppTheme defines popupMenuTheme for both skins.
        for (final palette in [
          PaletteRegistry.warmwoodStudy,
          PaletteRegistry.spatialCinema,
        ]) {
          final popupTheme = AppTheme.buildTheme(palette).popupMenuTheme;
          expect(popupTheme.color, palette.surface);
          expect(popupTheme.surfaceTintColor, Colors.transparent);
          expect(popupTheme.shape, isA<RoundedRectangleBorder>());
        }

        // Bob is the author of preview reply r1 -> triggers own-reply ⋯ menu.
        final fixture = _UiFixture(currentUid: 'bob');
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: AppTheme.buildTheme(PaletteRegistry.warmwoodStudy),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: fixture.service,
                    thumbBuilder: (_, media) => Image.memory(kPng1x1),
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // 1. Only 热门 and 最新 remain (other 3 pills removed) and fit on one row with 评论 count.
        expect(find.text('热门'), findsOneWidget);
        expect(find.text('最新'), findsOneWidget);
        expect(find.text('只看带图'), findsNothing);
        expect(find.text('高分 8+'), findsNothing);
        expect(find.text('冷静吐槽'), findsNothing);
        final hotY = tester.getCenter(find.text('热门')).dy;
        final latestY = tester.getCenter(find.text('最新')).dy;
        final countY = tester.getCenter(find.text('评论 2')).dy;
        expect((hotY - latestY).abs(), lessThanOrEqualTo(4));
        expect((hotY - countY).abs(), lessThanOrEqualTo(6));

        // 2. Own reply ⋯ aligns flush with the top reply line (no 48px vertical blowout).
        final replyMenu = find.byKey(
          const ValueKey('comment-menu-${_UiFixture.r1}'),
        );
        await tester.ensureVisible(replyMenu);
        await _settle(tester);
        final replyTileTop = tester
            .getTopLeft(find.byKey(const ValueKey('comment-${_UiFixture.r1}')))
            .dy;
        final menuTop = tester.getTopLeft(replyMenu).dy;
        expect((menuTop - replyTileTop).abs(), lessThanOrEqualTo(6));
        final replyHeight = tester
            .getSize(find.byKey(const ValueKey('comment-${_UiFixture.r1}')))
            .height;
        expect(replyHeight, lessThan(72));

        // 3. Tapping ⋯ opens themed popup menu cleanly.
        await tester.tap(replyMenu);
        await _settle(tester);
        expect(find.text('编辑正文'), findsOneWidget);
        expect(find.text('删除回复'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'mobile dock auto-focuses keyboard, shows Xiaohongshu quick emoji strip, borderless minimalist icons, and expandable rating bar',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fixture = _UiFixture(currentUid: 'charlie');
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: AppTheme.buildTheme(PaletteRegistry.warmwoodStudy),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: fixture.service,
                    thumbBuilder: (_, media) => Image.memory(kPng1x1),
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // 1. Open mobile composer sheet from inline trigger.
        await tester.tap(
          find.byKey(const ValueKey('mobile-inline-comment-trigger')),
        );
        await _settle(tester);

        // 2. Input is immediately enabled & focused (auto-opens soft keyboard).
        final inputFinder = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byKey(const ValueKey('comment-input')),
        );
        expect(inputFinder, findsOneWidget);
        final inputWidget = tester.widget<TextField>(inputFinder);
        expect(inputWidget.enabled, isTrue);
        expect(inputWidget.readOnly, isFalse);
        expect(inputWidget.focusNode?.hasFocus, isTrue);

        // 3. Borderless minimalist icons (no Checkbox chrome) + visible quick emoji row.
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Checkbox),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(CommentMinimalIcon),
          ),
          findsNWidgets(4),
        );
        expect(
          find.byKey(const ValueKey('comment-quick-emoji-bar')),
          findsOneWidget,
        );

        // 4. Tapping a quick emoji inserts at cursor while keeping keyboard focus active.
        await tester.tap(find.byKey(const ValueKey('quick-emoji-🔥')));
        await _settle(tester);
        expect(inputWidget.controller!.text, '🔥');
        expect(inputWidget.focusNode?.hasFocus, isTrue);

        // 5. Tapping rating icon expands borderless 5-star strip without overflowing.
        expect(
          find.byKey(const ValueKey('comment-mobile-rating-strip')),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('comment-rating-toggle')));
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('comment-mobile-rating-strip')),
          findsOneWidget,
        );

        // 6. Tapping emoji icon swaps quick row for full picker & shows keyboard icon; tapping again restores focus & quick row.
        await tester.tap(find.byKey(const ValueKey('comment-emoji-toggle')));
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('community-emoji-picker')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('comment-quick-emoji-bar')),
          findsNothing,
        );
        final toggleIcon = tester.widget<CommentMinimalIcon>(
          find.descendant(
            of: find.byKey(const ValueKey('comment-emoji-toggle')),
            matching: find.byType(CommentMinimalIcon),
          ),
        );
        expect(toggleIcon.kind, CommentMinimalIconKind.keyboard);

        await tester.tap(find.byKey(const ValueKey('comment-emoji-toggle')));
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('community-emoji-picker')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('comment-quick-emoji-bar')),
          findsOneWidget,
        );
        expect(inputWidget.focusNode?.hasFocus, isTrue);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'vote and publish actions spin in-place without top LinearProgressIndicator and apply success feedback only after confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Completer<void>? inFlightGate;
        var c1Likes = 12;
        var c1Vote = 0;
        var r1Likes = 2;
        var r1Vote = 0;

        final client = AppJsonClient(
          Uri.parse('https://api.test'),
          applicationId: 'board_game_agent',
          client: MockClient((request) async {
            if (request.method == 'POST') {
              final cmd = jsonDecode(request.body) as Map<String, dynamic>;
              final gate = Completer<void>();
              inFlightGate = gate;
              await gate.future;
              if (cmd['action'] == 'vote') {
                final next = cmd['vote'] as int;
                if (cmd['comment_id'] == _UiFixture.c1) {
                  c1Likes += (next == 1 ? 1 : 0) - (c1Vote == 1 ? 1 : 0);
                  c1Vote = next;
                } else if (cmd['comment_id'] == _UiFixture.r1) {
                  r1Likes += (next == 1 ? 1 : 0) - (r1Vote == 1 ? 1 : 0);
                  r1Vote = next;
                }
              }
              return _jsonResponse({'id': cmd['id'], 'status': 'applied'});
            }
            return _jsonResponse({
              'comments': [
                _rootRow(
                  _UiFixture.c1,
                  '经典老德式',
                  rating: 9,
                  likes: c1Likes,
                  myVote: c1Vote,
                  replyCount: 1,
                  previewReplies: [
                    {
                      ..._replyRow(_UiFixture.r1, _UiFixture.c1, '同意！'),
                      'likes': r1Likes,
                      'my_vote': r1Vote,
                      'liked_by_me': r1Vote == 1,
                    },
                  ],
                ),
              ],
              'total_count': 1,
              'ratings': {
                'count': 1,
                'average': 9.0,
                'distribution': {'9': 1},
              },
              'next_cursor': null,
            });
          }),
        );
        final service = GameCommentsService(
          client: client,
          scope: 'charlie',
          uid: 'charlie',
          isActive: () => true,
          displayName: () => 'Charlie',
          token: () async => 'tok',
        );
        addTearDown(() {
          service.dispose();
          client.close();
        });

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: AppTheme.buildTheme(PaletteRegistry.warmwoodStudy),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: service,
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // 1. Tap root Like -> spins inside Like button, ZERO top LinearProgressIndicator, no premature like.
        final rootLike = find.byKey(
          const ValueKey('comment-like-${_UiFixture.c1}'),
        );
        await tester.tap(rootLike);
        await _settle(tester);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          find.descendant(
            of: rootLike,
            matching: find.byType(CommentInlineSpinner),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FavoriteFeedbackIcon>(
                find.descendant(
                  of: rootLike,
                  matching: find.byType(FavoriteFeedbackIcon),
                ),
              )
              .selected,
          isFalse,
        );
        expect(
          tester
              .widget<CommentRotatingRefreshIcon>(
                find.descendant(
                  of: find.byKey(const ValueKey('comment-refresh-button')),
                  matching: find.byType(CommentRotatingRefreshIcon),
                ),
              )
              .loading,
          isFalse,
        );

        // Confirm root Like -> spinner clears and FavoriteFeedbackIcon activates with burst.
        inFlightGate!.complete();
        await _settle(tester);
        expect(
          find.descendant(
            of: rootLike,
            matching: find.byType(CommentInlineSpinner),
          ),
          findsNothing,
        );
        expect(
          tester
              .widget<FavoriteFeedbackIcon>(
                find.descendant(
                  of: rootLike,
                  matching: find.byType(FavoriteFeedbackIcon),
                ),
              )
              .selected,
          isTrue,
        );

        // 2. Tap nested reply Like -> same in-place spinner, ZERO top LinearProgressIndicator.
        final replyLike = find.byKey(
          const ValueKey('comment-like-${_UiFixture.r1}'),
        );
        await tester.ensureVisible(replyLike);
        await tester.tap(replyLike);
        await _settle(tester);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          find.descendant(
            of: replyLike,
            matching: find.byType(CommentInlineSpinner),
          ),
          findsOneWidget,
        );
        inFlightGate!.complete();
        await _settle(tester);
        expect(
          find.descendant(
            of: replyLike,
            matching: find.byType(CommentInlineSpinner),
          ),
          findsNothing,
        );
        expect(
          tester
              .widget<FavoriteFeedbackIcon>(
                find.descendant(
                  of: replyLike,
                  matching: find.byType(FavoriteFeedbackIcon),
                ),
              )
              .selected,
          isTrue,
        );

        // 3. Mobile publish -> spins inside 发布 pill (no LinearProgressIndicator) -> brief ✓ -> closes sheet.
        await tester.tap(
          find.byKey(const ValueKey('mobile-inline-comment-trigger')),
        );
        await _settle(tester);
        await tester.enterText(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byKey(const ValueKey('comment-input')),
          ),
          '很丝滑的按钮反馈！',
        );
        await _settle(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byKey(const ValueKey('comment-send')),
          ),
        );
        await _settle(tester);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          find.byKey(const ValueKey('comment-submit-loading')),
          findsOneWidget,
        );
        inFlightGate!.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.byKey(const ValueKey('comment-submit-success')),
          findsOneWidget,
        );
        await _settle(tester);
        expect(find.byType(BottomSheet), findsNothing);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'Web emoji font loader shows circle skeleton while downloading, fades to curated grid on ready, and supports retry on failure',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        addTearDown(CommunityEmojiFontLoader.debugResetForTesting);

        var attempts = 0;
        var shouldFail = true;
        Completer<Uint8List>? gate;
        CommunityEmojiFontLoader.debugConfigureForTesting(
          initialState: CommunityEmojiFontState.idle,
          fetcher: () async {
            attempts++;
            if (shouldFail) {
              throw StateError('offline');
            }
            gate = Completer<Uint8List>();
            return gate!.future;
          },
          registrar: (_) async {},
        );

        final fixture = _UiFixture(currentUid: 'charlie');
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: AppTheme.buildTheme(PaletteRegistry.warmwoodStudy),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: fixture.service,
                    thumbBuilder: (_, media) => Image.memory(kPng1x1),
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // First pre-warm failed -> open dock -> quick row stays skeleton (zero tofu) and picker shows retry.
        expect(attempts, greaterThanOrEqualTo(1));
        await tester.tap(
          find.byKey(const ValueKey('mobile-inline-comment-trigger')),
        );
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('comment-quick-emoji-skeleton')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('quick-emoji-🔥')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('comment-emoji-toggle')));
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('community-emoji-failed')),
          findsOneWidget,
        );

        // Retry with pending gate -> shimmer circle matrix skeleton appears, zero emoji grid rendered.
        shouldFail = false;
        await tester.tap(find.byKey(const ValueKey('community-emoji-retry')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.byKey(const ValueKey('community-emoji-skeleton')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('community-emoji-grid-smileys')),
          findsNothing,
        );

        // Complete font bytes -> grid fades in -> board-game emoji inserts & saves to recents.
        gate!.complete(Uint8List.fromList([0, 1, 2, 3]));
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('community-emoji-skeleton')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('community-emoji-grid-smileys')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('emoji-tab-boardgames')));
        await _settle(tester);
        await tester.tap(find.byKey(const ValueKey('picker-emoji-🎲')));
        await _settle(tester);
        final input = tester.widget<TextField>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byKey(const ValueKey('comment-input')),
          ),
        );
        expect(input.controller!.text, '🎲');

        // Verify 🎲 now appears in the Recent tab and curated catalog stays compact.
        await tester.tap(find.byKey(const ValueKey('emoji-tab-recent')));
        await _settle(tester);
        expect(find.byKey(const ValueKey('picker-emoji-🎲')), findsOneWidget);
        expect(CommunityEmojiCatalog.all.length, inInclusiveRange(180, 300));

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'dislike button renders middle-finger emoji, spins in-place, pops FUCK! crit only on confirmed activation, and omits 已踩 label',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Completer<void>? inFlightGate;
        var c1Vote = 0;

        final client = AppJsonClient(
          Uri.parse('https://api.test'),
          applicationId: 'board_game_agent',
          client: MockClient((request) async {
            if (request.method == 'POST') {
              final cmd = jsonDecode(request.body) as Map<String, dynamic>;
              final gate = Completer<void>();
              inFlightGate = gate;
              await gate.future;
              if (cmd['action'] == 'vote' &&
                  cmd['comment_id'] == _UiFixture.c1) {
                c1Vote = cmd['vote'] as int;
              }
              return _jsonResponse({'id': cmd['id'], 'status': 'applied'});
            }
            return _jsonResponse({
              'comments': [
                _rootRow(
                  _UiFixture.c1,
                  '经典老德式',
                  rating: 9,
                  likes: 12,
                  myVote: c1Vote,
                  replyCount: 1,
                  previewReplies: [
                    _replyRow(_UiFixture.r1, _UiFixture.c1, '同意！'),
                  ],
                ),
              ],
              'total_count': 1,
              'ratings': {
                'count': 1,
                'average': 9.0,
                'distribution': {'9': 1},
              },
              'next_cursor': null,
            });
          }),
        );
        final service = GameCommentsService(
          client: client,
          scope: 'charlie',
          uid: 'charlie',
          isActive: () => true,
          displayName: () => 'Charlie',
          token: () async => 'tok',
        );
        addTearDown(() {
          service.dispose();
          client.close();
        });

        await tester.pumpWidget(
          wrapWithTestProviderScope(
            child: MaterialApp(
              theme: AppTheme.buildTheme(PaletteRegistry.warmwoodStudy),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: GameCommentsPanel(
                    gameSlug: 'puerto-rico',
                    gameTitle: '波多黎各',
                    service: service,
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // Both root and nested reply dislike buttons render hollow vector middle-finger icons.
        expect(find.byType(CommentDislikeBirdSlot), findsNWidgets(2));
        final birdIcons = tester
            .widgetList<CommentMiddleFingerIcon>(
              find.byType(CommentMiddleFingerIcon),
            )
            .toList();
        expect(birdIcons, hasLength(2));
        expect(birdIcons.every((icon) => !icon.filled), isTrue);
        expect(find.text('已踩'), findsNothing);

        final rootDislike = find.byKey(
          const ValueKey('comment-dislike-${_UiFixture.c1}'),
        );
        await tester.tap(rootDislike);
        await _settle(tester);

        // While in-flight: spins in-place, no early FUCK! crit.
        expect(
          find.descendant(
            of: rootDislike,
            matching: find.byType(CommentInlineSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('comment-dislike-crit-fx')),
          findsNothing,
        );

        // Confirm dislike -> spinner stops, FUCK! crit pops, still no 已踩 text.
        inFlightGate!.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          find.descendant(
            of: rootDislike,
            matching: find.byType(CommentInlineSpinner),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('comment-dislike-crit-fx')),
          findsOneWidget,
        );
        expect(find.text('已踩'), findsNothing);

        // After 880ms crit animation finishes cleanly.
        await tester.pump(const Duration(milliseconds: 900));
        expect(
          find.byKey(const ValueKey('comment-dislike-crit-fx')),
          findsNothing,
        );

        // Tapping again cancels dislike quietly without popping FUCK!.
        await tester.tap(rootDislike);
        await _settle(tester);
        inFlightGate!.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          find.byKey(const ValueKey('comment-dislike-crit-fx')),
          findsNothing,
        );

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var n = 0; n < 10; n++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Map<String, dynamic> _rootRow(
  String id,
  String text, {
  String authorId = 'alice',
  String author = 'Alice',
  int? rating,
  String? editedAt,
  bool isSpoiler = false,
  int likes = 0,
  int myVote = 0,
  int replyCount = 0,
  List<Map<String, dynamic>> media = const [],
  List<Map<String, dynamic>> previewReplies = const [],
}) => {
  'id': id,
  'author_id': authorId,
  'game_slug': 'puerto-rico',
  'author': author,
  'text': text,
  'rating': rating,
  'parent_id': null,
  'root_id': null,
  'created_at': '2026-12-23T10:00:00Z',
  'edited_at': editedAt,
  'is_spoiler': isSpoiler,
  'deleted': false,
  'likes': likes,
  'my_vote': myVote,
  'liked_by_me': myVote == 1,
  'media': media,
  'reply_count': replyCount,
  'preview_replies': previewReplies,
};

Map<String, dynamic> _replyRow(
  String id,
  String rootId,
  String text, {
  String authorId = 'bob',
  String author = 'Bob',
  String? parentAuthor,
}) => {
  'id': id,
  'author_id': authorId,
  'game_slug': 'puerto-rico',
  'author': author,
  'text': text,
  'rating': null,
  'parent_id': rootId,
  'root_id': rootId,
  'parent_author': parentAuthor,
  'created_at': '2026-12-23T11:00:00Z',
  'edited_at': null,
  'is_spoiler': false,
  'deleted': false,
  'likes': 2,
  'my_vote': 0,
  'liked_by_me': false,
  'media': const [],
};

class _UiFixture {
  static const c1 = 'c00000000000000000000000000000001';
  static const c2 = 'c00000000000000000000000000000002';
  static const r1 = 'c00000000000000000000000000000011';
  static const r2 = 'c00000000000000000000000000000012';
  static const r3 = 'c00000000000000000000000000000013';
  static const m1 = 'm00000000000000000000000000000001';

  _UiFixture({String currentUid = 'alice'}) {
    var uploadSeq = 10;
    var c1Text = '经典老德式！开箱配图分享';
    String? c1EditedAt;
    var c1Likes = 12;
    var c1Vote = 0;

    client = AppJsonClient(
      Uri.parse('https://api.test'),
      applicationId: 'board_game_agent',
      client: MockClient((request) async {
        if (request.method == 'POST') {
          final cmd = jsonDecode(request.body) as Map<String, dynamic>;
          sentCommands.add(cmd);
          if (cmd['action'] == 'edit' && cmd['comment_id'] == c1) {
            c1Text = cmd['body'] as String;
            c1EditedAt = '2026-12-23T12:30:00Z';
          } else if (cmd['action'] == 'vote' && cmd['comment_id'] == c1) {
            final next = cmd['vote'] as int;
            c1Likes += (next == 1 ? 1 : 0) - (c1Vote == 1 ? 1 : 0);
            c1Vote = next;
          }
          return _jsonResponse({'id': cmd['id'], 'status': 'applied'});
        }
        lastQueryUri = request.url;
        if (request.url.path.endsWith('/$c1/replies')) {
          return _jsonResponse({
            'root_id': c1,
            'total_count': 3,
            'replies': [
              _replyRow(r1, c1, '第一条楼中楼回复'),
              _replyRow(r2, c1, '第二条楼中楼回复'),
              _replyRow(r3, c1, '第三条楼中楼回复'),
            ],
            'next_cursor': null,
          });
        }
        return _jsonResponse({
          'comments': [
            _rootRow(
              c1,
              c1Text,
              rating: 9,
              editedAt: c1EditedAt,
              likes: c1Likes,
              myVote: c1Vote,
              replyCount: 3,
              media: [
                {
                  'id': m1,
                  'width': 1200,
                  'height': 900,
                  'mime_type': 'image/webp',
                  'thumb_url':
                      '/v1/apps/board_game_agent/community/media/$m1?variant=thumb',
                  'full_url':
                      '/v1/apps/board_game_agent/community/media/$m1?variant=full',
                },
              ],
              previewReplies: [
                _replyRow(r1, c1, '第一条楼中楼回复'),
                _replyRow(r2, c1, '第二条楼中楼回复'),
              ],
            ),
            _rootRow(
              c2,
              '终局定式剧透正文',
              authorId: 'bob',
              author: '策略研究员',
              rating: 9,
              isSpoiler: true,
            ),
          ],
          'total_count': 2,
          'ratings': {
            'count': 10,
            'average': 9.1,
            'distribution': {'9': 9, '10': 1},
          },
          'next_cursor': null,
        });
      }),
    );

    service = GameCommentsService(
      client: client,
      scope: currentUid,
      uid: currentUid,
      displayName: () => currentUid == 'alice' ? 'Alice' : 'Charlie',
      token: () async => 'token',
      isActive: () => true,
      mediaHttpClientFactory: () => MockClient((request) async {
        final id = 'm${(++uploadSeq).toString().padLeft(32, '0')}';
        return _jsonResponse({
          'id': id,
          'width': 1000,
          'height': 800,
          'mime_type': 'image/webp',
          'thumb_url':
              '/v1/apps/board_game_agent/community/media/$id?variant=thumb',
          'full_url':
              '/v1/apps/board_game_agent/community/media/$id?variant=full',
        });
      }),
    );
  }

  late final AppJsonClient client;
  late final GameCommentsService service;
  final sentCommands = <Map<String, dynamic>>[];
  Uri? lastQueryUri;

  void dispose() {
    service.dispose();
    client.close();
  }
}
