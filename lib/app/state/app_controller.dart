import 'dart:collection';
import 'dart:async';
import 'assistant_session_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'provider_runtime.dart';
import 'workspace_lifecycle.dart';
import '../../features/activities/state/activities_provider.dart';
import '../../features/skins/state/skin_shop_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../../features/assistant/state/ai_config_provider.dart';
import 'browse_session.dart';
import 'browse_session_provider.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/library/state/library_source_provider.dart';
import '../../features/library/state/library_resources_provider.dart';
import '../../features/library/state/library_updates_provider.dart';
import '../../features/library/state/service_connectivity_provider.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../../features/games/state/gallery_selections_provider.dart';
import '../../features/games/state/favorites_provider.dart';
import '../../features/games/state/rankings_provider.dart';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../../features/identity/state/account_workspace_bridge.dart';

import '../../features/assistant/models/ai_api_config.dart';
import '../../features/assistant/models/ai_model_policy.dart';
import '../../features/assistant/models/ai_answer_mode.dart';
import '../../features/assistant/models/ai_run.dart';
import '../../features/assistant/models/assistant_mode.dart';
import '../../core/localization/app_language.dart';
import '../../core/models/app_activity.dart';
import '../../features/assistant/models/board_game_ai_answer.dart';
import '../../features/assistant/models/chat_message.dart';
import '../../features/assistant/models/ai_conversation.dart';
import '../../core/models/connectivity_status.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/games/models/game_info.dart';
import '../../features/assistant/models/rule_citation.dart';
import '../../features/assistant/services/ai_service.dart';
import '../../features/assistant/services/rule_evidence_client.dart';
import '../../features/assistant/services/conversation_store.dart';
import '../../features/assistant/services/board_history_storage.dart';
import '../../features/settings/services/preferences_service.dart';
import '../../features/games/services/game_manifest_service.dart';
import '../../features/games/services/game_vote_service.dart';
import '../../features/games/services/remote_game_vote_store.dart';
import '../../features/library/services/remote_asset_service.dart';
import '../../features/assistant/services/speech_service.dart';
import '../../features/assistant/services/tts_service.dart';
import '../../features/assistant/services/realtime_voice_service.dart';
import '../../features/assistant/services/ai_error_presenter.dart';
import '../../core/theme/app_palette.dart';

import '../../core/localization/app_copy.dart';

export '../../features/library/state/library_source_provider.dart'
    show LibraryLoadState;
export '../../features/assistant/state/ai_config_provider.dart'
    show AiServiceCheckStage;
export '../../features/assistant/state/assistant_model_catalog.dart'
    show AiModelLoadState;

part 'app_controller/assistant.dart';
part 'app_controller/assistant_run.dart';
part 'app_controller/assistant_generation.dart';
part 'app_controller/conversations.dart';
part 'app_controller/assistant_errors.dart';
part 'app_controller/identity_scope.dart';

class AppController extends ChangeNotifier {
  late final ProviderContainer providers;
  WorkspaceLifecycleCoordinator get workspace =>
      providers.read(workspaceLifecycleProvider.notifier);
  AppSettings get settings => providers.read(appSettingsProvider.notifier);
  SkinShop get skins => providers.read(skinShopProvider.notifier);
  Activities get activityLog => providers.read(activitiesProvider.notifier);
  AiConfig get ai => providers.read(aiConfigProvider.notifier);
  late final assistantSession = AssistantSessionController(this);
  WorkspaceTransition get workspaceTransition =>
      providers.read(workspaceTransitionProvider);
  BrowseSession get browseSession => providers.read(browseSessionProvider);
  Favorites get favorites => providers.read(favoritesProvider.notifier);
  RecentGames get recent => providers.read(recentGamesProvider.notifier);
  SearchHistory get searches => providers.read(searchHistoryProvider.notifier);
  GallerySelections get gallery =>
      providers.read(gallerySelectionsProvider.notifier);
  DailyRecommendations get daily =>
      providers.read(dailyRecommendationsProvider.notifier);
  Rankings get rankings => providers.read(rankingsProvider);
  List<GameInfo> get dailyRecommendedGames =>
      providers.read(dailyRecommendedGamesProvider);
  List<GameInfo> get personalizedRecommendedGames =>
      providers.read(personalizedRecommendationsProvider);

