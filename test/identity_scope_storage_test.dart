import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_ai_assistant/model_access.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/models/app_activity.dart';
import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/ai_run_telemetry.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/services/responses_rules_workflow.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/games/models/daily_recommendation_record.dart';
import 'package:board_game_agent/features/games/models/favorite_game_record.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/games/models/game_vote_record.dart';
import 'package:board_game_agent/features/games/models/recent_game_record.dart';
import 'package:board_game_agent/features/games/services/game_vote_service.dart';
import 'package:board_game_agent/features/games/services/remote_game_vote_store.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/community/state/comment_inbox.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/asset_fakes.dart';
import 'support/catalog_fixture.dart';
import 'support/failing_preferences_store.dart';
import 'support/memory_conversation_store.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'installer gate blocks legacy personal commands until release',
    () async {
      final app = await _app();
      final release = await app.workspace.prepareForAppUpdate();
      expect(await app.reloadServicePersonalState(), isFalse);
      expect(await app.recent.recordRecentlyViewed(app.games.first), isFalse);
      expect(
        await app.runs.sendPrompt('blocked', useGlobalMode: true),
        isFalse,
      );
      await expectLater(app.skins.checkInForSkinCoins(), throwsStateError);
      await expectLater(
        app.ai.saveAiApiConfig(app.ai.aiApiConfig),
        throwsStateError,
      );
      release();
      expect(await app.recent.recordRecentlyViewed(app.games.first), isTrue);
      expect((await app.skins.checkInForSkinCoins()).succeeded, isTrue);
    },
  );

  test('saved game conversation stays separate from active browsing', () async {
    const account = 'a';
    const conversationId = 'puerto-rico-history';
    const conversationGame = 'puerto-rico';
    final faults = _StoreFaults();
    faults.snapshots[account] = savedGameConversationSnapshot(
      conversationId: conversationId,
      gameId: conversationGame,
    );
    await PreferencesService(
      identityUserId: account,
    ).saveSelectedConversationId(conversationId);
    final app = await _app(store: _FaultStore(faults));
    final otherGames = app.games.where((game) => game.id != conversationGame);
    final first = otherGames.first;
    final second = otherGames.last;

    app.selectGame(first.id);
    await app.workspaceTransition.switchIdentityScope(account);
    expect(app.history.selectedConversationId, conversationId);
    expect(app.selectedGame.id, conversationGame);

    app.selectGame(first.id);
    expect(await app.recent.recordRecentlyViewed(first), isTrue);
    expect(
      await app.reloadServicePersonalState(reloadConversations: false),
      isTrue,
    );
    expect(app.selectedGame.id, first.id);
    expect(app.history.selectedConversationId, conversationId);

    final refreshing = app.reloadServicePersonalState();
    expect(app.personalDataIdle, isFalse);
    app.selectGame(second.id);
    expect(app.selectedGame.id, second.id);
    expect(await refreshing, isTrue);
    expect(app.selectedGame.id, second.id);
    expect(app.history.selectedConversationId, conversationId);

    await app.catalog.reloadGames();
    expect(app.selectedGame.id, second.id);
    await app.settings.setLanguage(AppLanguage.en);
    expect(app.selectedGame.id, second.id);
    expect(app.history.selectedConversationId, conversationId);

    final switching = app.workspaceTransition.switchIdentityScope('b');
    app.selectGame(first.id);
    expect(app.selectedGame.id, second.id);
    await switching;
  });

  test(
    'assistant draft survives refresh but cannot cross identity epochs',
    () async {
      final faults = _StoreFaults();
      faults.snapshots['a'] = '{"conversations":{}}';
      final app = await _app(store: _FaultStore(faults));
      await app.workspaceTransition.switchIdentityScope('a');
      app.history.openGlobalAssistant();
      final session = app.assistantSession;
      final view = session.current;
      expect(view.id, 'global');
      const draft = TextEditingValue(
        text: '第一位用户',
        selection: TextSelection.collapsed(offset: 2),
      );
      session.edit(view, draft);
      view.reading = (
        offset: 120,
        fraction: .5,
        messageId: 'x',
        hasNewContent: true,
      );
      await Future<void>.delayed(Duration.zero);
      expect(await app.reloadServicePersonalState(), isTrue);
      expect(app.history.selectedConversationId, 'global');
      expect(session.current.draft, draft);
      expect(session.current.reading?.offset, 120);
      for (final account in ['b', 'a']) {
        await app.workspaceTransition.switchIdentityScope(account);
        app.history.openGlobalAssistant();
        expect(session.current.id, 'global');
        session.edit(view, draft);
        expect(session.current.draft, TextEditingValue.empty);
        expect(session.current.reading, isNull);
      }
    },
  );

  Future<ProviderContainer> failedActivityApp(
    FailingPreferencesStore store,
  ) async {
    store.install();
    final prefs = PreferencesService();
    await prefs.saveActivities([
      AppActivity(
        id: 'unread',
        kind: AppActivityKind.info,
        title: '提示',
        message: '待保存的已读状态',
        createdAt: DateTime.utc(2026),
      ),
    ]);
    final app = await _app(preferences: prefs);
    await app.initialize();
    store.reject = (key) => key.endsWith('app_activities');
    await app.activityLog.markActivitiesRead();
    await Future<void>.delayed(Duration.zero);
    return app;
  }

  test(
    'update retries dirty activities without needing a new notification',
    () async {
      final store = FailingPreferencesStore();
      final app = await failedActivityApp(store);
      addTearDown(() => store.reject = (_) => false);
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(app.prepareForAppUpdate(), throwsStateError);
      }
      // A sync projection must not replace the pending local edit with disk's
      // older unread state while the store is still unavailable.
      await (await SharedPreferences.getInstance()).reload();
      expect(await app.reloadServicePersonalState(), isTrue);
      expect(
        app.activityLog.activities
            .singleWhere((item) => item.id == 'unread')
            .isRead,
        isTrue,
      );
      store.reject = (_) => false;
      await app.prepareForAppUpdate();
      await (await SharedPreferences.getInstance()).reload();
      final restored = await PreferencesService().loadActivities();
      expect(
        restored.singleWhere((item) => item.id == 'unread').isRead,
        isTrue,
      );
      final writes = store.attempts
          .where((key) => key.endsWith('app_activities'))
          .length;
      await app.prepareForAppUpdate();
      expect(
        store.attempts.where((key) => key.endsWith('app_activities')),
        hasLength(writes),
      );
    },
  );

  test(
    'activity handoff retries the old scope and leaves the new scope empty',
    () async {
      final store = FailingPreferencesStore();
      final app = await failedActivityApp(store);
      addTearDown(() => store.reject = (_) => false);
      await expectLater(
        app.workspaceTransition.switchIdentityScope('next'),
        throwsStateError,
      );
      expect(app.isSwitchingIdentityScope, isTrue);
      store.reject = (_) => false;
      await app.workspaceTransition.switchIdentityScope('next');
      expect(app.isSwitchingIdentityScope, isFalse);
      expect(app.activityLog.activities, isEmpty);
      await app.prepareForAppUpdate();
      await (await SharedPreferences.getInstance()).reload();
      expect(
        (await PreferencesService().loadActivities())
            .singleWhere((item) => item.id == 'unread')
            .isRead,
        isTrue,
      );
      expect(
        await PreferencesService(identityUserId: 'next').loadActivities(),
        isEmpty,
      );
    },
  );

  test('disposal retries activities after storage recovery', () async {
    final store = FailingPreferencesStore();
    final app = await failedActivityApp(store);
    addTearDown(() => store.reject = (_) => false);
    await expectLater(app.disposeServices(), throwsStateError);
    store.reject = (_) => false;
    await app.disposeServices();
    await (await SharedPreferences.getInstance()).reload();
    expect(
      (await PreferencesService().loadActivities())
          .singleWhere((item) => item.id == 'unread')
          .isRead,
      isTrue,
    );
  });
  test(
    'account switch drains cancelled knowledge preparation without waiting for late bytes',
    () async {
      final assets = _HeldPreparationAssets();
      final client = _ResponsesClient();
      final app = await _app(
        ai: _WorkflowAi(ResponsesRulesWorkflow(responsesClient: client)),
        remote: assets,
      );
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final game = app.games.firstWhere(
        (g) => g.knowledgeAssetPaths.isNotEmpty,
      );
      app.history.openGameAssistant(game.id);
      final sending = app.runs.sendPrompt('规则问题');
      await assets.started.future.timeout(const Duration(seconds: 2));
      await app.workspaceTransition
          .switchIdentityScope('next-account')
          .timeout(const Duration(seconds: 2));
      await sending;
      expect(client.requests, isEmpty);
      expect(app.identityUserId, 'next-account');
      expect(app.history.conversations, isEmpty);
      assets.release.complete([1, 2, 3]);
      await Future<void>.delayed(Duration.zero);
      expect(client.requests, isEmpty);
      expect(app.history.conversations, isEmpty);
    },
  );
  test(
    'gallery positions restore per account and survive reorder and missing images',
    () async {
      final app = await _app();
      final game = app.games.first;
      const paths = ['images/one.jpg', 'images/two.jpg', 'images/three.jpg'];
      await app.gallery.rememberGameGalleryImage(game, paths[1]);
      await app.workspaceTransition.switchIdentityScope('a');
      expect(app.gallery.gameGalleryIndex(game, paths), 0);
      await app.gallery.rememberGameGalleryImage(game, paths[2]);
      await app.workspaceTransition.switchIdentityScope('b');
      expect(app.gallery.gameGalleryIndex(game, paths), 0);
      await app.gallery.rememberGameGalleryImage(game, paths[1]);
      await app.workspaceTransition.switchIdentityScope('a');
      expect(app.gallery.gameGalleryIndex(game, paths), 2);
      await app.workspaceTransition.switchIdentityScope(null);
      expect(app.gallery.gameGalleryIndex(game, paths), 1);
      final restored = await _app();
      await restored.workspaceTransition.switchIdentityScope('a');
      expect(restored.gallery.gameGalleryIndex(game, paths), 2);
      expect(
        restored.gallery.gameGalleryIndex(game, [paths[1], paths[2], paths[0]]),
        1,
      );
      expect(
        restored.gallery.gameGalleryIndex(game, paths.take(2).toList()),
        0,
      );
    },
  );
  test('guest never displays legacy anonymous public counters', () async {
    final app = await _app();
    final slug = app.games.first.slug;
    final prefs = PreferencesService();
    await prefs.saveGameVoteCache(
      GameVoteCache(
        ballot: GameVoteBallot(
          deviceId: '0123456789abcdef0123456789abcdef',
          games: [slug],
        ),
        remoteCounts: {
          'legacy-anonymous': {slug: 99},
        },
        lastScope: 'legacy-anonymous',
      ).encode(),
    );
    await prefs.saveFavoriteRankingCache(
      GameVoteCache(
        ballot: GameVoteBallot(
          deviceId: '0123456789abcdef0123456789abcdef',
          games: [],
          namespace: GameVoteBallot.favoritesNamespace,
        ),
        remoteCounts: {
          'legacy-anonymous': {slug: 99},
        },
        lastScope: 'legacy-anonymous',
      ).encode(),
    );
    await app.rankings.gameVotes.reload();
    expect(app.rankings.gameVotes.count(slug), 1);
    expect(app.rankings.gameVotes.hasCachedRemoteCounts, isFalse);
    await app.rankings.refreshFavoriteRankings();
    expect(app.rankings.favoriteStatistics.count(slug), 0);
    expect(app.rankings.favoriteStatistics.hasCachedRemoteCounts, isFalse);
  });

  test('legacy personal preferences belong exclusively to guest', () async {
    SharedPreferences.setMockInitialValues({
      'recent_searches_v1': ['legacy guest search'],
      'selected_conversation_id': 'global',
    });
    final guest = PreferencesService();
    final a = guest.forIdentityScope('stable-a');
    final b = guest.forIdentityScope('stable-b');
    expect(await a.loadRecentSearches(), isEmpty);
    expect(await a.loadSelectedConversationId(), isNull);
    await a.saveRecentSearches(['a search']);
    await b.saveRecentSearches(['b search']);
    expect(await guest.loadRecentSearches(), ['legacy guest search']);
    expect(await a.loadRecentSearches(), ['a search']);
    expect(await b.loadRecentSearches(), ['b search']);
    expect(await guest.loadSelectedConversationId(), 'global');
    expect(await a.forIdentityScope(null).loadRecentSearches(), [
      'legacy guest search',
    ]);
  });

  test(
    'personal collections, selections and ballot caches isolate each scope',
    () async {
      final scopes = [null, 'stable-a', 'stable-b'];
      for (final id in scopes) {
        final prefs = PreferencesService(identityUserId: id);
        final label = id ?? 'guest';
        await prefs.saveFavoriteGames([
          FavoriteGameRecord(gameSlug: label, createdAt: DateTime.utc(2026)),
        ]);
        await prefs.saveRecentGames([
          RecentGameRecord(gameSlug: label, viewedAt: DateTime.utc(2026)),
        ]);
        await prefs.saveActivities([
          AppActivity(
            id: label,
            kind: AppActivityKind.info,
            title: label,
            message: label,
            createdAt: DateTime.utc(2026),
          ),
        ]);
        await prefs.saveDailyRecommendations([
          DailyRecommendationRecord(date: '2026-10-04', gameIds: [label]),
        ]);
        await prefs.saveSelectedConversationId(label);
        await prefs.saveNationalDayGameSlugs([label]);
        await prefs.saveGameVoteCache('vote-$label');
        await prefs.saveFavoriteRankingCache('favorite-$label');
        await prefs.drainPersonalWrites();
      }
      for (final id in scopes) {
        final prefs = PreferencesService(identityUserId: id);
        final label = id ?? 'guest';
        expect((await prefs.loadFavoriteGames()).single.gameSlug, label);
        expect((await prefs.loadRecentGames()).single.gameSlug, label);
        expect((await prefs.loadActivities()).single.id, label);
        expect((await prefs.loadDailyRecommendations()).single.gameIds, [
          label,
        ]);
        expect(await prefs.loadSelectedConversationId(), label);
        expect(await prefs.loadNationalDayGameSlugs(), [label]);
        expect(await prefs.loadGameVoteCache(), 'vote-$label');
        expect(await prefs.loadFavoriteRankingCache(), 'favorite-$label');
      }
    },
  );

  test('AI credentials and theme remain global', () async {
    final guest = PreferencesService();
    final a = guest.forIdentityScope('a');
    final config = AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6-luna');
    await guest.saveAiApiConfig(config);
    await guest.saveColorScheme(ColorSchemeOption.spatialCinema);
    expect((await a.loadAiApiConfig()).toJson(), config.toJson());
    expect(await a.loadColorScheme(), ColorSchemeOption.spatialCinema);
    await a.saveColorScheme(ColorSchemeOption.spatialCinema);
    expect(await guest.loadColorScheme(), ColorSchemeOption.spatialCinema);
  });

  for (final browser in [false, true]) {
    test(
      '${browser ? 'browser' : 'native'} conversation snapshots isolate accounts and retain guest path',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'identity-scope-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final guest = ConversationStore(
          directory: directory,
          browserStorage: browser,
        );
        final a = guest.forIdentityScope('../a/测试');
        final b = guest.forIdentityScope('b');
        await guest.save('{"guest":true}');
        expect(await a.load(), isNull);
        await a.save('{"account":"a"}');
        await b.save('{"account":"b"}');
        await a.save('{"account":"a-updated"}');
        expect(await guest.load(), '{"guest":true}');
        expect(await a.load(), '{"account":"a-updated"}');
        expect(await b.load(), '{"account":"b"}');
        if (!browser) {
          expect(
            await File(
              '${directory.path}/chat_conversations.json',
            ).readAsString(),
            '{"guest":true}',
          );
          final accountFolders = await Directory(
            '${directory.path}/personal_v1',
          ).list().toList();
          expect(accountFolders, hasLength(2));
          for (final folder in accountFolders) {
            expect(
              folder.uri.pathSegments.where((s) => s.isNotEmpty).last,
              matches(RegExp(r'^[a-f0-9]{64}$')),
            );
          }
        }
      },
    );
  }

  test('scope rejects empty IDs and preserves exact stable identity', () {
    expect(() => PreferencesService(identityUserId: '  '), throwsArgumentError);
    expect(
      PreferencesService.identityStorageId('A'),
      isNot(PreferencesService.identityStorageId('a')),
    );
    expect(
      PreferencesService.identityStorageId(' a'),
      isNot(PreferencesService.identityStorageId('a')),
    );
  });

  test(
    'controller switches guest A B guest without adopting personal data',
    () async {
      final app = await _app(ai: _RecordingAi());
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      app.history.openGlobalAssistant();
      await app.runs.sendPrompt('guest question', useGlobalMode: true);
      await app.searches.recordSearch('guest search');
      await app.recent.recordRecentlyViewed(app.games.first);
      await app.favorites.toggleFavorite(app.games.first);
      final guestConversation = app.history.selectedConversationId;
      app.runs.setAiRunExpandedForContext(useGlobalMode: true, expanded: true);
      await app.workspaceTransition.switchIdentityScope('a');
      expect(app.identityUserId, 'a');
      expect(app.favorites.favoriteCount, 0);
      expect(app.searches.items, isEmpty);
      expect(app.recent.items, isEmpty);
      expect(app.activityLog.activities, isEmpty);
      expect(app.history.conversations, isEmpty);
      expect(app.history.selectedConversationId, isNull);
      expect(app.runs.aiRunExpandedForContext(useGlobalMode: true), isNull);
      expect(app.runs.aiRunEventsForContext(useGlobalMode: true), isEmpty);
      await app.searches.recordSearch('a search');
      await app.history.createConversation(useGlobalMode: true);
      await app.runs.sendPrompt('account A question', useGlobalMode: true);
      final aConversation = app.history.selectedConversationId;
      await app.workspaceTransition.switchIdentityScope('b');
      expect(app.searches.items, isEmpty);
      expect(app.history.conversations, isEmpty);
      await app.searches.recordSearch('b search');
      await app.workspaceTransition.switchIdentityScope('a');
      expect(app.searches.items.single.query, 'a search');
      expect(app.history.selectedConversationId, aConversation);
      await app.workspaceTransition.switchIdentityScope(null);
      expect(app.favorites.favoriteCount, 1);
      expect(app.searches.items.single.query, 'guest search');
      expect(app.recent.items, hasLength(1));
      expect(app.history.selectedConversationId, guestConversation);
    },
  );

  test(
    'transition drains a queued personal write and rejects new mutations',
    () async {
      final prefs = _HeldPreferences();
      final app = await _app(preferences: prefs);
      final write = app.searches.recordSearch('old guest write');
      await prefs.started.future;
      final switchScope = app.workspaceTransition.switchIdentityScope('a');
      expect(app.isSwitchingIdentityScope, isTrue);
      expect(await app.searches.recordSearch('during transition'), isFalse);
      expect(await app.favorites.toggleFavorite(app.games.first), isFalse);
      prefs.release.complete();
      expect(await write, isTrue);
      await switchScope;
      expect(app.searches.items, isEmpty);
      expect(await PreferencesService().loadRecentSearches(), [
        'old guest write',
      ]);
      expect(
        await PreferencesService(identityUserId: 'a').loadRecentSearches(),
        isEmpty,
      );
    },
  );

  test(
    'cancel abort-ignoring stream and buffered delta before next account',
    () async {
      final ai = _StreamingAi();
      final app = await _app(ai: ai);
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      app.history.openGlobalAssistant();
      final send = app.runs.sendPrompt('guest question', useGlobalMode: true);
      await ai.started.future;
      ai.events.add(const BoardGameAiStreamEvent(delta: 'old buffered delta'));
      await Future<void>.delayed(Duration.zero);
      await app.workspaceTransition.switchIdentityScope('a');
      await send;
      expect(ai.aborted, isTrue);
      ai.events.add(const BoardGameAiStreamEvent(delta: 'late old output'));
      await ai.events.close();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(app.history.conversations, isEmpty);
      expect(app.activityLog.activities, isEmpty);
      expect(app.runs.aiRunEventsForContext(useGlobalMode: true), isEmpty);
      expect(
        await ConversationStore(
          browserStorage: true,
          identityUserId: 'a',
        ).load(),
        isNull,
      );
    },
  );

  test(
    'speech callbacks from an old account cannot update the next account',
    () async {
      final speech = _Speech();
      final app = await _app(speech: speech);
      final recognized = <String>[];
      await app.voice.startListening(onRecognizedText: recognized.add);
      speech.result!('guest words');
      expect(recognized, ['guest words']);
      await app.workspaceTransition.switchIdentityScope('a');
      speech.result!('stale words');
      speech.level!(12);
      expect(recognized, ['guest words']);
      expect(app.voice.isListening, isFalse);
      expect(app.voice.speechLevel, 0);
      expect(speech.cancels, greaterThanOrEqualTo(2));
    },
  );

  test(
    'identity transition still drains delayed provider cancellation before reloading',
    () async {
      final cleanup = Completer<void>();
      var cancellations = 0;
      final ai = _StreamingAi(
        onCancel: () {
          cancellations++;
          return cleanup.future;
        },
      );
      final app = await _app(ai: ai);
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final response = app.runs.sendPrompt(
        'guest pending cleanup',
        useGlobalMode: true,
      );
      await ai.started.future;
      var switched = false;
      final transition = app.workspaceTransition
          .switchIdentityScope('a')
          .then((_) => switched = true);
      await response;
      await Future<void>.delayed(Duration.zero);
      expect(cancellations, 1);
      expect(switched, isFalse);
      expect(app.identityUserId, isNull);
      expect(app.isSwitchingIdentityScope, isTrue);
      expect(
        await app.searches.recordSearch('blocked during cleanup'),
        isFalse,
      );
      cleanup.complete();
      await transition;
      expect(app.identityUserId, 'a');
      expect(app.history.conversations, isEmpty);
      expect(app.searches.items, isEmpty);
      expect(app.isSwitchingIdentityScope, isFalse);
    },
  );

  test(
    'account ballots stay local and guest remote provider returns on logout',
    () async {
      final prefs = PreferencesService();
      var remoteRequests = 0;
      final votes = GameVoteService(
        preferences: prefs,
        remoteProvider: () {
          remoteRequests++;
          return null;
        },
      );
      final app = await _app(
        preferences: prefs,
        votes: votes,
        favoriteProvider: () {
          remoteRequests++;
          return null;
        },
      );
      await app.workspaceTransition.switchIdentityScope('a');
      expect(app.rankings.anonymousReactionPublishingEnabled, isFalse);
      expect(app.rankings.identityReactionSyncNotice, isNotNull);
      await app.rankings.gameVotes.load();
      final game = app.games.first;
      await app.rankings.gameVotes.toggle(game.slug);
      await app.rankings.gameVotes.sync();
      await app.favorites.toggleFavorite(game);
      await app.rankings.favoriteStatistics.sync();
      expect(app.rankings.gameVotes.status, GameVoteSyncStatus.localOnly);
      expect(
        app.rankings.favoriteStatistics.status,
        GameVoteSyncStatus.localOnly,
      );
      expect(remoteRequests, 0);
      await app.workspaceTransition.switchIdentityScope('b');
      await app.rankings.gameVotes.load();
      expect(app.rankings.gameVotes.hasVoted(game.slug), isFalse);
      expect(app.favorites.favoriteCount, 0);
      await app.workspaceTransition.switchIdentityScope(null);
      await app.rankings.gameVotes.sync();
      expect(app.rankings.gameVotes.hasVoted(game.slug), isFalse);
      expect(app.rankings.anonymousReactionPublishingEnabled, isTrue);
      expect(remoteRequests, greaterThan(0));
    },
  );

  test(
    'concurrent transitions serialize and end in the requested final scope',
    () async {
      final app = await _app();
      await Future.wait([
        app.workspaceTransition.switchIdentityScope('a'),
        app.workspaceTransition.switchIdentityScope('b'),
      ]);
      expect(app.identityUserId, 'b');
      expect(app.isSwitchingIdentityScope, isFalse);
    },
  );

  test(
    'local answer failure blocks update and reload, then a retry survives reconstruction',
    () async {
      final faults = _StoreFaults();
      final ai = _SavingAi(onStart: () => faults.failWrites = true);
      final app = await _app(store: _FaultStore(faults), ai: ai);
      addTearDown(() => faults.failWrites = false);
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await app.runs.sendPrompt('必须留存的提问', useGlobalMode: true);
      expect(ai.calls, 1);
      await expectLater(
        app.prepareForAppUpdate(),
        throwsA(isA<ConversationSaveException>()),
      );
      expect(app.history.hasUnsavedConversations, isTrue);
      expect(app.history.conversationSaveError, isNotNull);
      final before = app.history
          .messagesForContext(useGlobalMode: true)
          .map((message) => message.text)
          .toList();
      expect(await app.reloadServicePersonalState(), isFalse);
      expect(
        app.history
            .messagesForContext(useGlobalMode: true)
            .map((message) => message.text)
            .toList(),
        before,
      );
      faults.failWrites = false;
      await app.prepareForAppUpdate();
      expect(app.history.hasUnsavedConversations, isFalse);
      expect(app.history.conversationSaveError, isNull);
      expect(faults.snapshots[null], contains('已保存的回答'));
      final restored = await _app(store: _FaultStore(faults));
      await restored.initialize();
      expect(
        restored.history
            .messagesForContext(useGlobalMode: true)
            .map((message) => message.text),
        containsAll(['必须留存的提问', '已保存的回答']),
      );
    },
  );

  test(
    'rejected and stale retries preserve the question and retry entry',
    () async {
      final faults = _StoreFaults()..failWrites = true;
      final ai = _SavingAi();
      final app = await _app(store: _FaultStore(faults), ai: ai);
      addTearDown(() => faults.failWrites = false);
      app.history.openGlobalAssistant();
      final config = app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna');
      await app.ai.saveAiApiConfig(config);
      await app.runs.sendPrompt('重试保留原问题', useGlobalMode: true);
      faults.failWrites = false;
      await app.prepareForAppUpdate();
      final original = app.history
          .messagesForContext(useGlobalMode: true)
          .toList();
      Object? stored() => jsonDecode(
        faults.snapshots[null]!,
      )['conversations']['global']['messages'];
      final snapshot = stored();
      expect(original.last.canRetry, isTrue);
      for (final invalidModel in [true, false]) {
        await app.ai.saveAiApiConfig(
          invalidModel ? config.copyWith(model: '') : config,
        );
        faults.rejectPrompt = !invalidModel;
        await app.runs.retryMessage(original.last, useGlobalMode: true);
        expect(
          app.history.messagesForContext(useGlobalMode: true),
          orderedEquals(original),
        );
        expect(ai.calls, 0);
        await app.prepareForAppUpdate();
        expect(stored(), snapshot);
      }
      faults.rejectPrompt = false;
      final session = app.assistantSession;
      session.edit(session.current, const TextEditingValue(text: '未发送的草稿'));
      await Future.wait([
        session.submit(retry: original.last, useGlobalMode: true),
        session.submit(retry: original.last, useGlobalMode: true),
      ]);
      await app.runs.retryMessage(original.last, useGlobalMode: true);
      expect(session.current.draft.text, '未发送的草稿');
      expect(ai.calls, 1);
      final result = app.history.messagesForContext(useGlobalMode: true);
      expect(result.first.id, original.first.id);
      expect(result, hasLength(2));
    },
  );

  test(
    'submission guards retain a newer draft and cancel before a blocked write finishes',
    () async {
      final store = _HeldConversationStore();
      final ai = _SavingAi();
      final app = await _app(store: store, ai: ai);
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final session = app.assistantSession;
      final view = session.current;
      session.edit(view, const TextEditingValue(text: '只发送一次'));
      final pending = session.submit(useGlobalMode: true);
      await store.started.future;
      const newer = TextEditingValue(
        text: '下一条',
        selection: TextSelection.collapsed(offset: 1),
      );
      session.edit(view, newer);
      await session.submit(useGlobalMode: true);
      await Future.wait([
        session.cancel(useGlobalMode: true),
        session.cancel(useGlobalMode: true),
      ]);
      store.release.complete();
      await pending;
      expect(ai.calls, 0);
      expect(app.runs.isSendingForContext(useGlobalMode: true), isFalse);
      expect(
        app.history.messagesForContext(useGlobalMode: true).single.text,
        '只发送一次',
      );
      expect(view.draft, newer);
      await session.submit(useGlobalMode: true);
      expect(ai.calls, 1);
      expect(view.draft.text, isEmpty);
    },
  );

  test(
    'draft rejection restores the exact selection unless a new edit wins',
    () async {
      final faults = _StoreFaults()..rejectPrompt = true;
      final app = await _app(store: _FaultStore(faults));
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final session = app.assistantSession;
      final view = session.current;
      const draft = TextEditingValue(
        text: '  原问题  ',
        selection: TextSelection(baseOffset: 5, extentOffset: 2),
      );
      session.edit(view, draft);
      expect(
        await session.submit(useGlobalMode: true),
        app.copy.aiPromptCannotSave,
      );
      expect(view.draft, draft);
      final rejected = session.submit(useGlobalMode: true);
      session.edit(view, const TextEditingValue(text: '新输入'));
      await rejected;
      expect(view.draft.text, '新输入');
      expect(app.history.messagesForContext(useGlobalMode: true), isEmpty);
    },
  );

  test(
    'failed user commit never starts a model and remains recoverable',
    () async {
      final faults = _StoreFaults()..failWrites = true;
      final ai = _SavingAi();
      final app = await _app(store: _FaultStore(faults), ai: ai);
      addTearDown(() => faults.failWrites = false);
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await app.runs.sendPrompt('尚未提交的问题', useGlobalMode: true);
      expect(ai.calls, 0);
      expect(
        app.history.messagesForContext(useGlobalMode: true).first.text,
        '尚未提交的问题',
      );
      expect(
        app.history.messagesForContext(useGlobalMode: true).last.text,
        contains('未发送给模型'),
      );
      await expectLater(
        app.prepareForAppUpdate(),
        throwsA(isA<ConversationSaveException>()),
      );
      faults.failWrites = false;
      await app.runs.retryMessage(
        app.history.messagesForContext(useGlobalMode: true).last,
        useGlobalMode: true,
      );
      await app.prepareForAppUpdate();
      expect(ai.calls, 1);
      expect(
        app.history
            .messagesForContext(useGlobalMode: true)
            .where((message) => message.role == ChatRole.user),
        hasLength(1),
      );
      expect(app.history.conversationSaveError, isNull);
    },
  );

  test(
    'model invocation waits for acknowledgement of the durable user input',
    () async {
      final store = _HeldConversationStore();
      final ai = _SavingAi(
        onStart: () => expect(store.value, contains('先本机提交')),
      );
      final app = await _app(store: store, ai: ai);
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final send = app.runs.sendPrompt('先本机提交', useGlobalMode: true);
      await store.started.future;
      expect(ai.calls, 0);
      await expectLater(app.prepareForAppUpdate(), throwsStateError);
      store.release.complete();
      await send;
      expect(ai.calls, 1);
      await app.prepareForAppUpdate();
    },
  );

  test(
    'PowerSync inbox tracks reads and is detached when the account changes',
    () async {
      final directory = await Directory.systemTemp.createTemp('board-inbox-');
      final db = PowerSyncDatabase(
        schema: boardPersonalSchema,
        path: '${directory.path}/inbox.sqlite',
      );
      await db.initialize();
      final store = BoardPersonalStore(database: db, datasetId: 'inbox-user');
      addTearDown(() async {
        await store.close();
        await directory.delete(recursive: true);
      });
      final app = await _app();
      await app.workspaceTransition.switchIdentityScope(
        'inbox-user',
        personalStore: store,
      );
      final received = Completer<void>(), read = Completer<void>();
      final watch = app.listen(commentInboxProvider, (_, snapshot) {
        final rows = snapshot.value;
        if (rows == null || rows.isEmpty) return;
        if (rows.single.unread && !received.isCompleted) received.complete();
        if (!rows.single.unread && !read.isCompleted) read.complete();
      });
      addTearDown(watch.close);
      await db.execute(
        '''INSERT INTO community_notifications
      (id,comment_id,game_slug,kind,actor_name,excerpt,created_at)
      VALUES ('n','comment','cabo','mention','小明','你好','2026-12-25T01:00:00Z')''',
      );
      await received.future.timeout(const Duration(seconds: 5));
      expect(app.read(unreadCommentCountProvider), 1);
      await db.execute(
        "UPDATE community_notifications SET read_at='2026-12-25T02:00:00Z' WHERE id='n'",
      );
      await read.future.timeout(const Duration(seconds: 5));
      expect(app.read(unreadCommentCountProvider), 0);
      await app.workspaceTransition.switchIdentityScope('other');
      expect(app.read(commentInboxProvider).value, isEmpty);
    },
  );

  test(
    'real SQLite rollback blocks update, and pending offline uploads do not block retry',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'board-durability-test-',
      );
      final db = PowerSyncDatabase(
        schema: boardPersonalSchema,
        path: '${directory.path}/personal.sqlite',
      );
      await db.initialize();
      final store = BoardPersonalStore(
        database: db,
        datasetId: 'personal-board-test',
      );
      addTearDown(() async {
        await store.close();
        await directory.delete(recursive: true);
      });
      final ai = _SavingAi(
        onStart: () async {
          expect(
            (await store.records(
              'messages',
            )).where((row) => row['role'] == 'user'),
            hasLength(1),
          );
          await db.execute(
            "CREATE TRIGGER fail_answer_write INSTEAD OF INSERT ON messages WHEN NEW.role = 'assistant' AND NEW.content <> '' BEGIN SELECT RAISE(ABORT, 'injected local rollback'); END",
          );
        },
      );
      final app = await _app(ai: ai);
      await app.workspaceTransition.switchIdentityScope(
        'sqlite-user',
        personalStore: store,
      );
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await app.runs.sendPrompt('真实事务提问', useGlobalMode: true);
      await expectLater(
        app.prepareForAppUpdate(),
        throwsA(isA<ConversationSaveException>()),
      );
      expect(
        (await store.records('messages')).map((row) => row['content']),
        isNot(contains('已保存的回答')),
      );
      await db.execute('DROP TRIGGER fail_answer_write');
      await app.history.retryConversationSave();
      await app.prepareForAppUpdate();
      expect(
        (await store.records('messages')).map((row) => row['content']),
        contains('已保存的回答'),
      );
      expect(
        await db.getCrudBatch(),
        isNotNull,
      ); // no network/upload acknowledgement
      final restored = await _app();
      await restored.workspaceTransition.switchIdentityScope(
        'sqlite-user',
        personalStore: store,
      );
      expect(
        restored.history
            .messagesForContext(useGlobalMode: true)
            .map((message) => message.text),
        containsAll(['真实事务提问', '已保存的回答']),
      );
    },
  );

  test(
    'oversized UTF-8 and invalid input are rejected before SQLite or a model request',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'board-input-validation-test-',
      );
      final db = PowerSyncDatabase(
        schema: boardPersonalSchema,
        path: '${directory.path}/personal.sqlite',
      );
      await db.initialize();
      final store = BoardPersonalStore(
        database: db,
        datasetId: 'personal-board-test',
      );
      addTearDown(() async {
        await store.close();
        await directory.delete(recursive: true);
      });
      final ai = _SavingAi();
      final app = await _app(ai: ai);
      await app.workspaceTransition.switchIdentityScope(
        'sqlite-user',
        personalStore: store,
      );
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      for (final prompt in ['x' * 500000, '中' * 170000, 'invalid\u0000text']) {
        expect(await app.runs.sendPrompt(prompt, useGlobalMode: true), isFalse);
        expect(app.runs.lastPromptSaveError, isNotNull);
      }
      expect(ai.calls, 0);
      expect(app.history.messagesForContext(useGlobalMode: true), isEmpty);
      expect(await store.records('messages'), isEmpty);
      await app.runs.sendPrompt('可以正常保存', useGlobalMode: true);
      await app.prepareForAppUpdate();
      expect(ai.calls, 1);
      expect(app.runs.lastPromptSaveError, isNull);
    },
  );

  test(
    'service disposal reports local durability failure and still releases AI',
    () async {
      final faults = _StoreFaults();
      final ai = _SavingAi(onStart: () => faults.failWrites = true);
      final app = await _app(store: _FaultStore(faults), ai: ai);
      addTearDown(() => faults.failWrites = false);
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await app.runs.sendPrompt('退出前尚未保存', useGlobalMode: true);
      await expectLater(
        app.disposeServices(),
        throwsA(isA<ConversationSaveException>()),
      );
      expect(ai.disposed, isTrue);
      faults.failWrites = false;
      await app.history.retryConversationSave();
      expect(faults.snapshots[null], contains('已保存的回答'));
    },
  );

  test(
    'failed conversation drain keeps old scope locked and supports retry',
    () async {
      final faults = _StoreFaults()..failWrites = true;
      final app = await _app(store: _FaultStore(faults), ai: _RecordingAi());
      app.history.openGlobalAssistant();
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await app.runs.sendPrompt('必须保存的真实提问', useGlobalMode: true);
      await expectLater(
        app.workspaceTransition.switchIdentityScope('a'),
        throwsStateError,
      );
      expect(app.identityUserId, isNull);
      expect(app.isSwitchingIdentityScope, isTrue);
      expect(await app.searches.recordSearch('blocked'), isFalse);
      faults.failWrites = false;
      await app.workspaceTransition.switchIdentityScope('a');
      expect(app.identityUserId, 'a');
      expect(app.isSwitchingIdentityScope, isFalse);
      expect(faults.snapshots[null], contains('global'));
      expect(app.history.conversations, isEmpty);
    },
  );

  test(
    'failed target reload clears old personal state and supports another scope',
    () async {
      final faults = _StoreFaults()..failReadScope = 'a';
      final app = await _app(store: _FaultStore(faults));
      await app.searches.recordSearch('guest secret');
      app.history.openGlobalAssistant();
      await expectLater(
        app.workspaceTransition.switchIdentityScope('a'),
        throwsStateError,
      );
      expect(app.isSwitchingIdentityScope, isTrue);
      expect(app.searches.items, isEmpty);
      expect(app.history.conversations, isEmpty);
      expect(app.history.selectedConversationId, isNull);
      await app.workspaceTransition.switchIdentityScope('b');
      expect(app.identityUserId, 'b');
      expect(app.isSwitchingIdentityScope, isFalse);
      expect(app.searches.items, isEmpty);
    },
  );

  test(
    'provider session identifiers cannot reuse another account context',
    () async {
      final ai = _RecordingAi();
      final app = await _app(ai: ai);
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await app.workspaceTransition.switchIdentityScope('a');
      await app.runs.sendPrompt('A question', useGlobalMode: true);
      await app.workspaceTransition.switchIdentityScope('b');
      await app.runs.sendPrompt('B question', useGlobalMode: true);
      await app.workspaceTransition.switchIdentityScope(null);
      await app.runs.sendPrompt('guest question', useGlobalMode: true);
      expect(ai.ids.toSet(), hasLength(3));
      expect(
        ai.ids[0],
        'conversation:personal_v1:${PreferencesService.identityStorageId('a')}:global',
      );
      expect(
        ai.ids[1],
        'conversation:personal_v1:${PreferencesService.identityStorageId('b')}:global',
      );
      expect(ai.ids[2], 'global');
    },
  );

  test(
    'real Responses workflow isolates compaction and persisted telemetry by scope',
    () async {
      final client = _ResponsesClient();
      final telemetry = InMemoryAiRunTelemetrySink();
      final workflow = ResponsesRulesWorkflow(
        responsesClient: client,
        telemetrySink: telemetry,
      );
      final app = await _app(ai: _WorkflowAi(workflow));
      await app.ai.saveAiApiConfig(
        app.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await app.runs.sendPrompt('你好', useGlobalMode: true);
      await app.workspaceTransition.switchIdentityScope('a');
      await app.runs.sendPrompt('你好', useGlobalMode: true);
      await app.workspaceTransition.switchIdentityScope('b');
      await app.runs.sendPrompt('你好', useGlobalMode: true);
      await app.workspaceTransition.switchIdentityScope('a');
      await app.runs.sendPrompt('你好', useGlobalMode: true);
      expect(client.requests, hasLength(4));
      for (final request in client.requests.take(3)) {
        expect(
          request.input.whereType<ResponsesRawInput>().where(
            (item) => item.value['type'] == 'compaction',
          ),
          isEmpty,
        );
      }
      expect(
        client.requests.last.input
            .whereType<ResponsesRawInput>()
            .where((item) => item.value['type'] == 'compaction')
            .single
            .value['id'],
        'cmp-2',
      );
      expect(telemetry.recent, hasLength(4));
      expect(telemetry.recent[0].contextKey, startsWith('global|'));
      expect(
        telemetry.recent[1].contextKey,
        startsWith(
          'conversation:personal_v1:${PreferencesService.identityStorageId('a')}:global|',
        ),
      );
      expect(
        telemetry.recent[2].contextKey,
        startsWith(
          'conversation:personal_v1:${PreferencesService.identityStorageId('b')}:global|',
        ),
      );
      expect(telemetry.recent[3].contextKey, telemetry.recent[1].contextKey);
      final ledger = SharedPreferencesAiRunTelemetrySink();
      await Future.wait(telemetry.recent.map(ledger.record));
      expect(
        (await ledger.load()).single['contextKey'],
        telemetry.recent[0].contextKey,
      );
      final aLedger = await ledger.load(identityUserId: 'a');
      final bLedger = await ledger.load(identityUserId: 'b');
      expect(aLedger, hasLength(2));
      expect(
        aLedger.every(
          (entry) => entry['contextKey'] == telemetry.recent[1].contextKey,
        ),
        isTrue,
      );
      expect(bLedger.single['contextKey'], telemetry.recent[2].contextKey);
    },
  );

  test(
    'seasonal list services reset without reusing another account list',
    () async {
      final app = await _app();
      await app.rankings.nationalDayList.load();
      await app.rankings.nationalDayList.save([app.games.first.slug]);
      await app.workspaceTransition.switchIdentityScope('a');
      await app.rankings.nationalDayList.load();
      expect(app.rankings.nationalDayList.slugs, hasLength(3));
      await app.workspaceTransition.switchIdentityScope(null);
      await app.rankings.nationalDayList.load();
      expect(app.rankings.nationalDayList.slugs, [app.games.first.slug]);
    },
  );
}

