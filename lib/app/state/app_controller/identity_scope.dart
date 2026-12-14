part of '../app_controller.dart';

extension AppIdentityScopeController on AppController {
  void _trackProviderCleanup(Future<void> cleanup) {
    _providerCleanups.add(cleanup);
    cleanup.then<void>(
      (_) => _providerCleanups.remove(cleanup),
      onError: (Object _, StackTrace _) => _providerCleanups.remove(cleanup),
    );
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

  Future<void> _abortLegacyWork() async {
    _identityScopeEpoch++;
    ai.invalidateAiModels();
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
    _notifyListeners();
    await _initializationFuture?.timeout(const Duration(seconds: 15));
  }

  Future<void> _drainLegacyWork() async {
    // Immutable services pin writes (including service-owned DAV/list writes)
    // to the old account. Controller queues must drain before clearing maps.
    await Future.wait<void>([
      _conversationSaveQueue,
      _selectedConversationSaveQueue,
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
    await _preferencesService.drainPersonalWrites().timeout(
      const Duration(seconds: 8),
    );
  }

  Future<void> _activateScope(ActiveAccountScope scope) async {
    _conversations.clear();
    _pendingConversationIds.clear();
    _saveAllConversations = false;
    _conversationSaveScheduled = false;
    _conversationDirty = false;
    _conversationSaveFailed = false;
    _lastPromptSaveError = null;
    _generationStates.clear();
    _runExpandedByContext.clear();
    _selectedConversationId = null;
    _voiceReplyEnabled = false;
    _assistantMode = AssistantMode.textAndDictation;
    _gameAnswerMode = AiAnswerMode.knowledgeOnly;
    _globalAnswerMode = AiAnswerMode.knowledgeThenDirect;
    _globalUseCurrentGameKnowledge = false;
    _selectedGameId = _games.firstOrNull?.id ?? 'puerto-rico';
    _preferencesService = scope.preferences;
    _historyStorage = BoardHistoryStorage(scope.conversationStore);
    _bindGameProviders();
    _notifyListeners();
    final commit = await _readLegacyProjection(scope, true);
    bool current() =>
        !_controllerDisposed &&
        providers.read(activeAccountScopeProvider) == scope &&
        providers.read(workspaceLifecycleProvider).isSwitching;
    if (!current()) return;
    await Future.wait([
      skins.restore(),
      activityLog.restore(),
      _restoreGameProviders(switching: true),
    ]);
    if (current()) commit();
  }

  Future<VoidCallback> _readLegacyProjection(
    ActiveAccountScope scope,
    bool reloadConversations,
  ) async {
    const timeout = Duration(seconds: 8);
    final staged = <VoidCallback>[];
    final preferences = scope.preferences.forProjection(staged.add);
    final historyStorage = _historyStorage;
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
    final history = reloadConversations
        ? await historyStorage.readProjection(stage: staged.add)
        : null;
    return () {
      if (_controllerDisposed ||
          providers.read(activeAccountScopeProvider) != scope) {
        return;
      }
      for (final publish in staged) {
        publish();
      }
      _voiceReplyEnabled = voiceReplyAvailable && voiceReply;
      _assistantMode =
          mode == AssistantMode.realtimeVoice && !realtimeVoiceAvailable
          ? AssistantMode.textAndDictation
          : mode;
      _gameAnswerMode = gameAnswerMode;
      _globalAnswerMode = globalAnswerMode;
      _globalUseCurrentGameKnowledge = useCurrentGame;
      final removedLegacyGreetings =
          history != null && _applyConversationProjection(history);
      if (reloadConversations) _refreshConversationMetadata();
      _selectedConversationId = _resolveSelectedConversationId(
        selection ?? history?.selection ?? _selectedConversationId,
        syncSelectedGame: !_personalReloadCommit,
      );

      if (removedLegacyGreetings) _queueConversationSave();
    };
  }

  Future<bool> _awaitPersonalReloadBeforeMutation() async {
    if (_controllerDisposed) return false;
    final scope = providers.read(activeAccountScopeProvider);
    return await workspace.awaitMutationsAllowed(scope.epoch) &&
        !_controllerDisposed &&
        workspace.canMutate(scope.epoch);
  }

  Future<bool> reloadServicePersonalState({
    bool reloadConversations = true,
  }) async {
    if (!personalDataIdle) return false;
    return workspace.reloadIfIdle(
      hint: ScopeReloadHint(reloadConversations: reloadConversations),
    );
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

/// Only the domains awaiting migration participate here.
final class _LegacyPersonalWork implements ScopedWorkParticipant {
  _LegacyPersonalWork(this.app);
  final AppController app;
  @override
  String get participantId => 'legacy-personal';
  @override
  bool get isIdle =>
      !app._controllerDisposed &&
      !app._conversationDirty &&
      app._conversationWriteOperations == 0 &&
      !app._selectedConversationDirty &&
      updateBlockingReason == null;
  @override
  String? get updateBlockingReason =>
      app._generationStates.values.any((s) => s.isSending) ||
          app._isListening ||
          app._startingListening
      ? '请先结束 AI 回复或语音输入，再安装更新'
      : null;
  @override
  Future<void> abortTransientWork() => app._abortLegacyWork();
  @override
  Future<void> drainLocalWrites() async {
    if (app._switchingIdentityScope) return app._drainLegacyWork();
    if (app.preparingUpdate) return app._drainLegacyForUpdate();
    await Future.wait([
      app._conversationSaveQueue,
      app._selectedConversationSaveQueue,
      app._preferencesService.drainPersonalWrites(),
    ]);
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) => app._readLegacyProjection(scope, hint.reloadConversations);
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
