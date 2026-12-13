part of '../app_controller.dart';

extension AppIdentityScopeController on AppController {
  void _trackProviderCleanup(Future<void> cleanup) {
    _providerCleanups.add(cleanup);
    cleanup.then<void>(
      (_) => _providerCleanups.remove(cleanup),
      onError: (Object _, StackTrace _) => _providerCleanups.remove(cleanup),
    );
  }

  Future<void> _drainActivityWrites() async {
    await (() async {
      await _activitySaveQueue;
      if (_activitiesDirty) await _saveActivitySnapshot();
      if (_activitiesDirty) throw StateError('消息记录尚未保存，请重试');
    })().timeout(const Duration(seconds: 15));
  }

  Future<void> _trackVoiceOperation(Future<void> Function() action) {
    final operation = action();
    _voiceOperations.add(operation);
    operation.then<void>(
      (_) => _voiceOperations.remove(operation),
      onError: (Object _, StackTrace _) => _voiceOperations.remove(operation),
    );
    return operation;
  }

  /// Call and await before exposing a new authenticated identity to the UI.
  /// Null selects the legacy guest namespace; no data is copied or merged.
  /// A failed drain keeps personal actions locked until a successful retry.
  Future<void> switchIdentityScope(
    String? userId, {
    BoardPersonalStore? personalStore,
  }) {
    PreferencesService.validateIdentityUserId(userId);
    if (!_switchingIdentityScope &&
        userId == identityUserId &&
        identical(personalStore, _preferencesService.personalStore)) {
      return Future<void>.value();
    }
    _identityScopeRequests++;
    _switchingIdentityScope = true;
    _invalidateActiveRuns();
    _gameVotes.dispose();
    _favoriteStatistics?.dispose();
    final operation = _identityScopeQueue
        .catchError((Object _) {})
        .then((_) async {
          await _personalReloadWork;
          await _switchIdentityScopeNow(userId, personalStore);
        })
        .whenComplete(() => _identityScopeRequests--);
    _identityScopeQueue = operation;
    return operation;
  }

  Future<void> _switchIdentityScopeNow(
    String? userId,
    BoardPersonalStore? personalStore,
  ) async {
    _switchingIdentityScope = true;
    _identityScopeEpoch++;
    _modelCatalog.reset();
    _cancelGameCatalogRequest();
    _gameCatalogGeneration++;
    _gameCatalogFuture = null;
    _gameCatalogRequestKey = null;
    _gameCatalogLoadState = LibraryLoadState.idle;
    _gameCatalogFailed = _gameCatalogNoticeDismissed = false;
    _lastLibraryUpdate = null;
    _libraryUpdateError = null;
    _invalidateAssetAccessStatus();
    _invalidateActiveRuns();
    // Invalidate finally blocks as well as event/delta callbacks.
    for (final state in _generationStates.values) {
      state.operationToken++;
    }
    _isListening = false;
    _speechLevelNotifier.value = 0;
    final oldVotes = _gameVotes;
    final voteRemoteProvider = _guestVoteTemplate?.remoteProvider;
    final voteScopeProvider = _guestVoteTemplate?.scopeProvider;
    oldVotes.dispose();
    _favoriteStatistics?.dispose();
    _nationalDayList?.dispose();
    _nationalDayList = null;
    _notifyListeners();
    await _initializationFuture?.timeout(const Duration(seconds: 15));

    // Immutable services pin writes (including service-owned DAV/list writes)
    // to the old account. Controller queues must drain before clearing maps.
    await Future.wait<void>([
      _conversationSaveQueue,
      ?_aiConfigSaveQueue,
      _selectedConversationSaveQueue,
      _drainActivityWrites(),
      _favoriteMutationQueue,
      _searchHistoryMutationQueue,
      _recentGamesMutationQueue,
      _dailyRecommendationSaveQueue,
      _preferencesService.drainPersonalWrites(),
      ..._voiceOperations,
      for (final state in _generationStates.values)
        if (state.finished != null) state.finished!.future,
      _speechService.cancelListening(),
      stopSpeaking(),
    ]).timeout(const Duration(seconds: 15));
    // Cancellation starts before the forwarding stream finishes. Drain its
    // acknowledgement after every run's finished future has settled.
    await Future.wait<void>([
      ..._providerCleanups,
    ]).timeout(const Duration(seconds: 15));
    // A voice start/speak may have been pending when cancellation began.
    await Future.wait<void>([
      _speechService.cancelListening(),
      stopSpeaking(),
    ]).timeout(const Duration(seconds: 8));
    await _commitConversationState();
    if (_dailyRecommendationsDirty) {
      await _preferencesService
          .saveDailyRecommendations(_dailyRecommendationHistory)
          .timeout(const Duration(seconds: 8));
      _dailyRecommendationsDirty = false;
    }
    await _preferencesService.drainPersonalWrites().timeout(
      const Duration(seconds: 8),
    );
    // A queued favorite mutation or a getter may have constructed a service
    // while the old queues were draining. Dispose those before clearing state.
    _favoriteStatistics?.dispose();
    _nationalDayList?.dispose();
    _nationalDayList = null;

    _conversations.clear();
    _pendingConversationIds.clear();
    _saveAllConversations = false;
    _conversationSaveScheduled = false;
    _conversationDirty = false;
    _conversationSaveFailed = false;
    _lastPromptSaveError = null;
    _generationStates.clear();
    _runExpandedByContext.clear();
    _favoriteCreatedAtBySlug.clear();
    _committedFavoriteSlugs.clear();
    _favoriteRecordsLoaded = false;
    _activities = [];
    _searchHistory = [];
    _recentGameRecords = [];
    _dailyRecommendationHistory = [];
    _personalizedCatalog = null;
    _personalizedFavoriteSlugs = {};
    _personalizedSlate = const [];
    _searchHistoryStateVersion++;
    _recentGamesStateVersion++;
    _selectedConversationId = null;
    _voiceReplyEnabled = false;
    _assistantMode = AssistantMode.textAndDictation;
    _gameAnswerMode = AiAnswerMode.knowledgeOnly;
    _globalAnswerMode = AiAnswerMode.knowledgeThenDirect;
    _globalUseCurrentGameKnowledge = false;
    _selectedGameId = _games.firstOrNull?.id ?? 'puerto-rico';
    _gameGallerySelections = {};
    _skinShopState = SkinShopState.initial();
    browseSession.reset();
    _favoriteStatistics = null;
    _nationalDayList = null;
    _preferencesService = _basePreferencesService.forIdentityScope(
      userId,
      store: personalStore,
    );
    _historyStorage = BoardHistoryStorage(
      _baseConversationStore.forIdentityScope(userId, store: personalStore),
    );
    _gameVotes = GameVoteService(
      preferences: _preferencesService,
      // The anonymous DAV protocol owns one device ballot. Never use it for
      // accounts, even if a custom provider was injected by the app.
      remoteProvider: userId == null ? voteRemoteProvider : null,
      scopeProvider: userId == null ? voteScopeProvider : null,
    );
    _notifyListeners();
    await _reloadIdentityPersonalState();
    _switchingIdentityScope = _identityScopeRequests > 1;
    _notifyListeners();
    unawaited(ensureAiModelsLoaded());
  }