Future<ProviderContainer> _app({
  PreferencesService? preferences,
  AiService? ai,
  _Speech? speech,
  GameVoteService? votes,
  ConversationStore? store,
  RemoteGameVoteStore? Function()? favoriteProvider,
  RemoteAssetService? remote,
}) async {
  final app = createTestWorkspace(
    preferencesService: preferences ?? PreferencesService(),
    aiService: ai ?? _UnusedAi(),
    gameManifestService: FixtureGameManifestService(),
    remoteAssetService: remote ?? _NoNetwork(),
    speechService: speech ?? _Speech(),
    ttsService: UnavailableTts(),
    conversationStore: store ?? const ConversationStore(browserStorage: true),
    gameVotes: votes,
    favoriteRemoteProvider: favoriteProvider,
  );
  addTearDown(() async {
    await app.disposeServices();
    app.dispose();
  });
  await app.catalog.reloadGames();
  return app;
}

class _HeldPreparationAssets extends _NoNetwork {
  final started = Completer<void>();
  final release = Completer<List<int>?>();
  @override
  Future<List<int>?> loadBytes({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    int maxBytes = 64 * 1024 * 1024,
    Duration? timeout,
    Future<void>? abortTrigger,
  }) {
    if (!started.isCompleted) started.complete();
    return release.future;
  }
}