  Catalog get catalog => providers.read(catalogProvider.notifier);
  LibraryResources get resources =>
      providers.read(libraryResourcesProvider.notifier);
  LibraryUpdates get updates => providers.read(libraryUpdatesProvider.notifier);
  DocumentResolver get documents => providers.read(documentResolverProvider);
  ServiceConnectivity get connectivity =>
      providers.read(serviceConnectivityProvider.notifier);

  AppController({
    required PreferencesService preferencesService,
    required AiService aiService,
    required GameManifestService gameManifestService,
    RemoteAssetService? remoteAssetService,
    required SpeechService speechService,
    required TtsService ttsService,
    RealtimeVoiceService? realtimeVoiceService,
    ColorSchemeOption? initialColorScheme,
    GameVoteService? gameVotes,
    RemoteGameVoteStore? Function()? favoriteRemoteProvider,
    String? Function()? favoriteScopeProvider,
    ConversationStore? conversationStore,
    List<Override> providerOverrides = const [],
  }) : _preferencesService = preferencesService,
       _basePreferencesService = preferencesService,
       _baseConversationStore = conversationStore ?? const ConversationStore(),
       _aiService = aiService,
       _speechService = speechService,
       _ttsService = ttsService,
       _realtimeVoiceService =
           realtimeVoiceService ?? const UnconfiguredRealtimeVoiceService() {
    providers = createAppProviderContainer(
      overrides: [
        gameManifestServiceProvider.overrideWithValue(gameManifestService),
        if (remoteAssetService != null)
          remoteAssetServiceProvider.overrideWith((ref) {
            ref.onDispose(remoteAssetService.dispose);
            return remoteAssetService;
          }),
        catalogReloadedProvider.overrideWithValue(() {
          final epoch = _identityScopeEpoch;
          return () async {
            if (epoch == _identityScopeEpoch) {
              await _refreshCatalogConversations();
            }
          };
        }),
        libraryActivityProvider.overrideWithValue(() {
          final epoch = _identityScopeEpoch;
          return ({required kind, required title, required message}) {
            if (!_controllerDisposed) {
              _recordActivity(
                identityEpoch: epoch,
                kind: kind,
                title: title,
                message: message,
              );
            }
          };
        }),
        initialAccountScopeProvider.overrideWithValue(
          ActiveAccountScope(
            epoch: 0,
            userId: identityUserId,
            scopeKey: identityUserId,
            preferences: preferencesService,
            conversationStore: _baseConversationStore.forIdentityScope(
              identityUserId,
              store: preferencesService.personalStore,
            ),
            personalStore: preferencesService.personalStore,
          ),
        ),
        initialColorSchemeProvider.overrideWithValue(
          initialColorScheme ?? defaultColorScheme,
        ),
        languageEffectsProvider.overrideWithValue(_applyLanguage),
        aiConfigHooksProvider.overrideWithValue((
          service: _aiService,
          invalidate: _invalidateActiveRuns,
          clearRuns: (preserve) =>
              _clearIncompatibleRunState(preserveActiveRuns: preserve),
          saveHistory: _queueConversationSave,
        )),
        rankingHooksProvider.overrideWithValue((
          guestVotes: gameVotes,
          remote: favoriteRemoteProvider,
          remoteScope: favoriteScopeProvider,
          changed: _notifyListeners,
        )),
        workspacePortsProvider.overrideWithValue((
          preferences: _basePreferencesService,
          conversations: _baseConversationStore,
          activate: _activateScope,
          changed: _notifyListeners,
          accountChanged: (target) {
            ai.configureAccountAi(target);
            if (!ai.aiApiConfig.accountService) {
              unawaited(ai.ensureAiModelsLoaded());
            }
          },
        )),
        ...providerOverrides,
      ],
    );
    providers.read(appSettingsProvider);
    providers.read(aiConfigProvider);
    providers.read(activitiesProvider);
    providers.read(skinShopProvider);
    workspace.registerParticipant(_LegacyPersonalWork(this));
    addListener(_syncAssistantSession);
    _historyStorage = BoardHistoryStorage(
      providers.read(activeAccountScopeProvider).conversationStore,
    );
    _bindGameProviders();
    providers.listen(catalogProvider, (previous, next) {
      if ((next.phase == LibraryLoadState.success ||
              next.phase == LibraryLoadState.empty) &&
          !identical(previous?.games, next.games) &&
          !_controllerDisposed) {
        unawaited(daily.generate());
      }
      _notifyListeners();
    });
    providers.listen(
      libraryResourcesProvider.select((s) => s.items),
      (_, _) => _notifyListeners(),
    );
    providers.listen(serviceConnectivityProvider, (_, _) => _notifyListeners());
    // Existing shells consume these projections until their Phase 5 conversion.
    void publishWhenReady() {
      if (!_personalMutationsBlocked) _notifyListeners();
    }

    providers.listen(favoritesProvider, (_, _) => publishWhenReady());
    providers.listen(searchHistoryProvider, (_, _) => publishWhenReady());
    providers.listen(recentGamesProvider, (_, _) => publishWhenReady());
    providers.listen(workspaceLifecycleProvider.select((s) => s.isReloading), (
      _,
      loading,
    ) {
      if (!loading) _notifyListeners();
    });
  }
  void _bindGameProviders() {
    providers.read(favoritesProvider);
    providers.read(searchHistoryProvider);
    providers.read(recentGamesProvider);
    providers.read(dailyRecommendationsProvider);
    providers.read(gallerySelectionsProvider);
    providers.read(rankingsProvider);
  }

