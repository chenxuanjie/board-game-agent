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
  test('pagination preserves revision history and visited NEW state', () async {
    expect(controller.read(updateHistoryProvider), isEmpty);
    fixture.pageSize = 1;
    fixture.put('newgame', title: '新桌游', bump: true);
    fixture.put('cabo', title: '修改', bump: true);
    await controller.updates.checkForLibraryUpdates();
    final history = controller.read(updateHistoryProvider);
    expect(history.map((b) => b.revision), [3, 2]);
    expect(history.first.singleAddition, isEmpty);
    expect(history.last.singleAddition, 'newgame');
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
                      onPressed: () =>
                          showLibraryUpdateReview(context, history: true),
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
      expect(find.textContaining('#2'), findsOneWidget);
      await tester.tap(find.textContaining('#2'));
      await tester.pumpAndSettle();
      expect(find.text('新上桌游'), findsOneWidget);
      expect(find.text('cabo'), findsOneWidget);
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
              child: LibraryUpdateReview(fullPage: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('当前资料已是最新。'), findsOneWidget);
      expect(find.text('新的卡波'), findsOneWidget);
      expect(find.text('关闭'), findsOneWidget);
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