class _HeldPreferences extends PreferencesService {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> saveSearchHistory(records) async {
    started.complete();
    await release.future;
    await super.saveSearchHistory(records);
  }
}

class _UnusedAi extends Fake implements AiService {
  @override
  void dispose() {}
}

class _StreamingAi extends _UnusedAi {
  _StreamingAi({FutureOr<void> Function()? onCancel})
    : events = StreamController<BoardGameAiStreamEvent>(onCancel: onCancel);
  final StreamController<BoardGameAiStreamEvent> events;
  final started = Completer<void>();
  bool aborted = false;
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) {
    started.complete();
    abortTrigger?.then((_) => aborted = true);
    return events.stream;
  }
}

class _RecordingAi extends _UnusedAi {
  final ids = <String?>[];
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) {
    ids.add(conversationId);
    return const Stream<BoardGameAiStreamEvent>.empty();
  }
}

class _ResponsesClient implements ResponsesAiClient {
  final requests = <ResponsesRequest>[];
  @override
  Future<ResponsesResponse> complete(
    ResponsesRequest request, {
    Future<void>? abortTrigger,
  }) async {
    requests.add(request);
    return ResponsesResponse(
      text: '你好',
      model: 'gpt-5.6-luna',
      outputItems: [
        ResponsesRawInput({
          'type': 'compaction',
          'id': 'cmp-${requests.length}',
          'encrypted_content': 'opaque-${requests.length}',
        }),
      ],
    );
  }

