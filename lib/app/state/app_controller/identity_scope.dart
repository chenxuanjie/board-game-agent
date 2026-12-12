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
    _speechLevel = 0;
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
      _ttsService.stop(),
    ]).timeout(const Duration(seconds: 15));
    // Cancellation starts before the forwarding stream finishes. Drain its
    // acknowledgement after every run's finished future has settled.
    await Future.wait<void>([
      ..._providerCleanups,
    ]).timeout(const Duration(seconds: 15));
    // A voice start/speak may have been pending when cancellation began.
    await Future.wait<void>([
      _speechService.cancelListening(),
      _ttsService.stop(),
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
  }

  Future<void> _reloadIdentityPersonalState({
    bool reloadConversations = true,
  }) async {
    await _restoreGameGallerySelections();
    _skinShopState = await _preferencesService.loadSkinShopState().timeout(
      const Duration(seconds: 8),
    );
    await applySeasonalSkinAutoEquip(notify: false);
    _voiceReplyEnabled = await _preferencesService
        .loadVoiceReplyEnabled()
        .timeout(const Duration(seconds: 8));
    if (!voiceReplyAvailable) _voiceReplyEnabled = false;
    final mode = await _preferencesService.loadAssistantMode().timeout(
      const Duration(seconds: 8),
    );
    _assistantMode =
        mode == AssistantMode.realtimeVoice && !realtimeVoiceAvailable
        ? AssistantMode.textAndDictation
        : mode;
    _gameAnswerMode = await _preferencesService.loadGameAnswerMode().timeout(
      const Duration(seconds: 8),
    );
    _globalAnswerMode = await _preferencesService
        .loadGlobalAnswerMode()
        .timeout(const Duration(seconds: 8));
    _globalUseCurrentGameKnowledge = await _preferencesService
        .loadGlobalUseCurrentGameKnowledge()
        .timeout(const Duration(seconds: 8));
    _selectedConversationId = await _preferencesService
        .loadSelectedConversationId()
        .timeout(const Duration(seconds: 8));
    if (!_activitiesDirty) {
      final storedActivities = await _preferencesService
          .loadActivities()
          .timeout(const Duration(seconds: 8));
      if (!_activitiesDirty) {
        _activities = latestActivitiesByKind(
          storedActivities,
          maxEntries: AppController._maxActivities,
        );
      }
    }
    await _ensureFavoriteRecords().timeout(const Duration(seconds: 8));
    _searchHistory = await _preferencesService.loadSearchHistory().timeout(
      const Duration(seconds: 8),
    );
    _recentGameRecords = await _preferencesService.loadRecentGames().timeout(
      const Duration(seconds: 8),
    );
    _dailyRecommendationHistory = await _preferencesService
        .loadDailyRecommendations()
        .timeout(const Duration(seconds: 8));
    if (reloadConversations) {
      await _restoreConversations(throwOnError: true);
      _refreshConversationMetadata();
    }
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
    );
  }

  /// Refresh only while editing and streaming have settled. Called after
  /// PowerSync commits remote rows, never in the middle of a local mutation.
  Future<bool> reloadServicePersonalState({
    bool reloadConversations = true,
  }) async {
    if (!personalDataIdle) return false;
    await Future.wait([
      _conversationSaveQueue,
      _favoriteMutationQueue,
      _recentGamesMutationQueue,
      _preferencesService.drainPersonalWrites(),
    ]);
    if (!personalDataIdle) return false;
    final done = Completer<void>();
    _personalReloadWork = done.future;
    _personalReloadCommit = true;
    _switchingIdentityScope = true;
    try {
      _favoriteRecordsLoaded = false;
      await _reloadIdentityPersonalState(
        reloadConversations: reloadConversations,
      );
      await _gameVotes.reload();
    } finally {
      _personalReloadCommit = false;
      _personalReloadWork = null;
      _switchingIdentityScope = _identityScopeRequests > 0;
      done.complete();
    }
    _notifyListeners();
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