  Future<void> _reloadIdentityPersonalState({
    bool reloadConversations = true,
  }) async {
    const timeout = Duration(seconds: 8);
    final preferences = _preferencesService;
    final epoch = _identityScopeEpoch;
    final previousSkin = _skinShopState;
    final gallery = await _loadGameGallerySelections();
    final savedSkin = await preferences.loadSkinShopState().timeout(timeout);
    final voiceReply = await preferences.loadVoiceReplyEnabled().timeout(
      timeout,
    );
    final mode = await preferences.loadAssistantMode().timeout(timeout);
    final gameAnswerMode = await preferences.loadGameAnswerMode().timeout(
      timeout,
    );
    final globalAnswerMode = await preferences.loadGlobalAnswerMode().timeout(
      timeout,
    );
    final useCurrentGame = await preferences
        .loadGlobalUseCurrentGameKnowledge()
        .timeout(timeout);
    final selection = await preferences.loadSelectedConversationId().timeout(
      timeout,
    );
    final activities = _activitiesDirty
        ? null
        : await preferences.loadActivities().timeout(timeout);
    List<FavoriteGameRecord>? favorites;
    try {
      favorites = await preferences.loadFavoriteGames().timeout(timeout);
    } on TimeoutException {
      rethrow;
    } catch (_) {
      // Keep the last successful favorites snapshot on a read failure.
    }
    final search = await preferences.loadSearchHistory().timeout(timeout);
    final recent = await preferences.loadRecentGames().timeout(timeout);
    final recommendations = await preferences
        .loadDailyRecommendations()
        .timeout(timeout);
    final history = reloadConversations
        ? await _historyStorage.readProjection()
        : null;
    if (epoch != _identityScopeEpoch || _controllerDisposed) return;

    // Publish one snapshot. Widgets can continue reading the previous one
    // throughout the asynchronous loads.
    final adoptSkin = identical(previousSkin, _skinShopState);
    final skin = adoptSkin
        ? _withSeasonalSkinAutoEquip(savedSkin, DateTime.now())
        : _skinShopState;
    _gameGallerySelections = gallery;
    _skinShopState = skin;
    _voiceReplyEnabled = voiceReplyAvailable && voiceReply;
    _assistantMode =
        mode == AssistantMode.realtimeVoice && !realtimeVoiceAvailable
        ? AssistantMode.textAndDictation
        : mode;
    _gameAnswerMode = gameAnswerMode;
    _globalAnswerMode = globalAnswerMode;
    _globalUseCurrentGameKnowledge = useCurrentGame;
    if (activities != null && !_activitiesDirty) {
      _activities = latestActivitiesByKind(
        activities,
        maxEntries: AppController._maxActivities,
      );
    }
    if (favorites != null) _applyFavoriteRecords(favorites);
    _searchHistory = search;
    _recentGameRecords = recent;
    if (!_dailyRecommendationsDirty) {
      _dailyRecommendationHistory = recommendations;
    }
    final removedLegacyGreetings =
        history != null && _applyConversationProjection(history);
    if (reloadConversations) _refreshConversationMetadata();
    _selectedConversationId = _resolveSelectedConversationId(
      selection ?? history?.selection ?? _selectedConversationId,
      syncSelectedGame: !_personalReloadCommit,
    );

    if (adoptSkin && !identical(skin, savedSkin)) {
      try {
        await preferences.saveSkinShopState(skin).timeout(timeout);
      } catch (_) {
        // Keep the seasonal auto-equip when storage is temporarily unavailable.
      }
    }
    if (removedLegacyGreetings) await _persistConversations();
  }