  @override
  Stream<ResponsesStreamEvent> stream(
    ResponsesRequest request, {
    Future<void>? abortTrigger,
  }) async* {
    yield ResponsesStreamEvent.completed(await complete(request));
  }

  @override
  void close() {}
}

class _WorkflowAi extends _UnusedAi {
  _WorkflowAi(this.workflow);
  final ResponsesRulesWorkflow workflow;
  @override
  void dispose() => workflow.close();
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) => workflow.streamReply(
    prompt: prompt,
    language: language,
    game: game,
    answerMode: answerMode,
    useGlobalMode: useGlobalMode,
    config: config,
    assetSourceConfigs: assetSourceConfigs,
    remoteAssetService: remoteAssetService,
    conversationHistory: conversationHistory,
    conversationId: conversationId,
    useCurrentGameKnowledge: useCurrentGameKnowledge,
    abortTrigger: abortTrigger,
  );
}

class _StoreFaults {
  bool rejectPrompt = false;
  bool failWrites = false;
  String? failReadScope;
  final snapshots = <String?, String>{};
}

class _FaultStore extends ConversationStore {
  _FaultStore(this.faults, {super.identityUserId});
  final _StoreFaults faults;
  @override
  void validateUserMessage(
    String conversationId,
    Map<String, dynamic> message,
  ) {
    if (faults.rejectPrompt) throw StateError('injected validation failure');
    super.validateUserMessage(conversationId, message);
  }

