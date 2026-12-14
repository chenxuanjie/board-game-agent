import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/favorite_game_record.dart';
import 'package:board_game_agent/features/games/models/game_catalog_manifest.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/games/models/game_vote_record.dart';
import 'package:board_game_agent/features/games/services/game_favorite_ranker.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/games/services/game_vote_service.dart';
import 'package:board_game_agent/features/games/services/remote_game_vote_store.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/sidebar.dart';
import 'package:board_game_agent/ui/desktop/theme.dart';
import 'package:board_game_agent/ui/desktop/workspace.dart';
import 'package:board_game_agent/ui/shared/game_ranking_screen.dart';
import 'package:board_game_agent/ui/shared/ranking_medal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/asset_fakes.dart';
import 'support/catalog_fixture.dart';
import 'support/workspace_fixture.dart';

const _otherId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _namespace = GameVoteBallot.favoritesNamespace;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader(
      'Noto Sans SC',
    )..addFont(rootBundle.load('assets/fonts/NotoSansSC-Variable.ttf'))).load();
  });

  test(
    'likes determine rank; ties share 1,1,3 and ignore rating/catalog order',
    () {
      final counts = {'a': 4, 'b': 4, 'c': 2, 'unavailable': 99};
      final games = [
        _game('c', score: '9.9'),
        _game('b'),
        _game('a'),
        _game('zero'),
        _game('a'),
      ];
      final ranking = GameFavoriteRanker.rank(
        games,
        (slug) => counts[slug] ?? 0,
      );
      expect(ranking.map((row) => row.game.slug), ['a', 'b', 'c', 'zero']);
      expect(ranking.map((row) => row.rank), [1, 1, 3, 4]);
      expect(ranking.map((row) => row.favoriteCount), [4, 4, 2, 0]);
      expect(() => ranking.clear(), throwsUnsupportedError);
      final zeroRanking = GameFavoriteRanker.rank(games, (_) => 0);
      expect(zeroRanking.map((row) => row.game.slug), ['a', 'b', 'c', 'zero']);
      expect(zeroRanking.every((row) => row.favoriteCount == 0), isTrue);
      expect(GameFavoriteRanker.rank([], (_) => 0), isEmpty);
      expect(
        GameFavoriteRanker.rank([_game('a')], (_) => -1).single.favoriteCount,
        0,
      );
    },
  );

  test(
    'existing favorites migrate without changing timestamps; restart and cancel work',
    () async {
      final prefs = _Preferences()
        ..favorites = [_record('a'), _record('b'), _record('a')];
      final app = _app(prefs);
      await app.catalog.reloadGames();
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteRankings.map((row) => row.favoriteCount), [
        1,
        1,
        0,
      ]);
      expect(prefs.favorites.first.createdAt, _record('a').createdAt);
      final cached = GameVoteCache.decode(prefs.cache!, namespace: _namespace);
      final restarted = _app(prefs);
      await restarted.catalog.reloadGames();
      await restarted.rankings.refreshFavoriteRankings();
      expect(restarted.rankings.favoriteStatistics.count('a'), 1);
      expect(await restarted.favorites.toggleFavorite(_game('a')), isTrue);
      await restarted.rankings.favoriteStatistics.sync();
      expect(restarted.rankings.favoriteRankings.map((row) => row.game.slug), [
        'b',
        'a',
        'c',
      ]);
      expect(
        restarted.rankings.favoriteRankings.map((row) => row.favoriteCount),
        [1, 0, 0],
      );
      expect(
        GameVoteCache.decode(
          prefs.cache!,
          namespace: _namespace,
        ).ballot.deviceId,
        cached.ballot.deviceId,
      );
    },
  );

  test(
    'two devices aggregate actual likes; refresh is idempotent; cancellation propagates',
    () async {
      final cloud = _Cloud();
      final first = _app(
        _Preferences()..favorites = [_record('a')],
        cloud: cloud,
      );
      final second = _app(
        _Preferences()..favorites = [_record('a'), _record('b')],
        cloud: cloud,
      );
      await first.rankings.refreshFavoriteRankings();
      await second.rankings.refreshFavoriteRankings();
      await first.rankings.refreshFavoriteRankings();
      expect(first.rankings.favoriteStatistics.count('a'), 2);
      expect(second.rankings.favoriteStatistics.count('a'), 2);
      await first.rankings.refreshFavoriteRankings();
      expect(first.rankings.favoriteStatistics.count('a'), 2);
      expect(cloud.ballots, hasLength(2));
      expect(await second.favorites.toggleFavorite(_game('a')), isTrue);
      await second.rankings.favoriteStatistics.sync();
      await first.rankings.refreshFavoriteRankings();
      expect(first.rankings.favoriteStatistics.count('a'), 1);
      expect(second.rankings.favoriteStatistics.count('a'), 1);
      expect(first.rankings.favoriteStatistics.count('b'), 1);
    },
  );

  test(
    'pending or failed local saves never publish optimistic favorites',
    () async {
      final cloud = _Cloud();
      final prefs = _Preferences();
      final app = _app(prefs, cloud: cloud);
      await app.rankings.refreshFavoriteRankings();
      prefs.saveGate = Completer<void>();
      prefs.failWrite = true;
      final change = app.favorites.toggleFavorite(_game('a'));
      await Future<void>.delayed(Duration.zero);
      expect(app.favorites.isFavorite(_game('a')), isTrue);
      expect(app.rankings.favoriteStatistics.count('a'), 0);
      await app.rankings.favoriteStatistics.sync();
      expect(cloud.ballots.values.single.games, isEmpty);
      prefs.saveGate!.complete();
      expect(await change, isFalse);
      expect(app.favorites.isFavorite(_game('a')), isFalse);
      prefs.failWrite = false;
      prefs.saveGate = null;
      expect(await app.favorites.toggleFavorite(_game('a')), isTrue);
      await app.rankings.favoriteStatistics.sync();
      expect(cloud.ballots.values.single.games, ['a']);
    },
  );

  test(
    'offline cancellation and restart preserve other-device cached likes',
    () async {
      final cloud = _Cloud()..ballots[_otherId] = _ballot(_otherId, ['a']);
      final prefs = _Preferences()..favorites = [_record('a')];
      final app = _app(prefs, cloud: cloud);
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteStatistics.count('a'), 2);
      cloud.fail = true;
      expect(await app.favorites.toggleFavorite(_game('a')), isTrue);
      await app.rankings.favoriteStatistics.sync();
      expect(app.rankings.favoriteStatistics.count('a'), 1);
      expect(
        app.rankings.favoriteStatistics.status,
        GameVoteSyncStatus.pending,
      );
      final offline = _app(prefs, cloud: cloud);
      await offline.rankings.refreshFavoriteRankings();
      expect(offline.rankings.favoriteStatistics.count('a'), 1);
      expect(offline.rankings.favoriteStatistics.hasCachedRemoteCounts, isTrue);
      expect(
        offline.rankings.favoriteStatistics.status,
        GameVoteSyncStatus.pending,
      );
      cloud.fail = false;
      await app.rankings.refreshFavoriteRankings();
      expect(
        cloud.ballots.values.where((ballot) => ballot.games.contains('a')),
        hasLength(1),
      );
    },
  );

  test(
    'changing endpoint/account isolates cached totals even before refresh',
    () async {
      final oldCloud = _Cloud()..ballots[_otherId] = _ballot(_otherId, ['a']);
      final newCloud = _Cloud()..fail = true;
      var cloud = oldCloud;
      var scope = 'old-account';
      final app = _app(
        _Preferences(),
        remote: () => _Remote(cloud, scope),
        scope: () => scope,
      );
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteStatistics.count('a'), 1);
      scope = 'new-account';
      cloud = newCloud;
      expect(app.rankings.favoriteStatistics.count('a'), 0);
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteStatistics.count('a'), 0);
      scope = 'old-account';
      cloud = oldCloud..fail = true;
      expect(app.rankings.favoriteStatistics.count('a'), 1);
    },
  );

  test(
    'favorites changed during remote read get another upload without stale overwrite',
    () async {
      final cloud = _Cloud()..readGate = Completer<void>();
      final app = _app(_Preferences(), cloud: cloud);
      final refresh = app.rankings.refreshFavoriteRankings();
      await Future<void>.delayed(Duration.zero);
      expect(await app.favorites.toggleFavorite(_game('b')), isTrue);
      cloud.readGate!.complete();
      await refresh;
      await Future<void>.delayed(Duration.zero);
      await app.rankings.favoriteStatistics.sync();
      expect(app.rankings.favoriteStatistics.count('b'), 1);
      expect(cloud.ballots.values.single.games, ['b']);
    },
  );

  test(
    'unreadable favorite source cannot replace remote likes with empty snapshot',
    () async {
      final prefs = _Preferences()..failRead = true;
      final cloud = _Cloud();
      final app = _app(prefs, cloud: cloud);
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteRankingSourceReady, isFalse);
      expect(cloud.uploads, 0);
      expect(await app.favorites.toggleFavorite(_game('a')), isFalse);
      prefs.failRead = false;
      prefs.favorites = [_record('a')];
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteRankingSourceReady, isTrue);
      expect(cloud.ballots.values.single.games, ['a']);
    },
  );

  test(
    'corrupt statistics cache is retained, with real local counts and retry',
    () async {
      final prefs = _Preferences()
        ..cache = '{broken'
        ..favorites = [_record('a')];
      final cloud = _Cloud();
      final app = _app(prefs, cloud: cloud);
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteStatistics.loadError, isNotNull);
      expect(app.rankings.favoriteStatistics.count('a'), 1);
      expect(prefs.cache, '{broken');
      expect(cloud.uploads, 0);
      prefs.cache = null;
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteStatistics.loadError, isNull);
      expect(cloud.ballots.values.single.games, ['a']);
    },
  );

  test(
    'cache save failure preserves the previously stored statistics',
    () async {
      final prefs = _Preferences();
      final cloud = _Cloud();
      final app = _app(prefs, cloud: cloud);
      await app.rankings.refreshFavoriteRankings();
      final oldCache = prefs.cache;
      prefs.failCacheWrite = true;
      expect(await app.favorites.toggleFavorite(_game('a')), isTrue);
      await app.rankings.favoriteStatistics.sync();
      expect(app.rankings.favoriteStatistics.count('a'), 1);
      expect(
        app.rankings.favoriteStatistics.status,
        GameVoteSyncStatus.pending,
      );
      expect(prefs.cache, oldCache);
      prefs.failCacheWrite = false;
      await app.rankings.favoriteStatistics.sync();
      expect(cloud.ballots.values.single.games, ['a']);
    },
  );

  test(
    'want-to-play ballots and duplicate device files cannot inflate likes',
    () async {
      final cloud = _Cloud()
        ..ballots['one'] = _ballot(_otherId, ['a'])
        ..ballots['duplicate'] = _ballot(_otherId, ['a'])
        ..ballots['campaign'] = GameVoteBallot(
          deviceId: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          games: ['a', 'b'],
        );
      final app = _app(_Preferences(), cloud: cloud);
      await app.rankings.refreshFavoriteRankings();
      expect(app.rankings.favoriteStatistics.count('a'), 1);
      expect(app.rankings.favoriteStatistics.count('b'), 0);
      expect(
        () => GameVoteBallot.decode(
          cloud.ballots['campaign']!.encode(),
          namespace: _namespace,
        ),
        throwsFormatException,
      );
      expect(
        () => GameVoteBallot.decode(_ballot(_otherId, ['a']).encode()),
        throwsFormatException,
      );
      expect(
        GameVoteBallot.decode(
          _ballot(_otherId, List.generate(300, (i) => 'game-$i')).encode(),
          namespace: _namespace,
        ).games,
        hasLength(300),
      );
    },
  );

  test(
    'malformed or partially invalid persisted favorites are preserved for retry',
    () async {
      final prefs = await SharedPreferences.getInstance();
      for (final raw in [
        '{broken',
        '{"records":[{"gameSlug":"a","createdAt":"2026-01-01"},{}]}',
      ]) {
        await prefs.setString('favorite_games_v1', raw);
        await expectLater(
          PreferencesService().loadFavoriteGames(),
          throwsFormatException,
        );
        expect(prefs.getString('favorite_games_v1'), raw);
      }
      await PreferencesService().saveFavoriteGames([_record('a')]);
      expect(
        (await PreferencesService().loadFavoriteGames()).single.gameSlug,
        'a',
      );
    },
  );

  testWidgets(
    'ranking page fits narrow/wide layouts and opens the selected game',
    (tester) async {
      final app = _app(
        _Preferences()..favorites = [_record('a'), _record('b')],
      );
      await app.catalog.reloadGames();
      await app.rankings.refreshFavoriteRankings();
      GameInfo? opened;
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final width in [320.0, 390.0, 1280.0]) {
        await tester.binding.setSurfaceSize(Size(width, 800));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: app,
            child: MaterialApp(
              key: UniqueKey(),
              theme: width >= 1000
                  ? buildDesktopTheme()
                  : AppTheme.buildTheme(app.palette),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: GameRankingScreen(onOpenGame: (game) => opened = game),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('ranking-game-a')), findsOneWidget);
        expect(find.text('1 次喜欢'), findsNWidgets(2));
        expect(find.text('0 次喜欢'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('ranking-game-b')));
        expect(opened?.slug, 'b');
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'mobile ranking uses real covers with crown ranks and proportional bars',
    (tester) async {
      addTearDown(rootBundle.clear);
      final cloud = _Cloud();
      final app = _app(
        _Preferences(),
        cloud: cloud,
        manifests: FixtureGameManifestService(),
      );
      await tester.runAsync(app.catalog.reloadGames);
      final games = app.games.take(7).toList();
      const counts = [128, 96, 74, 58, 46, 38, 32];
      for (var voter = 1; voter <= 128; voter++) {
        final id = voter.toRadixString(16).padLeft(32, '0');
        cloud.ballots[id] = _ballot(id, [
          for (var i = 0; i < games.length; i++)
            if (voter <= counts[i]) games[i].slug,
        ]);
      }
      await app.rankings.refreshFavoriteRankings();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const capture = ValueKey('mobile-ranking-capture');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: MaterialApp(
            theme: AppTheme.buildTheme(app.palette),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(size: const Size(390, 844)),
              child: child!,
            ),
            home: RepaintBoundary(
              key: capture,
              child: GameRankingScreen(onOpenGame: (_) {}, onBack: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future.wait([
          for (final game in games)
            precacheImage(
              FileImage(File(game.coverAssetPath)),
              tester.element(find.byKey(capture)),
            ),
        ]),
      );
      await tester.pumpAndSettle();
      final medals = tester
          .widgetList<RankingMedal>(find.byType(RankingMedal))
          .toList();
      expect(medals.every((m) => m.crownOnly), isTrue);
      expect(medals.where((m) => m.decorated).length, 3);
      expect(
        tester
            .widget<FractionallySizedBox>(
              find.byKey(ValueKey('ranking-fill-${games[1].slug}')),
            )
            .widthFactor,
        0.75,
      );
      expect(tester.takeException(), isNull);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(capture),
      );
      await tester.runAsync(() async {
        final rendered = await boundary.toImage(pixelRatio: 2);
        final bytes = await rendered.toByteData(format: ImageByteFormat.png);
        rendered.dispose();
        final output = File('tmp/mobile-ranking-reference.png');
        await output.parent.create(recursive: true);
        await output.writeAsBytes(bytes!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final width in [320.0, 390.0, 1280.0]) {
    testWidgets(
      'ranking read error has one retry and does not invent zero counts at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final prefs = _Preferences()..failRead = true;
        final app = _app(prefs);
        await app.catalog.reloadGames();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: app,
            child: MaterialApp(
              theme: AppTheme.buildTheme(app.palette),
              home: GameRankingScreen(onOpenGame: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('暂时无法加载喜欢榜'), findsOneWidget);
        expect(find.byKey(const ValueKey('ranking-refresh')), findsNothing);
        expect(find.byKey(const ValueKey('ranking-status')), findsNothing);
        expect(find.byKey(const ValueKey('ranking-game-a')), findsNothing);
        expect(find.text('0 次喜欢'), findsNothing);
        expect(find.text('重试'), findsOneWidget);
        prefs.failRead = false;
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(find.text('0 次喜欢'), findsNWidgets(3));
        expect(find.text('暂时无法加载喜欢榜'), findsNothing);
        for (final badge in tester.widgetList<RankingMedal>(
          find.byType(RankingMedal),
        )) {
          expect(badge.decorated, isFalse);
        }
        expect(
          tester
              .widget<FractionallySizedBox>(
                find.byKey(const ValueKey('ranking-fill-a')),
              )
              .widthFactor,
          0,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'one page retry repairs missing catalog and statistics together at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final manifests = _Manifests()..fail = true;
        final app = _app(_Preferences(), manifests: manifests);
        await app.catalog.retryGameCatalog();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: app,
            child: MaterialApp(
              theme: AppTheme.buildTheme(app.palette),
              home: GameRankingScreen(onOpenGame: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('重试'), findsOneWidget);
        expect(find.text('暂时无法加载喜欢榜'), findsOneWidget);
        expect(find.text('暂时无法加载桌游资料'), findsNothing);
        expect(find.byKey(const ValueKey('ranking-refresh')), findsNothing);
        expect(find.byKey(const ValueKey('ranking-status')), findsNothing);
        final attempts = manifests.loads;
        manifests.fail = false;
        await tester.tap(find.byKey(const ValueKey('ranking-retry')));
        await tester.pumpAndSettle();
        expect(manifests.loads, greaterThan(attempts));
        expect(find.byKey(const ValueKey('ranking-game-a')), findsOneWidget);
        expect(find.byKey(const ValueKey('ranking-retry')), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'failed refresh preserves a real snapshot and has one refresh action',
    (tester) async {
      final cloud = _Cloud()..ballots['one'] = _ballot(_otherId, ['a']);
      final app = _app(_Preferences(), cloud: cloud);
      await app.catalog.reloadGames();
      await app.rankings.refreshFavoriteRankings();
      cloud.fail = true;
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: MaterialApp(
            theme: AppTheme.buildTheme(app.palette),
            home: GameRankingScreen(onOpenGame: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ranking-game-a')), findsOneWidget);
      expect(find.text('1 人收藏'), findsOneWidget);
      expect(find.text('更新未完成，显示上次排名'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      expect(find.byKey(const ValueKey('ranking-refresh')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ranking-status-dismiss')));
      await tester.pumpAndSettle();
      expect(find.text('更新未完成，显示上次排名'), findsNothing);
      expect(find.text('1 人收藏'), findsOneWidget);
      cloud.fail = false;
      await tester.tap(find.byKey(const ValueKey('ranking-refresh')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ranking-status')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'public stream failure does not invalidate a successful aggregate read',
    (tester) async {
      final cloud = _Cloud()..ballots['one'] = _ballot(_otherId, ['a']);
      final app = _app(_Preferences(), cloud: cloud);
      var reconnects = 0;
      app.rankings.configureAccountReactions(
        error: () => 'stream offline',
        recoverRealtime: () async {
          ++reconnects;
        },
      );
      await app.catalog.reloadGames();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: MaterialApp(
            theme: AppTheme.buildTheme(app.palette),
            home: GameRankingScreen(onOpenGame: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 人收藏'), findsOneWidget);
      expect(find.text('实时更新暂不可用'), findsOneWidget);
      expect(find.text('暂时无法加载喜欢榜'), findsNothing);
      expect(reconnects, 1);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('实时更新暂不可用'), findsNothing);
      expect(find.text('1 人收藏'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('zero-count catalog stays readable in every theme and layout', (
    tester,
  ) async {
    final app = _app(_Preferences());
    await app.catalog.reloadGames();
    await app.rankings.refreshFavoriteRankings();
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final palette in [
      PaletteRegistry.warmwoodStudy,
      PaletteRegistry.spatialCinema,
    ]) {
      for (final width in [320.0, 760.0, 2560.0]) {
        await tester.binding.setSurfaceSize(Size(width, 900));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: app,
            child: MaterialApp(
              key: UniqueKey(),
              theme: AppTheme.buildTheme(palette),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: GameRankingScreen(onOpenGame: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('0 次喜欢'), findsNWidgets(3));
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('public counts drive proportional bars, including zero games', (
    tester,
  ) async {
    final cloud = _Cloud()
      ..ballots['one'] = _ballot(_otherId, ['a', 'b'])
      ..ballots['two'] = _ballot('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', ['a']);
    final app = _app(_Preferences(), cloud: cloud);
    await app.catalog.reloadGames();
    await app.rankings.refreshFavoriteRankings();
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app,
        child: MaterialApp(
          theme: buildDesktopTheme(),
          home: GameRankingScreen(onOpenGame: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 人收藏'), findsOneWidget);
    expect(find.text('1 人收藏'), findsOneWidget);
    expect(find.text('0 人收藏'), findsOneWidget);
    for (final item in {'a': 1.0, 'b': 0.5, 'c': 0.0}.entries) {
      expect(
        tester
            .widget<FractionallySizedBox>(
              find.byKey(ValueKey('ranking-fill-${item.key}')),
            )
            .widthFactor,
        item.value,
      );
    }
    expect(
      tester.getSize(find.byKey(const ValueKey('ranking-game-a'))).width,
      greaterThan(1100),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'desktop ranking navigation works while sidebar keeps its existing entries',
    (tester) async {
      final app = _app(_Preferences()..favorites = [_record('a')]);
      await app.catalog.reloadGames();
      await app.rankings.refreshFavoriteRankings();
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: MaterialApp(
            theme: buildDesktopTheme(),
            home: DesktopWorkspace(initialPage: 'rankings', onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final sidebar = find.byType(DesktopSidebar);
      expect(sidebar, findsOneWidget);
      expect(
        find.descendant(of: sidebar, matching: find.text('排行榜')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('ranking-game-a')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('game-ranking-screen')), findsNothing);
      await tester.tap(find.byTooltip('返回喜欢榜'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ranking-game-a')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

GameManifest _manifest(String slug, {String score = '1.0'}) =>
    catalogGameFixture({
      'id': slug,
      'slug': slug,
      'score': score,
      'locales': {
        'zhHans': {'title': slug},
        'en': {'title': slug},
      },
    });
GameInfo _game(String slug, {String score = '1.0'}) =>
    _manifest(slug, score: score).toGameInfo(AppLanguage.zhHans);
FavoriteGameRecord _record(String slug) =>
    FavoriteGameRecord(gameSlug: slug, createdAt: DateTime.utc(2026, 1, 1));
GameVoteBallot _ballot(String id, Iterable<String> games) =>
    GameVoteBallot(deviceId: id, games: games, namespace: _namespace);

ProviderContainer _app(
  _Preferences prefs, {
  _Cloud? cloud,
  RemoteGameVoteStore? Function()? remote,
  String? Function()? scope,
  GameManifestService? manifests,
}) {
  late final ProviderContainer app;
  app = createTestWorkspace(
    preferencesService: prefs,
    aiService: _UnusedAiService(),
    gameManifestService: manifests ?? _Manifests(),
    remoteAssetService: EmptyFileCache(),
    speechService: SpeechService(),
    ttsService: TtsService(),
    favoriteRemoteProvider: remote == null && cloud == null
        ? null
        : () {
            final result = remote?.call() ?? _Remote(cloud!, 'shared');
            if (result is _Remote) {
              result.target = () => app.rankings.favoriteStatistics;
            }
            return result;
          },
    favoriteScopeProvider: scope,
  );
  addTearDown(app.dispose);
  return app;
}

class _UnusedAiService extends Fake implements AiService {}

class _Manifests extends GameManifestService {
  bool fail = false;
  int loads = 0;
  @override
  Future<List<GameManifest>> loadEnabledGames({
    required RemoteAssetService remoteAssetService,
    List<AssetSourceConfig> sources = const [],
    bool preferRemote = false,
  }) async {
    ++loads;
    if (fail) throw StateError('Catalog unavailable');
    return [_manifest('a'), _manifest('b'), _manifest('c')];
  }
}

class _Preferences extends PreferencesService {
  List<FavoriteGameRecord> favorites = [];
  String? cache;
  bool failRead = false;
  bool failWrite = false;
  bool failCacheWrite = false;
  Completer<void>? saveGate;
  @override
  Future<List<FavoriteGameRecord>> loadFavoriteGames() async {
    if (failRead) throw const FormatException('Corrupt source');
    return List.of(favorites);
  }

  @override
  Future<void> saveFavoriteGames(Iterable<FavoriteGameRecord> records) async {
    if (saveGate != null) await saveGate!.future;
    if (failWrite) throw StateError('Storage unavailable');
    favorites = records.toList();
  }

  @override
  Future<String?> loadFavoriteRankingCache() async => cache;
  @override
  Future<void> saveFavoriteRankingCache(String value) async {
    if (failCacheWrite) throw StateError('Cache unavailable');
    cache = value;
  }
}

class _Cloud {
  final ballots = <String, GameVoteBallot>{};
  bool fail = false;
  int uploads = 0;
  Completer<void>? readGate;
}

class _Remote implements RemoteGameVoteStore {
  _Remote(this.cloud, this.scope);
  final _Cloud cloud;
  late GameVoteService Function() target;
  @override
  bool get enabled => true;
  @override
  final String scope;
  @override
  Future<void> upload(GameVoteBallot ballot) async {
    if (cloud.fail) throw TimeoutException('Offline');
    cloud.ballots[ballot.deviceId] = ballot;
    cloud.uploads++;
  }

  @override
  Future<void> synchronize() async {
    if (cloud.fail) throw TimeoutException('Offline');
    final service = target();
    final raw = await (service.preferences as _Preferences)
        .loadFavoriteRankingCache();
    final cached = GameVoteCache.decode(raw!, namespace: service.namespace);
    final own = GameVoteBallot(
      deviceId: cached.ballot.deviceId,
      games: service.selectedGames,
      namespace: service.namespace,
    );
    await upload(own);
    if (cloud.readGate != null) await cloud.readGate!.future;
    final totals = <String, int>{};
    final seen = <String>{};
    for (final ballot in cloud.ballots.values) {
      if (ballot.namespace != service.namespace ||
          ballot.deviceId == own.deviceId ||
          !seen.add(ballot.deviceId)) {
        continue;
      }
      for (final game in ballot.games) {
        totals[game] = (totals[game] ?? 0) + 1;
      }
    }
    await service.acceptPublicCounts(scope, totals);
  }

  @override
  void close() {}
}