  Future<void> _restoreGameProviders({bool switching = false}) async {
    _bindGameProviders();
    await Future.wait([
      favorites.restore(),
      searches.restore(required: switching),
      recent.restore(required: switching),
      daily.restore(required: switching),
      gallery.restore(),
    ]);
  }

  void _clearIncompatibleRunState({bool preserveActiveRuns = false}) {
    for (final AiConversation conversation in _conversations.values) {
      if (preserveActiveRuns &&
          _generationStates[conversation.id]?.isSending == true) {
        continue;
      }
      conversation.lastRun = null;
    }
    for (final _ChatGenerationState generation in _generationStates.values) {
      if (preserveActiveRuns && generation.isSending) continue;
      generation
        ..runEvents.clear()
        ..runId = null
        ..contextKey = null
        ..runStartedAt = null
        ..runCompletedAt = null
        ..runStatus = null
        ..runResult = null
        ..runSequence = 0
        ..syntheticRun = false
        ..checkpointRestored = true;
    }
    _runExpandedByContext.removeWhere(
      (key, _) =>
          !preserveActiveRuns || _generationStates[key]?.isSending != true,
    );
  }

  PreferencesService _preferencesService;
  final PreferencesService _basePreferencesService;
  final ConversationStore _baseConversationStore;
  String? get identityUserId => _preferencesService.identityUserId;
  bool get _switchingIdentityScope =>
      !_controllerDisposed &&
      providers.read(workspaceIdentityUnavailableProvider);
  bool get isSwitchingIdentityScope => _switchingIdentityScope;
  int _identityScopeEpoch = 0;
  Future<void>? get _personalReloadWork =>
      _controllerDisposed ? null : workspace.reloadWork;
  bool get _personalReloadCommit =>
      !_controllerDisposed &&
      providers.read(workspaceLifecycleProvider).isReloading;
  bool get preparingUpdate =>
      !_controllerDisposed &&
      providers.read(workspaceLifecycleProvider).isPreparingUpdate;
  bool get _personalMutationsBlocked =>
      _switchingIdentityScope || _personalReloadCommit || preparingUpdate;
  bool _controllerDisposed = false;
  bool _resourcesDisposed = false;
  bool get personalDataIdle =>
      !_controllerDisposed &&
      !_personalMutationsBlocked &&
      !_conversationDirty &&
      _conversationWriteOperations == 0 &&
      !_selectedConversationDirty &&
      workspace.allParticipantsIdle &&
      !_generationStates.values.any((state) => state.isSending) &&
      !_isListening &&
      !_startingListening;
  Future<void>? _initializationFuture;
  bool _startupDataRestored = false;
  bool _startupSpeechInitialized = false;
  final List<Future<void>> _voiceOperations = [];
  final Set<Future<void>> _providerCleanups = {};
  final AiService _aiService;
  ConversationStore get _conversationStore => _historyStorage.store;
  final SpeechService _speechService;
  final TtsService _ttsService;
  final RealtimeVoiceService _realtimeVoiceService;