  @override
  ConversationStore forIdentityScope(
    String? userId, {
    BoardPersonalStore? store,
  }) => _FaultStore(faults, identityUserId: userId);
  @override
  Future<String?> load() async {
    if (identityUserId != null && identityUserId == faults.failReadScope) {
      throw StateError('injected read failure');
    }
    return faults.snapshots[identityUserId];
  }

  @override
  Future<void> save(String payload) async {
    if (faults.failWrites) throw StateError('injected write failure');
    faults.snapshots[identityUserId] = payload;
  }
}

class _Speech extends SpeechService {
  ValueChanged<String>? result;
  ValueChanged<double>? level;
  int cancels = 0;
  @override
  Future<bool> reinitialize({VoidCallback? onListeningStopped}) async => true;
  @override
  Future<bool> startListening({
    required AppLanguage language,
    required ValueChanged<String> onResult,
    required VoidCallback onListeningStopped,
    ValueChanged<double>? onSoundLevel,
  }) async {
    result = onResult;
    level = onSoundLevel;
    return true;
  }

  @override
  Future<void> cancelListening() async {
    cancels++;
  }
}

class _NoNetwork extends EmptyAssetCache {}

class _HeldConversationStore extends ConversationStore {
  final started = Completer<void>();
  final release = Completer<void>();
  String? value;
  @override
  ConversationStore forIdentityScope(
    String? userId, {
    BoardPersonalStore? store,
  }) => this;
  @override
  Future<String?> load() async => value;
  @override
  Future<void> save(String payload) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    value = payload;
  }
}

class _SavingAi extends _UnusedAi {
  _SavingAi({this.onStart});
  final FutureOr<void> Function()? onStart;
  int calls = 0;
  bool disposed = false;
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) async* {
    calls++;
    await onStart?.call();
    yield BoardGameAiStreamEvent(
      answer: BoardGameAiAnswer(
        text: '已保存的回答',
        source: AnswerSource.generalAdvice,
      ),
      isDone: true,
    );
  }

  @override
  void dispose() => disposed = true;
}