  /// Wait before entering a write queue so the reload can drain that queue.
  Future<bool> _awaitPersonalReloadBeforeMutation() async {
    final epoch = _identityScopeEpoch;
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    bool accountAvailable() =>
        !_controllerDisposed &&
        epoch == _identityScopeEpoch &&
        _identityScopeRequests == 0 &&
        !_switchingIdentityScope;
    while (accountAvailable() && _personalReloadWork != null) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return false;
      try {
        await _personalReloadWork!.timeout(remaining);
      } catch (_) {
        return false;
      }
    }
    return accountAvailable() && !_personalMutationsBlocked;
  }

  /// Refresh only while editing and streaming have settled. Called after
  /// PowerSync commits remote rows, never in the middle of a local mutation.
  Future<bool> reloadServicePersonalState({
    bool reloadConversations = true,
  }) async {
    if (!personalDataIdle) return false;
    final done = Completer<void>();
    _personalReloadWork = done.future;
    _personalReloadCommit = true;
    try {
      await Future.wait([
        _conversationSaveQueue,
        _favoriteMutationQueue,
        _searchHistoryMutationQueue,
        _recentGamesMutationQueue,
        _dailyRecommendationSaveQueue,
        _activitySaveQueue,
        _preferencesService.drainPersonalWrites(),
      ]).timeout(const Duration(seconds: 15));
      if (_switchingIdentityScope || _controllerDisposed) return false;
      await _reloadIdentityPersonalState(
        reloadConversations: reloadConversations,
      );
      if (!_switchingIdentityScope && !_controllerDisposed) {
        await _gameVotes.reload();
      }
    } finally {
      _personalReloadCommit = false;
      _personalReloadWork = null;
      done.complete();
      _notifyListeners();
    }
    return true;
  }

  String _providerConversationId(String localId) {
    final scope = PreferencesService.identityStorageId(identityUserId);
    // ResponsesRulesWorkflow._scopeKey honors custom IDs only with this prefix;
    // it scopes session/context/compaction/telemetry identifiers together.
    final version = _conversations[localId]?.agentThreadVersion;
    final id = version == null ? localId : '$localId:$version';
    return scope == null ? id : 'conversation:personal_v1:$scope:$id';
  }
}

/// Finish consumption independently from provider cleanup. A subscription may
/// return a cached cancellation future from outside the current zone; returning
/// it from onCancel can hold stream completion outside a widget's fake clock.
/// Account transitions drain the provider cleanup separately.
Stream<BoardGameAiStreamEvent> _abortableAiStream(
  Stream<BoardGameAiStreamEvent> source,
  Future<void> abort, {
  required void Function(Future<void> cleanup) onCancellation,
}) {
  late StreamSubscription<BoardGameAiStreamEvent> subscription;
  final controller = StreamController<BoardGameAiStreamEvent>();
  bool sourceDone = false;
  bool cancellationStarted = false;
  void cancelSource() {
    if (sourceDone || cancellationStarted) return;
    cancellationStarted = true;
    final cleanup = subscription.cancel();
    onCancellation(cleanup);
    cleanup.catchError((Object error) {
      debugPrint('[chat] provider stream cleanup failed: $error');
    });
  }

  controller.onListen = () {
    subscription = source.listen(
      controller.add,
      onError: controller.addError,
      onDone: () {
        sourceDone = true;
        unawaited(controller.close());
      },
    );
    unawaited(
      abort.then((_) {
        if (controller.isClosed) return;
        cancelSource();
        unawaited(controller.close());
      }),
    );
  };
  // Do not make forwarding stream completion wait for provider cleanup.
  controller.onCancel = cancelSource;
  return controller.stream;
}
