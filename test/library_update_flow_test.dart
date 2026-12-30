import 'package:app_client/app_client.dart';
import 'package:board_game_agent/features/community/services/android_realtime_reminders.dart';
import 'package:board_game_agent/ui/shared/publication_banner.dart';
import 'package:board_game_agent/features/activities/state/activities_provider.dart';
import 'package:board_game_agent/features/library/models/remote_library_update.dart';
import 'package:board_game_agent/ui/shared/new_game_badge.dart';
import 'package:board_game_agent/core/platform/update_notifications.dart';
import 'package:board_game_agent/features/library/state/update_history.dart';
import 'dart:async';
import 'dart:io';

import 'package:board_game_agent/core/models/app_activity.dart';
import 'package:board_game_agent/core/models/connectivity_status.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/games/state/catalog_provider.dart';
import 'package:board_game_agent/features/identity/state/service_connection_provider.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/models/cached_asset.dart';
import 'package:board_game_agent/features/library/models/published_catalog.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/library/state/library_source_provider.dart';
import 'package:board_game_agent/features/library/state/library_updates_provider.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/shared/library_update_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_http_fixture.dart';
import 'support/riverpod_test_harness.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

void main() {
  test('catalog notification accepts only the requested revision', () async {
    final client = _NoticeClient();
    final summary = await catalogNotification(client, 4);
    expect(summary['title'], '上新 1 款，更新 1 款');
    expect((summary['children'] as List).first['id'], 'a');
    expect(await catalogNotification(client, 3), isEmpty);
  });

  test('publication counts and scoped catalog deep links', () {
    expect(
      publicationTitle({'added': 2, 'modified': 3}, null),
      '上新 2 款，更新 3 款',
    );
    expect(publicationTitle({'disabled': 1}, null), '1 款桌游已下架');
    expect(publicationTitle({'modified': 3}, null), '3 款桌游资料已更新');
    expect(publicationTitle({'added': 1}, '卡波'), '上新桌游《卡波》');
    expect(
      UpdateTap.parse(
        '{"target":"catalog","origin":"https://example.org","revision":3,"editionId":"cabo"}',
      )?.editionId,
      'cabo',
    );
    expect(
      UpdateTap.parse(
        '{"target":"catalog","origin":"https://example.org","revision":3,"editionId":"a/b"}',
      ),
      isNull,
    );
  });
  test('changes only report sections with different published content', () {
    Map version(
      String hash, {
      String summary = 'old',
      String cover = 'a.jpg',
    }) => {
      'summary': summary,
      'cover_asset': cover,
      'resources': [
        {'id': 'r', 'document_type': 'rulebook', 'file_sha256': hash},
        {'id': 'q', 'document_type': 'faq', 'file_sha256': 'same'},
      ],
    };
    expect(changedSections(version('a'), version('b')), ['规则书']);
    expect(changedSections(version('a'), version('a', summary: 'new')), [
      '基础信息',
    ]);
    expect(changedSections(version('a'), version('a', cover: 'b.jpg')), [
      '封面与图集',
    ]);
    expect(changedSections(version('a'), version('a')), isEmpty);
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late CatalogHttpFixture fixture;
  late RemoteAssetService remote;
  late ProviderContainer controller;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('board-library-flow-');
    fixture = CatalogHttpFixture();
    remote = RemoteAssetService(
      client: fixture.client,
      cacheDirectory: directory,
      serviceOrigin: () => Uri.parse('https://api.test'),
    );
    controller = createController(remote);
    await controller.catalog.reloadGames();
  });
  tearDown(() async {
    controller.dispose();
    await directory.delete(recursive: true);
  });
  testWidgets(
    'new banners have no controls; revisions align all scenarios and dismiss via 知道了',
    (tester) async {
      final game = controller.games.single;
      Widget banner(
        RemoteLibraryChangeKind kind, {
        List<String> fields = const ['规则书'],
      }) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PublicationBanner(
              key: ValueKey('$kind-${fields.join(',')}'),
              game: game,
              batch: UpdateBatch(3, DateTime(2026, 12, 29), [
                RemoteLibraryChange(
                  path: 'editions/${game.id}',
                  title: game.title,
                  kind: kind,
                  fields: fields,
                ),
              ]),
              rules: () {},
              expansions: () {},
            ),
          ),
        ),
      );
      // Scenario 3: New game — compact static row, no expand or dismiss.
      await tester.pumpWidget(banner(RemoteLibraryChangeKind.added));
      await tester.pumpAndSettle();
      expect(find.text('NEW'), findsOneWidget);
      expect(find.text('新上架桌游'), findsOneWidget);
      expect(find.text('12 月 29 日入库'), findsOneWidget);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byIcon(Icons.expand_more_rounded), findsNothing);

      // Scenario 1: Rulebook + FAQ revision — expands to item cards & 知道了.
      await tester.pumpWidget(
        banner(RemoteLibraryChangeKind.modified, fields: const ['规则书', '常见问题']),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('资料版本 3'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('publication-banner-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('本次更新 · 12 月 29 日'), findsOneWidget);
      expect(find.text('共 2 项'), findsOneWidget);
      expect(find.text('规则书已更新'), findsOneWidget);
      expect(find.text('常见问题（FAQ）已更新'), findsOneWidget);
      expect(find.text('仅本次从通知进入展示'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('publication-banner-dismiss')),
      );
      await tester.pumpAndSettle();
      expect(find.text('规则书已更新'), findsNothing);

      // Scenario 2: Expansion + Cover revision.
      await tester.pumpWidget(
        banner(RemoteLibraryChangeKind.modified, fields: const ['扩展', '封面与图集']),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('publication-banner-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('扩展资料已更新'), findsOneWidget);
      expect(find.text('封面与图集已更新'), findsOneWidget);

      await tester.pumpWidget(
        banner(
          RemoteLibraryChangeKind.modified,
          fields: const ['规则书', '常见问题', '扩展', '图片', '封面与图集', '资料', '基础信息'],
        ),
      );
      expect(find.text('已更新 · 规则书、常见问题 等 6 项'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('publication-banner-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('共 6 项'), findsOneWidget);
      expect(find.textContaining('资料版本'), findsNothing);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        banner(
          RemoteLibraryChangeKind.modified,
          fields: const ['封面与图集', '常见问题', '扩展', '资料', '基础信息', '规则书'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('共 6 项'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('publication-banner-toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      // Fallback when fields are empty: shows 基础信息已更新 instead of bare date.
      await tester.pumpWidget(
        banner(RemoteLibraryChangeKind.modified, fields: const []),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('publication-banner-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('基础信息已更新'), findsOneWidget);
      expect(find.text('知道了'), findsOneWidget);
    },
  );

  test(
    'cold-start library check restores cached catalog before diffing NEW games',
    () async {
      // Seed an on-disk snapshot from the initial reload, then construct a fresh
      // un-restored RemoteAssetService simulating an app cold start.
      final coldRemote = RemoteAssetService(
        client: fixture.client,
        cacheDirectory: directory,
        serviceOrigin: () => Uri.parse('https://api.test'),
      );
      final coldController = createController(coldRemote);
      addTearDown(coldController.dispose);
      expect(coldRemote.catalog, isNull);

      fixture.put('ghost-town', title: '鬼镇奇谈', bump: true);
      await coldController
          .read(libraryUpdatesProvider.notifier)
          .checkForLibraryUpdatesQuick();

      expect(
        isNewGame(
          coldController.read(updateHistoryProvider),
          'ghost-town',
          DateTime.now(),
        ),
        isTrue,
      );
    },
  );
  testWidgets(
    'system page keeps the time and activity action at narrow width with large text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      controller
          .read(activitiesProvider.notifier)
          .record(
            kind: AppActivityKind.aiCompleted,
            title: 'AI 回答已完成',
            message: '规则解答',
            createdAt: DateTime.now().subtract(const Duration(minutes: 15)),
          );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: const Scaffold(body: Text('start')),
          ),
        ),
      );
      AppActivity? selected;
      final route = openSystemActivityPage(
        tester.element(find.text('start')),
        onGame: (_, _) {},
        onActivity: (activity) => selected = activity,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-system-activity-page')),
        findsOneWidget,
      );
      expect(find.text('15 分钟前'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('AI 回答已完成'));
      await tester.pumpAndSettle();
      await route;
      expect(selected?.kind, AppActivityKind.aiCompleted);
      expect(find.text('start'), findsOneWidget);
    },
  );
  testWidgets(
    'summary opens the system page with its batch expanded and returns to the caller',
    (tester) async {
      final key = '${catalogScope("https://api.test")}:4';
      final log = controller.read(activitiesProvider.notifier);
      log.record(
        kind: AppActivityKind.libraryUpdate,
        targetKey: key,
        title: '发布',
        message: '',
      );
      log.record(kind: AppActivityKind.info, title: '其他消息', message: '');
      final today = DateTime.now();
      final yesterday = DateTime(today.year, today.month, today.day - 1, 12);
      await controller.read(updateHistoryProvider.notifier).add([
        UpdateBatch(4, yesterday, const [
          RemoteLibraryChange(path: 'editions/cabo', title: '卡波'),
          RemoteLibraryChange(
            path: 'editions/missing',
            title: '下架条目',
            kind: RemoteLibraryChangeKind.disabled,
          ),
        ]),
      ]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: const MaterialApp(home: Scaffold(body: Text('start'))),
        ),
      );
      final route = showLibraryUpdateReview(
        tester.element(find.text('start')),
        targetKey: key,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-system-activity-page')),
        findsOneWidget,
      );
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('昨天'), findsOneWidget);
      expect(find.text('下架条目'), findsOneWidget);
      expect(log.unreadActivityCount, 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await route;
      expect(find.text('start'), findsOneWidget);
      controller.invalidate(updateHistoryProvider);
      await tester.pump();
    },
  );

  testWidgets(
    'opening or filtering keeps unread, summary expands only its publication',
    (tester) async {
      final key = '${catalogScope("https://api.test")}:4';
      final log = controller.read(activitiesProvider.notifier);
      log.record(
        kind: AppActivityKind.libraryUpdate,
        targetKey: key,
        title: '发布',
        message: '',
      );
      final stamp = DateTime.now().subtract(const Duration(minutes: 3));
      log.record(
        kind: AppActivityKind.info,
        title: '独立消息',
        message: '',
        createdAt: stamp,
      );
      final b = UpdateBatch(4, DateTime.now(), const [
        RemoteLibraryChange(
          path: 'editions/cabo',
          title: '卡波',
          kind: RemoteLibraryChangeKind.added,
        ),
        RemoteLibraryChange(
          path: 'editions/missing',
          title: '已下架',
          kind: RemoteLibraryChangeKind.disabled,
        ),
      ]);
      await controller.read(updateHistoryProvider.notifier).add([b]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            home: Scaffold(body: SystemPanel(onGame: (_, _) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(log.unreadActivityCount, 2);
      expect(find.text('3 分钟前'), findsOneWidget);
      expect(
        find.byTooltip(
          stamp.toIso8601String().substring(0, 16).replaceFirst('T', ' '),
        ),
        findsOneWidget,
      );
      expect(find.text('刚刚'), findsOneWidget);
      await tester.tap(find.text('更新历史'));
      await tester.pumpAndSettle();
      expect(log.unreadActivityCount, 2);
      await tester.tap(find.text('上新 1 款，下架 1 款'));
      await tester.pumpAndSettle();
      expect(log.unreadActivityCount, 1);
      expect(find.text('已下架'), findsWidgets);
      await tester.tap(find.text('全部已读'));
      await tester.pumpAndSettle();
      expect(log.unreadActivityCount, 0);
      expect(
        isNewGame(
          controller.read(updateHistoryProvider),
          'cabo',
          DateTime.now(),
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      controller.invalidate(updateHistoryProvider);
      await tester.pump(Duration.zero);
    },
  );
  testWidgets(
    'native children cannot open unrelated games or clear siblings',
    (tester) async {
      fixture.put('other', title: '另一款', bump: true);
      await tester.runAsync(() async {
        await remote.refreshCatalog();
        await controller.catalog.reloadGames();
      });
      expect(controller.games.map((g) => g.id), contains('other'));
      final key = '${catalogScope("https://api.test")}:5';
      final log = controller.read(activitiesProvider.notifier);
      log.record(
        kind: AppActivityKind.libraryUpdate,
        targetKey: key,
        title: '发布',
        message: '',
      );
      await controller.read(updateHistoryProvider.notifier).add([
        UpdateBatch(5, DateTime.now(), [
          for (final id in ['cabo', 'other'])
            RemoteLibraryChange(path: 'editions/$id', title: id),
        ]),
      ]);
      final opened = <String>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: const MaterialApp(home: Scaffold(body: Text('start'))),
        ),
      );
      final context = tester.element(find.text('start'));
      Future<void> tap(String id) async {
        await showLibraryUpdateReview(
          context,
          targetKey: key,
          editionId: id,
          onGame: (g) => opened.add(g.id),
        );
        await tester.pumpAndSettle();
      }

      await tap('unrelated');
      expect(opened, isEmpty);
      await tap('cabo');
      expect(
        log.activities.singleWhere((a) => a.targetKey == key).isRead,
        isFalse,
      );
      await tap('other');
      expect(opened, ['cabo', 'other']);
      expect(
        log.activities.singleWhere((a) => a.targetKey == key).isRead,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      controller.invalidate(updateHistoryProvider);
      await tester.pump(Duration.zero);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
  test('pagination preserves revision history and visited NEW state', () async {
    expect(controller.read(updateHistoryProvider), isEmpty);
    fixture.pageSize = 1;
    fixture.put('newgame', title: '新桌游', bump: true);
    fixture.put('cabo', title: '修改', bump: true);
    await controller.updates.checkForLibraryUpdates();
    final history = controller.read(updateHistoryProvider);
    expect(history.map((b) => b.revision), [3, 2]);
    expect(history.first.changes.single.kind, RemoteLibraryChangeKind.modified);
    expect(history.last.changes.single.path, 'editions/newgame');
    expect(history.last.changes.single.kind, RemoteLibraryChangeKind.added);
    expect(isNewGame(history, 'newgame', DateTime.now()), isTrue);
    expect(
      isNewGame(
        history,
        'newgame',
        history.last.date.add(const Duration(days: 7)),
      ),
      isFalse,
    );
    expect(isNewGame(history, 'cabo', DateTime.now()), isFalse);
    expect((await remote.recoverChanges(2)).keys, contains('newgame'));
    await controller.read(updateHistoryProvider.notifier).viewed('newgame');
    controller.invalidate(updateHistoryProvider);
    await controller.read(updateHistoryProvider.notifier).loaded;
    final restored = controller.read(updateHistoryProvider);
    expect(restored, hasLength(2));
    expect(isNewGame(restored, 'newgame', DateTime.now()), isFalse);
    fixture.remove('newgame');
    await controller.updates.checkForLibraryUpdates();
    expect(
      controller.read(updateHistoryProvider).first.changes.single.kind.name,
      'disabled',
    );
  });
  test(
    'notification routes reject missing revision, invalid JSON and unknown targets',
    () {
      for (final raw in [
        '{',
        '{"target":"interaction"}',
        '{"target":"catalog"}',
        '{"target":"other"}',
        '{"target":"catalog","revision":0,"origin":"x"}',
      ]) {
        expect(UpdateTap.parse(raw), isNull);
      }
      expect(
        UpdateTap.parse(
          '{"target":"catalog","revision":2,"origin":"https://api.test"}',
        )?.revision,
        2,
      );
    },
  );
  test(
    'published metadata updates games and document lists without downloading documents',
    () async {
      await controller.resources.refreshLibraryResources();
      fixture.requests.clear();
      fixture.put('cabo', title: '新的卡波', text: 'new rules', bump: true);
      await controller.updates.checkForLibraryUpdates();
      expect(controller.games.single.title, '新的卡波');
      expect(controller.resources.libraryResources, hasLength(2));
      expect(controller.updates.lastLibraryUpdate!.changedGameTitles, ['新的卡波']);
      expect(controller.updates.libraryUpdateError, isNull);
      expect(
        fixture.requests.any((r) => r.url.path.contains('/content')),
        isFalse,
      );
      expect(
        fixture.requests.any((r) => r.url.path.endsWith('.json')),
        isFalse,
      );
    },
  );
  test(
    'publication failure retains cache and a retry applies the target',
    () async {
      fixture.put('cabo', title: 'Published', bump: true);
      fixture.offline = true;
      await expectLater(
        controller.updates.refreshPublishedLibrary(knownRevision: 2),
        throwsStateError,
      );
      expect(remote.catalog!.revision, 1);
      fixture.offline = false;
      await controller.updates.refreshPublishedLibrary(knownRevision: 2);
      expect(remote.catalog!.revision, 2);
      expect(controller.games.single.title, 'Published');
      expect(
        fixture.requests.any((r) => r.url.path.endsWith('/changes')),
        isTrue,
      );
      expect(
        fixture.requests.any((r) => r.url.path.contains('/content')),
        isFalse,
      );
    },
  );
  test(
    'forced resource refresh joins the update coordinator even during a local refresh',
    () async {
      fixture.put('cabo', title: 'forced', bump: true);
      final local = controller.resources.refreshLibraryResources();
      final forced = controller.resources.refreshLibraryResources(force: true);
      await Future.wait([local, forced]);
      expect(controller.games.single.title, 'forced');
      expect(controller.updates.lastLibraryUpdate, isNotNull);
    },
  );
  test('new publication arriving during a check is not lost', () async {
    fixture.gate = Completer<void>();
    final first = controller.updates.checkForLibraryUpdatesQuick(
      knownRevision: 1,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    fixture.put('cabo', title: 'Concurrent', bump: true);
    final next = controller.updates.refreshPublishedLibrary(knownRevision: 2);
    fixture.gate!.complete();
    await Future.wait([first, next]);
    expect(remote.catalog!.revision, 2);
    expect(controller.games.single.title, 'Concurrent');
  });
  test(
    'an unpublished edition disappears atomically without retaining bundled cards',
    () async {
      fixture.remove('cabo');
      await controller.updates.checkForLibraryUpdates();
      expect(controller.games, isEmpty);
      expect(controller.resources.libraryResources, isEmpty);
      expect(controller.catalog.gameCatalogLoadState, LibraryLoadState.empty);
    },
  );
  test(
    'bad metadata preserves cards, the current revision and a retryable failure',
    () async {
      fixture.put('cabo', title: 'Broken', bump: true);
      fixture.editions['cabo']!['locales'] = {};
      await controller.updates.checkForLibraryUpdates();
      expect(controller.games.single.title, 'cabo');
      expect(remote.catalog!.revision, 1);
      expect(controller.updates.libraryUpdateError, isNotNull);
      fixture.editions['cabo']!['locales'] = {
        'en': {'title': 'Recovered'},
      };
      await controller.updates.checkForLibraryUpdates();
      expect(controller.games.single.title, 'Recovered');
      expect(controller.updates.libraryUpdateError, isNull);
    },
  );
  test(
    'repeated checks coalesce and a requested final pass completes after the active read',
    () async {
      fixture.gate = Completer<void>();
      fixture.requests.clear();
      final a = controller.updates.checkForLibraryUpdatesQuick();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final b = controller.updates.checkForLibraryUpdates();
      expect(controller.updates.checkingLibraryUpdate, isTrue);
      fixture.gate!.complete();
      await Future.wait([a, b]);
      expect(controller.updates.checkingLibraryUpdate, isFalse);
      expect(
        fixture.requests.every((r) => r.url.path.endsWith('/revision')),
        isTrue,
      );
      expect(fixture.requests.length, inInclusiveRange(1, 2));
    },
  );
  test(
    'availability uses a revision probe rather than downloading a JSON file',
    () async {
      fixture.requests.clear();
      await controller.connectivity.refreshAssetAccessStatus();
      await controller.updates.checkForLibraryUpdates();
      expect(
        fixture.requests.every((r) => !r.url.path.endsWith('.json')),
        isTrue,
      );
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/revision')),
        isNotEmpty,
      );
      expect(controller.games.single.id, 'cabo');
    },
  );
  test(
    'changing the configured service clears old visible metadata before the next result',
    () async {
      await _changeOrigin(controller, 'https://other.test');
      expect(controller.games, isEmpty);
      expect(controller.resources.libraryResources, isEmpty);
      expect(controller.updates.lastLibraryUpdate, isNull);
    },
  );
  test(
    'same-origin account changes keep the publication but do not redirect its activity',
    () async {
      final games = controller.games;
      final revision = controller.catalog.gameCatalogRequestRevision;
      fixture.gate = Completer<void>();
      fixture.put('cabo', title: 'Shared', bump: true);
      final update = controller.updates.refreshPublishedLibrary(
        knownRevision: 2,
      );
      try {
        await controller.workspaceTransition.switchIdentityScope('another');
        expect(controller.games, same(games));
        expect(controller.catalog.gameCatalogRequestRevision, revision);
        expect(controller.read(remoteAssetServiceProvider), same(remote));
      } finally {
        fixture.gate!.complete();
      }
      await update;
      expect(controller.games.single.title, 'Shared');
      expect(controller.read(selectedGameProvider).title, 'Shared');
      expect(controller.resources.libraryResources.first.gameTitle, 'Shared');
      expect(
        controller.activityLog.activities.where(
          (a) => a.kind == AppActivityKind.libraryUpdate,
        ),
        isEmpty,
      );
    },
  );

  test(
    'an obsolete publication cannot acknowledge a different origin',
    () async {
      fixture.put('cabo', title: 'Obsolete', bump: true);
      fixture.gate = Completer<void>();
      final pending = controller.updates.refreshPublishedLibrary(
        knownRevision: 2,
      );
      final rejected = expectLater(pending, throwsStateError);
      await _changeOrigin(controller, 'https://replacement.test');
      expect(controller.updates.checkingLibraryUpdate, isFalse);
      fixture.gate!.complete();
      await rejected;
      expect(controller.games, isEmpty);
      expect(controller.resources.libraryResources, isEmpty);
      expect(controller.updates.lastLibraryUpdate, isNull);
      expect(controller.updates.libraryUpdateError, isNull);
    },
  );

  test('late document and cover paths never enter the next origin', () async {
    final assets = _DelayedAssets();
    final app = createController(assets);
    addTearDown(app.dispose);
    final document = app.documents.cacheDocument('rules.pdf');
    final cover = app.resources.resolveImagePath('cover.png');
    await _changeOrigin(app, 'https://replacement.test');
    expect(app.resources.resolvedAssetPath('cover.png'), isNull);
    assets.complete.complete();
    expect(await document, isNull);
    expect(await cover, isNull);
    expect(app.resources.resolvedAssetPath('rules.pdf'), isNull);
    expect(app.resources.resolvedAssetPath('cover.png'), isNull);
  });

  test(
    'changing origin aborts catalog and probes even when the old transport ignores cancellation',
    () async {
      final slow = _DelayedAssets()..snapshot = remote.catalog!;
      final app = createController(slow);
      addTearDown(app.dispose);
      await _changeOrigin(app, 'https://old.test');
      final catalog = app.catalog.reloadGames();
      final access = app.connectivity.refreshAssetAccessStatus();
      await Future.wait([
        slow.probeStarted.future,
        slow.catalogStarted.future,
      ]).timeout(const Duration(seconds: 3));
      try {
        await _changeOrigin(app, 'https://new.test');
        expect(app.catalog.gameCatalogLoadState, LibraryLoadState.idle);
        expect(
          app.connectivity.assetConnectivityStatus.state,
          ConnectivityState.unknown,
        );
        expect(slow.probeAbort?.isCompleted, isTrue);
        await Future.wait([
          catalog,
          access,
        ]).timeout(const Duration(seconds: 2));
      } finally {
        slow.complete.complete();
      }
      await Future<void>.delayed(Duration.zero);
      expect(app.games, isEmpty);
      expect(app.catalog.gameCatalogFailed, isFalse);
      expect(
        app.connectivity.assetConnectivityStatus.state,
        ConnectivityState.unknown,
      );
      expect(
        app.connectivity.assetSourceConfigs.single.address,
        'https://new.test',
      );
    },
  );

  test(
    'transport follows the configured origin and releases are idempotent',
    () async {
      final container = createTestProviderContainer();
      final connection = container.read(serviceConnectionProvider.notifier);
      connection.bind(
        web: true,
        canChange: () => true,
        setBusy: (_) {},
        disconnect: () async {},
        connect: () async {},
      );
      await connection.restore(Uri.parse('https://original.test'));
      final remote = container.read(remoteAssetServiceProvider);
      final updates = container.read(libraryUpdatesProvider.notifier);
      final first = updates.suspendLibraryUpdatePrompts();
      final second = updates.suspendLibraryUpdatePrompts();
      await connection.restore(Uri.parse('https://original.test'));
      expect(container.read(remoteAssetServiceProvider), same(remote));
      await connection.restore(Uri.parse('https://replacement.test'));
      final next = container.read(remoteAssetServiceProvider);
      expect(next, isNot(same(remote)));
      expect(remote.serviceOrigin, isNull);
      expect(next.serviceOrigin, Uri.parse('https://replacement.test'));
      expect(container.read(libraryUpdatesProvider).promptSuspended, isTrue);
      first();
      first();
      expect(container.read(libraryUpdatesProvider).promptSuspended, isTrue);
      second();
      expect(container.read(libraryUpdatesProvider).promptSuspended, isFalse);
    },
  );

  testWidgets(
    'one new game opens directly and clears its badge, history keeps the batch',
    (tester) async {
      await controller.read(updateHistoryProvider.notifier).add([
        UpdateBatch(2, DateTime.now(), [
          RemoteLibraryChange(
            path: 'editions/cabo',
            title: 'cabo',
            kind: RemoteLibraryChangeKind.added,
          ),
        ]),
      ]);
      final scope = catalogScope('https://api.test');
      String? opened;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    const NewGameBadge(
                      id: 'cabo',
                      child: SizedBox.square(dimension: 80),
                    ),
                    TextButton(
                      onPressed: () => showLibraryUpdateReview(
                        context,
                        targetKey: '$scope:2',
                        onGame: (game) => opened = game.id,
                      ),
                      child: const Text('打开'),
                    ),
                    TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            Dialog(child: SystemPanel(onGame: (_, _) {})),
                      ),
                      child: const Text('记录'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('NEW'), findsOneWidget);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(opened, 'cabo');
      expect(find.text('NEW'), findsNothing);
      await tester.tap(find.text('记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更新历史'));
      await tester.pumpAndSettle();
      expect(find.textContaining('上新桌游'), findsOneWidget);
      expect(find.textContaining('#2'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.invalidate(updateHistoryProvider);
      await tester.pump(Duration.zero);
    },
  );
  testWidgets(
    'update review reports applied metadata and stays usable on a narrow large-text screen',
    (tester) async {
      fixture.put('cabo', title: '新的卡波', bump: true);
      await tester.runAsync(() => controller.updates.checkForLibraryUpdates());
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(2),
              ),
              child: Scaffold(body: SystemPanel(onGame: (_, _) {})),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('更新历史'));
      await tester.pumpAndSettle();
      expect(find.text('《新的卡波》资料已更新'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

ProviderContainer createController(RemoteAssetService remote) =>
    createTestWorkspace(
      preferencesService: PreferencesService(),
      aiService: _NoAi(),
      gameManifestService: GameManifestService(),
      remoteAssetService: remote,
      conversationStore: const ConversationStore(browserStorage: true),
      speechService: NoopCancelSpeech(),
      ttsService: NoopStopTts(),
    );

class _NoAi extends Fake implements AiService {}

Future<void> _changeOrigin(ProviderContainer controller, String origin) async {
  final connection = controller.read(serviceConnectionProvider.notifier);
  connection.bind(
    web: true,
    canChange: () => true,
    setBusy: (_) {},
    disconnect: () async {},
    connect: () async {},
  );
  await connection.restore(Uri.parse(origin));
}

class _DelayedAssets extends RemoteAssetService {
  final complete = Completer<void>();
  final probeStarted = Completer<void>();
  final catalogStarted = Completer<void>();
  Completer<void>? probeAbort;
  late PublishedCatalog snapshot;

  @override
  Future<PublishedCatalog> loadCatalog({bool refresh = false}) async {
    catalogStarted.complete();
    await complete.future;
    return snapshot;
  }

  @override
  Future<ConnectivityStatus> checkAccess(
    AssetSourceConfig source, {
    Completer<void>? abort,
    void Function(int)? onRevision,
  }) async {
    probeAbort = abort;
    probeStarted.complete();
    await complete.future;
    return ConnectivityStatus(
      state: ConnectivityState.success,
      message: 'old',
      checkedAt: DateTime.now(),
    );
  }

  @override
  Future<CachedAsset?> ensureCached({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
    bool allowCachedFallback = true,
  }) async {
    await complete.future;
    return CachedAsset(
      remotePath: remotePath,
      localPath: 'old/$remotePath',
      exists: true,
      fromRemote: true,
    );
  }
}

class _NoticeClient extends Fake implements AppJsonClient {
  @override
  Future<Map<String, dynamic>> request(
    String path, {
    Map<String, dynamic>? body,
    String? token,
    bool get = false,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    expect(get, isTrue);
    expect(timeout, const Duration(seconds: 6));
    return {
      'revision': 4,
      'counts': {'added': 1, 'modified': 1},
      'items': [
        {'id': 'a', 'title': '卡波', 'kind': 'added'},
        {'id': 'b', 'title': '星探', 'kind': 'modified'},
      ],
    };
  }
}