  AppLanguage get _language => settings.language;
  int _playbackToken = 0;
  String? _spokenMessageId;
  bool _playingVoice = false;
  bool _voiceReplyEnabled = true;
  AssistantMode _assistantMode = AssistantMode.textAndDictation;
  bool _speechAvailable = false;
  bool _isListening = false;
  int _listeningSession = 0;
  bool _startingListening = false;
  Future<void>? _listeningStopFuture;
  final _speechLevelNotifier = ValueNotifier<double>(0);
  String get _selectedGameId => providers.read(selectedGameIdProvider);
  set _selectedGameId(String id) =>
      providers.read(selectedGameIdProvider.notifier).select(id);
  AiAnswerMode _gameAnswerMode = AiAnswerMode.knowledgeOnly;
  AiAnswerMode _globalAnswerMode = AiAnswerMode.knowledgeThenDirect;
  bool _globalUseCurrentGameKnowledge = false;
  Future<void> _conversationSaveQueue = Future<void>.value();
  bool _conversationSaveScheduled = false;
  int _conversationWriteOperations = 0;
  int _selectionWriteVersion = 0;
  bool _saveAllConversations = false;
  final Set<String> _pendingConversationIds = {};
  late BoardHistoryStorage _historyStorage;
  bool _conversationDirty = false;
  bool _conversationSaveFailed = false;
  Future<void>? _conversationCommitFuture;
  String? _lastPromptSaveError;
  String? get lastPromptSaveError => _lastPromptSaveError;
  String? get conversationSaveError =>
      _conversationSaveFailed ? copy.aiConversationNotSaved : null;
  bool get hasUnsavedConversations => _conversationDirty;

  Future<void> _selectedConversationSaveQueue = Future<void>.value();
  bool _selectedConversationDirty = false;
  final Map<String, AiConversation> _conversations = <String, AiConversation>{};
  String? _selectedConversationId;
  final Map<String, _ChatGenerationState> _generationStates =
      <String, _ChatGenerationState>{};
  final Map<String, bool> _runExpandedByContext = <String, bool>{};

  AppLanguage get language => _language;
  ColorSchemeOption get colorScheme => settings.colorScheme;
  AppPalette get palette => providers.read(appPaletteProvider);
  bool get voiceReplyEnabled => _voiceReplyEnabled;
  bool get voiceReplyAvailable => _ttsService.isAvailable;
  AssistantMode get assistantMode => _assistantMode;
  bool get realtimeVoiceAvailable =>
      _realtimeVoiceService.availability == RealtimeVoiceAvailability.available;
  String get realtimeVoiceAvailabilityMessage =>
      _realtimeVoiceService.availabilityMessage;
  bool get speechAvailable => _speechAvailable;
  bool get isListening => _isListening;
  ValueListenable<double> get speechLevelListenable => _speechLevelNotifier;
  double get speechLevel => _speechLevelNotifier.value;
  String? get speechError => _speechService.lastError;
  bool get isSending => isSendingForContext(useGlobalMode: false);
  bool isSendingForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).isSending;
  List<AiRunEvent> aiRunEventsForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).eventSnapshot;
  String? aiRunIdForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runId;
  DateTime? aiRunStartedAtForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runStartedAt;
  DateTime? aiRunCompletedAtForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runCompletedAt;
  AiRunStatus? aiRunStatusForContext({required bool useGlobalMode}) =>
      _generationStateForContext(useGlobalMode: useGlobalMode).runStatus;
  bool? aiRunExpandedForContext({required bool useGlobalMode}) =>
      _runExpandedByContext[_conversationKeyForContext(
        useGlobalMode: useGlobalMode,
      )];

  void setAiRunExpandedForContext({
    required bool useGlobalMode,
    required bool expanded,
  }) {
    if (_personalMutationsBlocked) return;
    final String key = _conversationKeyForContext(useGlobalMode: useGlobalMode);
    if (_runExpandedByContext[key] == expanded) return;
    _runExpandedByContext[key] = expanded;
    notifyListeners();
  }

  AiAnswerMode get gameAnswerMode => _gameAnswerMode;
  AiAnswerMode get globalAnswerMode => _globalAnswerMode;
  bool get globalUseCurrentGameKnowledge =>
      (_globalUseCurrentGameKnowledge ||
          _globalAnswerMode == AiAnswerMode.knowledgeOnly) &&
      assistantKnowledgeAvailable;
  List<AiConversation> get conversations => _visibleConversations;
  AppCopy get copy => settings.copy;
  List<GameInfo> get games =>
      _resourcesDisposed ? const [] : providers.read(catalogSnapshotProvider);
  bool get hasGames => games.isNotEmpty;
  GameInfo get featuredGame => selectedGame;
  GameInfo get selectedGame => providers.read(selectedGameProvider);

  UnmodifiableListView<ChatMessage> get messages =>
      UnmodifiableListView<ChatMessage>(_messagesForCurrentContext());
  UnmodifiableListView<ChatMessage> messagesForContext({
    required bool useGlobalMode,
  }) => UnmodifiableListView<ChatMessage>(
    _messagesForContext(useGlobalMode: useGlobalMode),
  );

  /// Returns the number of messages stored for a game's conversation.
  ///
  /// The desktop assistant uses this to render a lightweight session list
  /// without exposing the mutable conversation map to the UI layer.
  int messageCountForGame(String gameId) {
    return _conversations[_conversationKeyForGameId(gameId)]?.messageCount ?? 0;
  }

  bool get assistantKnowledgeAvailable =>
      hasGames && !catalog.gameCatalogFailed;

  AiAnswerMode chatAnswerMode({required bool useGlobalMode}) =>
      useGlobalMode && !assistantKnowledgeAvailable
      ? AiAnswerMode.knowledgeThenDirect
      : useGlobalMode
      ? _globalAnswerMode
      : _gameAnswerMode;

  bool allowSmartSupplement({required bool useGlobalMode}) =>
      chatAnswerMode(useGlobalMode: useGlobalMode) ==
      AiAnswerMode.knowledgeThenDirect;

  bool usesIndexedRulesForContext({required bool useGlobalMode}) =>
      usesIndexedRuleEvidence(
        gameId: (useGlobalMode ? selectedGame : assistantGame).id,
        answerMode: chatAnswerMode(useGlobalMode: useGlobalMode),
        useGlobalMode: useGlobalMode,
        useCurrentGameKnowledge: globalUseCurrentGameKnowledge,
      );

  void _recordActivity({
    required AppActivityKind kind,
    required String title,
    required String message,
    DateTime? createdAt,
    String? conversationId,
    String? messageId,
    int? identityEpoch,
  }) {
    if (_personalMutationsBlocked ||
        (identityEpoch != null && identityEpoch != _identityScopeEpoch)) {
      return;
    }
    activityLog.record(
      kind: kind,
      title: title,
      message: message,
      createdAt: createdAt,
      conversationId: conversationId,
      messageId: messageId,
    );
  }

  /// Resolves legacy AI notifications that were persisted before activities
  /// carried a conversation target. New notifications already contain these
  /// fields; migration keeps the existing notification center useful after an
  /// app update without guessing targets for unrelated activity kinds.
  AppActivity resolveActivityTarget(AppActivity activity) {
    if (!_isAiActivity(activity) ||
        (activity.conversationId?.trim().isNotEmpty ?? false)) {
      return activity;
    }
    final String? conversationId = _inferActivityConversationId(activity);
    if (conversationId == null) return activity;
    return activity.copyWith(
      conversationId: conversationId,
      messageId: _inferActivityMessageId(conversationId, activity.createdAt),
    );
  }

  bool _isAiActivity(AppActivity activity) {
    return activity.kind == AppActivityKind.aiCompleted ||
        activity.kind == AppActivityKind.aiFailed;
  }

  Future<void> initialize() {
    if (_controllerDisposed) {
      return Future<void>.error(StateError('Controller is disposed'));
    }
    return _initializationFuture ??= _initializeRetryable();
  }

  Future<void> _initializeRetryable() async {
    try {
      await _initialize();
    } catch (_) {
      // Only an in-flight or successful attempt is shared. Completed stages
      // remain reusable, while a failed stage can be retried in this process.
      _initializationFuture = null;
      rethrow;
    }
  }

  Future<void> _initialize() async {
    if (!_startupDataRestored) {
      await _restoreStartupData();
      _startupDataRestored = true;
    }
    if (!_startupSpeechInitialized) {
      try {
        _speechAvailable = await _speechService.initialize(
          onListeningStopped: _handleListeningStopped,
        );
      } catch (_) {
        _speechAvailable = false;
      }
      _startupSpeechInitialized = true;
    }
    await _ttsService.initialize(_language);
    if (!voiceReplyAvailable) {
      _voiceReplyEnabled = false;
    }
    // Start side effects only after all required startup stages have succeeded.
    _queueConversationSave();
    unawaited(connectivity.initializeLibrary());
    if (!ai.aiApiConfig.accountService) unawaited(ai.ensureAiModelsLoaded());
    notifyListeners();
  }

  Future<void> _restoreStartupData() async {
    await settings.restore();
    await skins.restore();
    _voiceReplyEnabled = await _preferencesService.loadVoiceReplyEnabled();
    final AssistantMode savedAssistantMode = await _preferencesService
        .loadAssistantMode();
    _assistantMode =
        savedAssistantMode == AssistantMode.realtimeVoice &&
            !realtimeVoiceAvailable
        ? AssistantMode.textAndDictation
        : savedAssistantMode;

    _gameAnswerMode = await _preferencesService.loadGameAnswerMode();
    _globalAnswerMode = await _preferencesService.loadGlobalAnswerMode();
    _globalUseCurrentGameKnowledge = await _preferencesService
        .loadGlobalUseCurrentGameKnowledge();
    await ai.restore();
    _selectedConversationId = await _preferencesService
        .loadSelectedConversationId();
    await activityLog.restore();
    await _restoreGameProviders();
    await catalog.restore();
    await _restoreConversations();
    _refreshConversationMetadata();
    activityLog.migrateTargets(resolveActivityTarget);
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
    );
    _syncAssistantSession();
    await _persistSelectedConversationId();
  }

  Future<void> _applyLanguage(AppLanguage next) async {
    final epoch = _identityScopeEpoch;
    await catalog.retryGameCatalog();
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return;
    _refreshConversationMetadata();
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
      syncSelectedGame: false,
    );
    await _persistSelectedConversationId();

    await _ttsService.setLanguage(next);
    notifyListeners();
  }

  Future<void> _refreshCatalogConversations() async {
    if (_controllerDisposed || _personalMutationsBlocked) return;
    _refreshConversationMetadata();
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
      syncSelectedGame: false,
    );
    await _persistSelectedConversationId();
    notifyListeners();
  }

  /// Wait for durable writes before handing off to the platform installer.
  Future<void> prepareForAppUpdate() async {
    final release = await workspace.prepareForAppUpdate();
    release();
  }

  Future<void> _drainLegacyForUpdate() async {
    void checkIdle() {
      if (_switchingIdentityScope ||
          _personalReloadCommit ||
          _controllerDisposed) {
        throw StateError('账号数据正在切换，请稍后重试');
      }
      if (_generationStates.values.any((state) => state.isSending) ||
          _isListening ||
          _startingListening) {
        throw StateError('请先结束 AI 回复或语音输入，再安装更新');
      }
    }

    checkIdle();
    await _commitConversationState();
    await Future.wait<void>([
      _conversationSaveQueue,
      _selectedConversationSaveQueue,
    ]).timeout(const Duration(seconds: 15));
    await _commitConversationState();

    await _preferencesService.drainPersonalWrites().timeout(
      const Duration(seconds: 15),
    );
    checkIdle();
  }

  Future<void> disposeServices() async {
    _controllerDisposed = true;
    ai.resetDiscovery();
    catalog.cancel();
    connectivity.cancel();
    _stopAllGenerations();
    Object? saveFailure;
    StackTrace? saveStack;
    try {
      await Future.wait<void>([
        for (final state in _generationStates.values)
          if (state.finished != null) state.finished!.future,
      ]).timeout(const Duration(seconds: 15));
      await _commitConversationState();
      await activityLog.drainLocalWrites();
      await skins.drainLocalWrites();
    } catch (error, stack) {
      saveFailure = error;
      saveStack = stack;
    }
    await ai.drain();
    await settings.drain();
    await _selectedConversationSaveQueue;
    await Future.wait([
      favorites.drainLocalWrites(),
      recent.drainLocalWrites(),
      searches.drainLocalWrites(),
      gallery.drainLocalWrites(),
      daily.drainLocalWrites(),
      rankings.drainLocalWrites(),
    ]);
    await _speechService.cancelListening();
    await _ttsService.stop();
    _aiService.dispose();
    if (saveFailure == null) await _preferencesService.personalStore?.close();
    if (saveFailure != null) Error.throwWithStackTrace(saveFailure, saveStack!);
  }

  void _notifyListeners() {
    if (!_controllerDisposed) notifyListeners();
  }

  /// High-frequency answer content must not invalidate the application shell.
  final ChangeNotifier assistantContentChanges = ChangeNotifier();
  void _notifyAssistantContent() {
    if (!_controllerDisposed) assistantContentChanges.notifyListeners();
  }

  void _stopAllGenerations() {
    for (final generation in _generationStates.values) {
      generation.stop();
    }
  }

  @override
  void dispose() {
    if (_resourcesDisposed) return;
    _resourcesDisposed = true;
    _controllerDisposed = true;
    _stopAllGenerations();
    ai.resetDiscovery();
    assistantSession.dispose();
    assistantContentChanges.dispose();
    _speechLevelNotifier.dispose();
    providers.dispose();
    super.dispose();
  }
}
