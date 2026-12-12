import 'dart:collection';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'assistant_session_controller.dart';
import 'browse_session.dart';

import 'package:app_ai_assistant/model_access.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:webdav_sync/webdav_sync.dart' show canonicalJson;
import '../../features/identity/services/board_personal_store.dart';

import '../../features/assistant/models/ai_api_config.dart';
import '../../features/assistant/models/ai_model_policy.dart';
import '../../features/assistant/models/ai_answer_mode.dart';
import '../../features/assistant/models/ai_run.dart';
import '../../features/assistant/models/answer_source.dart';
import '../../features/assistant/models/assistant_mode.dart';
import '../../features/library/models/asset_source_config.dart';
import '../../core/localization/app_language.dart';
import '../../core/models/app_activity.dart';
import '../../features/assistant/models/board_game_ai_answer.dart';
import '../../features/assistant/models/chat_message.dart';
import '../../features/assistant/models/ai_conversation.dart';
import '../../features/library/models/cached_asset.dart';
import '../../core/models/connectivity_status.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/library/models/desktop_library_resource.dart';
import '../../features/games/models/daily_recommendation_record.dart';
import '../../features/games/models/favorite_game_record.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/models/game_ranking_entry.dart';
import '../../features/games/models/game_vote_record.dart';
import '../../features/library/models/game_resource.dart';
import '../../features/library/models/remote_library_update.dart';
import '../../features/games/models/recent_game_record.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/games/models/search_history_record.dart';
import '../../features/assistant/models/evidence_chunk.dart';
import '../../features/assistant/models/rule_citation.dart';
import '../../features/assistant/services/ai_service.dart';
import '../../features/assistant/services/rule_evidence_client.dart';
import '../../features/assistant/services/conversation_store.dart';
import '../../features/settings/services/preferences_service.dart';
import '../../features/games/services/daily_game_recommender.dart';
import '../../features/games/services/personal_game_recommender.dart';
import '../../features/games/services/game_manifest_service.dart';
import '../../features/games/services/game_vote_service.dart';
import '../../features/games/services/game_favorite_ranker.dart';
import '../../features/games/services/remote_game_vote_store.dart';
import '../../features/games/services/national_day_list_controller.dart';
import '../../features/library/services/remote_asset_service.dart';
import '../../features/assistant/services/speech_service.dart';
import '../../features/assistant/services/tts_service.dart';
import '../../features/assistant/services/realtime_voice_service.dart';
import '../../features/assistant/services/ai_error_presenter.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/palette_registry.dart';
import '../../core/localization/app_copy.dart';
import '../../features/skins/models/skin_shop_models.dart';

part 'app_controller/collections.dart';
part 'app_controller/gallery.dart';
part 'app_controller/rankings.dart';
part 'app_controller/ai_configuration.dart';
part 'app_controller/assistant.dart';
part 'app_controller/assistant_run.dart';
part 'app_controller/conversations.dart';
part 'app_controller/service_status.dart';
part 'app_controller/library.dart';
part 'app_controller/catalog.dart';
part 'app_controller/library_updates.dart';
part 'app_controller/documents.dart';
part 'app_controller/identity_scope.dart';
part 'app_controller/skin_shop.dart';

enum AiModelLoadState { idle, loading, success, empty, failure }

enum AiServiceCheckStage { models, chatProbe }

enum LibraryLoadState { idle, loading, success, empty, failure }

/// Result of reading the remote library manifests.
///
class AppController extends ChangeNotifier {
  late final assistantSession = AssistantSessionController(this);
  final browseSession = BrowseSession();
  AppController({
    required PreferencesService preferencesService,
    required AiService aiService,
    required GameManifestService gameManifestService,
    required RemoteAssetService remoteAssetService,
    required SpeechService speechService,
    required TtsService ttsService,
    RealtimeVoiceService? realtimeVoiceService,
    ColorSchemeOption? initialColorScheme,
    GameVoteService? gameVotes,
    RemoteGameVoteStore? Function()? favoriteRemoteProvider,
    String? Function()? favoriteScopeProvider,
    ConversationStore? conversationStore,
  }) : _preferencesService = preferencesService,
       _favoriteRemoteProvider = favoriteRemoteProvider,
       _favoriteScopeProvider = favoriteScopeProvider,
       _gameVotes =
           gameVotes ?? GameVoteService(preferences: preferencesService),
       _basePreferencesService = preferencesService,
       _guestVoteTemplate = gameVotes,
       _baseConversationStore = conversationStore ?? const ConversationStore(),
       _colorScheme = initialColorScheme ?? defaultColorScheme,
       _aiService = aiService,
       _conversationStore = conversationStore ?? const ConversationStore(),
       _gameManifestService = gameManifestService,
       _remoteAssetService = remoteAssetService,
       _speechService = speechService,
       _ttsService = ttsService,
       _realtimeVoiceService =
           realtimeVoiceService ?? const UnconfiguredRealtimeVoiceService() {
    addListener(_syncAssistantSession);
    _conversationStore = _conversationStore.forIdentityScope(identityUserId);
    if (identityUserId != null) {
      _gameVotes.dispose();
      _gameVotes = GameVoteService(preferences: _preferencesService);
    }
  }

  void configureAccountAi(String? scope) {
    _accountAiScope = scope;
    if (scope != null && !_aiApiConfig.isConfigured) {
      // Supply the login default without overwriting a saved BYOK selection.
      _aiApiConfig = AiApiConfig.defaultLoomex;
    }
    if (_aiApiConfig.accountService) {
      _aiApiConfig = _aiApiConfig.copyWith(accountContext: scope ?? '');
      invalidateAiModels();
      if (scope != null) {
        _availableAiModels = const [
          AiModel(id: AiApiConfig.defaultLoomexModel, ownedBy: 'loomex'),
        ];
      }
      _aiConnectivityStatus = ConnectivityStatus.unknown(
        scope == null ? '请登录后使用 Loomex' : '等待检查',
      );
    }
    _notifyListeners();
  }

  PreferencesService _preferencesService;
  final PreferencesService _basePreferencesService;
  final ConversationStore _baseConversationStore;
  GameVoteService _gameVotes;
  final GameVoteService? _guestVoteTemplate;
  GameVoteService get gameVotes => _gameVotes
    ..localSelectionVisibility = (() =>
        !_requirePersonalAccount || identityUserId != null)
    ..canMutate = (() =>
        !_switchingIdentityScope &&
        !_personalReloadCommit &&
        (!_requirePersonalAccount || identityUserId != null))
    ..cachedCountVisibility = (() =>
        identityUserId != null ||
        _gameVotes.remoteProvider != null ||
        _accountReactionProvider != null)
    ..accountScopeProvider = (() =>
        _accountReactionScope ??
        (identityUserId == null ? null : 'account-public-v1.$identityUserId'))
    ..onSaved = _notifyListeners;
  String? get identityUserId => _preferencesService.identityUserId;
  void configureApplicationLibrary(Uri origin) {
    if (_assetSourceConfigs.length == 1 &&
        _assetSourceConfigs.single.id == 'application_service' &&
        _assetSourceConfigs.single.address == origin.origin) {
      return;
    }
    _assetSourceConfigs = [
      AssetSourceConfig(
        id: 'application_service',
        name: '公开资料',
        address: origin.origin,
        testUrl: origin
            .resolve('/v1/apps/board_game_agent/catalog/revision')
            .toString(),
      ),
    ];
    _cancelGameCatalogRequest();
    _gameCatalogGeneration++;
    _gameCatalogFuture = null;
    _games = [];
    _libraryResources = [];
    _resolvedAssetPaths.clear();
    _lastLibraryUpdate = null;
    _libraryLoadState = LibraryLoadState.idle;
    _gameCatalogLoadState = LibraryLoadState.idle;
    _libraryRefreshGeneration++;
    _libraryRefreshFuture = null;
    _invalidateAssetAccessStatus();
  }

  bool _switchingIdentityScope = false;
  bool get isSwitchingIdentityScope => _switchingIdentityScope;
  int _identityScopeEpoch = 0;
  Future<void> _identityScopeQueue = Future<void>.value();
  int _identityScopeRequests = 0;
  Future<void>? _personalReloadWork;
  bool _personalReloadCommit = false;
  bool _controllerDisposed = false;
  bool get personalDataIdle =>
      !_controllerDisposed &&
      !_switchingIdentityScope &&
      !_personalReloadCommit &&
      !_conversationDirty &&
      _conversationWriteOperations == 0 &&
      !_selectedConversationDirty &&
      !_gameVotes.saving &&
      !(_nationalDayList?.saving ?? false) &&
      !_generationStates.values.any((state) => state.isSending) &&
      !_isListening;
  Future<void>? _initializationFuture;
  bool _startupDataRestored = false;
  bool _startupSpeechInitialized = false;
  Future<bool>? _gameCatalogFuture;
  Completer<void>? _gameCatalogAbort;
  Timer? _gameCatalogDeadline;
  String? _gameCatalogRequestKey;
  int _gameCatalogGeneration = 0;
  LibraryLoadState _gameCatalogLoadState = LibraryLoadState.idle;
  bool _gameCatalogFailed = false, _gameCatalogNoticeDismissed = false;
  final List<Future<void>> _voiceOperations = [];
  final Set<Future<void>> _providerCleanups = {};
  bool get anonymousReactionPublishingEnabled =>
      identityUserId == null && !_switchingIdentityScope;
  String? get identityReactionSyncNotice =>
      identityUserId == null ? null : '个人收藏通过账号云同步保存；公共排行与投票统计单独计算。';
  final RemoteGameVoteStore? Function()? _favoriteRemoteProvider;
  final String? Function()? _favoriteScopeProvider;
  GameVoteService? _favoriteStatistics;
  bool _favoriteRecordsLoaded = false;
  final Set<String> _committedFavoriteSlugs = {};
  RemoteGameVoteStore Function(String)? _accountReactionProvider;
  String? _accountReactionScope;
  bool _requirePersonalAccount = false;
  String? Function()? _accountReactionError;
  String? Function()? _accountPublicationError;
  Future<void> Function()? _recoverPublicReactions;
  void configureAccountReactions({
    RemoteGameVoteStore Function(String)? provider,
    String? scope,
    String? Function()? error,
    String? Function()? publicationError,
    Future<void> Function()? recoverRealtime,
    bool? requireAccount,
  }) {
    if (requireAccount != null) _requirePersonalAccount = requireAccount;
    _accountReactionProvider = provider;
    _accountReactionScope = scope;
    _accountReactionError = error;
    _accountPublicationError = publicationError;
    _recoverPublicReactions = recoverRealtime;
    _gameVotes.configureRemote(
      provider == null ? null : () => provider(GameVoteBallot.campaign),
      () => _accountReactionScope,
    );
    _gameVotes.accountSyncError = error;
    _gameVotes.accountPublicationError = publicationError;
    _favoriteStatistics?.accountSyncError = error;
    _favoriteStatistics?.accountPublicationError = publicationError;
  }

  GameVoteService get favoriteStatistics => _favoriteStatistics ??=
      GameVoteService(
          preferences: _preferencesService,
          namespace: GameVoteBallot.favoritesNamespace,
          remoteProvider: () =>
              _accountReactionProvider?.call(
                GameVoteBallot.favoritesNamespace,
              ) ??
              (anonymousReactionPublishingEnabled
                  ? _favoriteRemoteProvider?.call()
                  : null),
          scopeProvider: () =>
              _accountReactionScope ??
              (identityUserId == null
                  ? null
                  : 'account-public-v1.$identityUserId') ??
              (anonymousReactionPublishingEnabled
                  ? _favoriteScopeProvider?.call()
                  : null),
          externalGames: () => _requirePersonalAccount && identityUserId == null
              ? const <String>[]
              : _favoriteRecordsLoaded
              ? _committedFavoriteSlugs
              : null,
          cacheLoader: _preferencesService.loadFavoriteRankingCache,
          cacheSaver: _preferencesService.saveFavoriteRankingCache,
        )
        ..accountSyncError = _accountReactionError
        ..accountPublicationError = _accountPublicationError
        ..cachedCountVisibility = (() =>
            identityUserId != null ||
            _favoriteRemoteProvider != null ||
            _accountReactionProvider != null);
  NationalDayListController? _nationalDayList;
  NationalDayListController get nationalDayList => _nationalDayList ??=
      NationalDayListController(
          preferences: _preferencesService,
          defaultSlugs: () =>
              defaultNationalDayGames.map((game) => game.slug).toList(),
        )
        ..canMutate = (() => !_switchingIdentityScope)
        ..onSaved = _notifyListeners;
  final AiService _aiService;
  ConversationStore _conversationStore;
  final GameManifestService _gameManifestService;
  final RemoteAssetService _remoteAssetService;
  final SpeechService _speechService;
  final TtsService _ttsService;
  final RealtimeVoiceService _realtimeVoiceService;

  AppLanguage _language = AppLanguage.zhHans;
  ColorSchemeOption _colorScheme;
  SkinShopState _skinShopState = SkinShopState.initial();
  bool _voiceReplyEnabled = true;
  AssistantMode _assistantMode = AssistantMode.textAndDictation;
  bool _checkForUpdates = true;
  int? _libraryRequestedRevision;
  bool _speechAvailable = false;
  bool _isListening = false;
  int _listeningSession = 0;
  bool _startingListening = false;
  Future<void>? _listeningStopFuture;
  double _speechLevel = 0;
  String _selectedGameId = 'puerto-rico';
  Map<String, String> _gameGallerySelections = {};
  AiAnswerMode _gameAnswerMode = AiAnswerMode.knowledgeOnly;
  AiAnswerMode _globalAnswerMode = AiAnswerMode.knowledgeThenDirect;
  bool _globalUseCurrentGameKnowledge = false;
  AiApiConfig _aiApiConfig = AiApiConfig.defaultOpenAi;
  String? _accountAiScope;
  List<AiApiConfig> _customAiPresets = <AiApiConfig>[];
  List<AiModel> _availableAiModels = <AiModel>[];
  AiModelLoadState _aiModelLoadState = AiModelLoadState.idle;
  String? _aiModelLoadError;
  Future<List<AiModel>>? _aiModelRefreshFuture;
  String? _aiModelRefreshSignature;
  int _aiModelRefreshGeneration = 0;
  List<AssetSourceConfig> _assetSourceConfigs = [];
  List<GameInfo> _games = <GameInfo>[];
  List<GameInfo>? _personalizedCatalog;
  Set<String> _personalizedFavoriteSlugs = {};
  List<GameInfo> _personalizedSlate = const [];
  List<DesktopLibraryResource> _libraryResources = <DesktopLibraryResource>[];
  LibraryLoadState _libraryLoadState = LibraryLoadState.idle;
  String? _libraryLoadError;
  Future<void>? _libraryRefreshFuture;
  int _libraryRefreshGeneration = 0;
  ConnectivityStatus _aiConnectivityStatus = ConnectivityStatus(
    state: ConnectivityState.unknown,
    message: '未检测',
    checkedAt: DateTime.now(),
  );
  ConnectivityStatus _assetConnectivityStatus = ConnectivityStatus.unknown(
    '未检测',
  );
  final Map<String, ConnectivityStatus> _assetSourceStatuses =
      <String, ConnectivityStatus>{};
  final Map<String, String> _resolvedAssetPaths = <String, String>{};
  Future<void>? _assetStatusRefreshFuture;
  int _assetStatusGeneration = 0;
  Completer<void>? _assetStatusAbort;
  Future<void>? _serviceStatusRefreshFuture;
  Future<void>? _aiServiceStatusRefreshFuture;
  int _aiServiceStatusGeneration = 0;
  RemoteLibraryUpdate? _lastLibraryUpdate;
  bool _checkingLibraryUpdate = false;
  Future<void>? _libraryCheckFuture;
  bool _libraryFullRequested = false;
  bool _libraryUpdateCheckFull = false;
  int? _libraryCheckEpoch;
  String? _libraryCheckSignature;
  bool _initialLibraryFullPending = false;
  int _appUpdateInteractions = 0;
  String? _libraryUpdateError;
  int _libraryContentRevision = 0;
  bool _homeAssetsLoading = false;
  int _homeAssetsLoaded = 0;
  int _homeAssetsTotal = 0;
  Future<void> _conversationSaveQueue = Future<void>.value();
  bool _conversationSaveScheduled = false;
  int _conversationWriteOperations = 0;
  int _selectionWriteVersion = 0;
  bool _saveAllConversations = false;
  final Set<String> _pendingConversationIds = {};
  final Map<String, String> _serializedConversations = {};
  bool _conversationDirty = false;
  bool _conversationSaveFailed = false;
  Future<void>? _conversationCommitFuture;
  String? _lastPromptSaveError;
  String? get lastPromptSaveError => _lastPromptSaveError;
  String? get conversationSaveError =>
      _conversationSaveFailed ? copy.aiConversationNotSaved : null;
  bool get hasUnsavedConversations => _conversationDirty;

  Future<void>? _aiConfigSaveQueue;
  Future<void> _selectedConversationSaveQueue = Future<void>.value();
  bool _selectedConversationDirty = false;
  Future<void> _activitySaveQueue = Future<void>.value();
  bool _activitiesDirty = false;
  int _activitySaveRevision = 0;
  Future<void> _favoriteMutationQueue = Future<void>.value();
  Future<void> _searchHistoryMutationQueue = Future<void>.value();
  Future<void> _recentGamesMutationQueue = Future<void>.value();
  int _searchHistoryStateVersion = 0;
  int _recentGamesStateVersion = 0;
  final Map<String, DateTime> _favoriteCreatedAtBySlug = <String, DateTime>{};
  final Map<String, AiConversation> _conversations = <String, AiConversation>{};
  List<AppActivity> _activities = <AppActivity>[];
  List<SearchHistoryRecord> _searchHistory = <SearchHistoryRecord>[];
  List<RecentGameRecord> _recentGameRecords = <RecentGameRecord>[];
  List<DailyRecommendationRecord> _dailyRecommendationHistory =
      <DailyRecommendationRecord>[];
  Future<void> _dailyRecommendationSaveQueue = Future<void>.value();
  bool _dailyRecommendationsDirty = false;
  String? _selectedConversationId;
  final Map<String, _ChatGenerationState> _generationStates =
      <String, _ChatGenerationState>{};
  final Map<String, bool> _runExpandedByContext = <String, bool>{};

  AppLanguage get language => _language;
  ColorSchemeOption get colorScheme => _colorScheme;
  AppPalette get palette => PaletteRegistry.of(_colorScheme);
  bool get voiceReplyEnabled => _voiceReplyEnabled;
  bool get voiceReplyAvailable => _ttsService.isAvailable;
  AssistantMode get assistantMode => _assistantMode;
  bool get realtimeVoiceAvailable =>
      _realtimeVoiceService.availability == RealtimeVoiceAvailability.available;
  String get realtimeVoiceAvailabilityMessage =>
      _realtimeVoiceService.availabilityMessage;
  bool get checkForUpdates => _checkForUpdates;
  bool get speechAvailable => _speechAvailable;
  bool get isListening => _isListening;
  double get speechLevel => _speechLevel;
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
    if (_switchingIdentityScope) return;
    final String key = _conversationKeyForContext(useGlobalMode: useGlobalMode);
    if (_runExpandedByContext[key] == expanded) return;
    _runExpandedByContext[key] = expanded;
    notifyListeners();
  }

  bool get hasSelectedAiModel => _aiApiConfig.model.trim().isNotEmpty;
  AiModelResolution get selectedAiModelResolution =>
      AiModelPolicy.resolve(_aiApiConfig);
  AiAnswerMode get gameAnswerMode => _gameAnswerMode;
  AiAnswerMode get globalAnswerMode => _globalAnswerMode;
  bool get globalUseCurrentGameKnowledge =>
      _globalUseCurrentGameKnowledge && assistantKnowledgeAvailable;
  AiApiConfig get aiApiConfig => _aiApiConfig;
  bool get accountAiAvailable =>
      _accountAiScope != null && !_switchingIdentityScope;
  List<AiApiConfig> get customAiPresets =>
      List<AiApiConfig>.unmodifiable(_customAiPresets);
  List<AiModel> get availableAiModels =>
      List<AiModel>.unmodifiable(_availableAiModels);
  AiModelLoadState get aiModelLoadState => _aiModelLoadState;
  String? get aiModelLoadError => _aiModelLoadError;
  List<AssetSourceConfig> get assetSourceConfigs =>
      List<AssetSourceConfig>.unmodifiable(_assetSourceConfigs);
  ConnectivityStatus get aiConnectivityStatus => _aiConnectivityStatus;
  ConnectivityStatus get assetConnectivityStatus => _assetConnectivityStatus;
  Map<String, ConnectivityStatus> get assetSourceStatuses =>
      Map<String, ConnectivityStatus>.unmodifiable(_assetSourceStatuses);
  List<DesktopLibraryResource> get libraryResources =>
      List<DesktopLibraryResource>.unmodifiable(_libraryResources);
  LibraryLoadState get libraryLoadState => _libraryLoadState;
  String? get libraryLoadError => _libraryLoadError;
  bool get isRefreshingLibrary => _libraryRefreshFuture != null;
  bool get isRefreshingServiceStatuses => _serviceStatusRefreshFuture != null;
  String? get selectedConversationId => _selectedConversationId;

  void _syncAssistantSession() {
    if (_personalReloadCommit) return;
    assistantSession.synchronize(
      epoch: _identityScopeEpoch,
      selectedId: _switchingIdentityScope ? null : _selectedConversationId,
      containsConversation: _conversations.containsKey,
    );
  }

  List<AppActivity> get activities =>
      List<AppActivity>.unmodifiable(_activities);
  int get unreadActivityCount =>
      _activities.where((AppActivity activity) => !activity.isRead).length;
  bool get selectedConversationIsGlobal =>
      selectedConversation?.scope == AiConversationScope.global;
  AiConversation? get selectedConversation {
    final String? id = _selectedConversationId;
    return id == null ? null : _conversations[id]?.copyWith();
  }

  List<AiConversation> get conversations {
    final List<AiConversation> result = _conversations.values
        .where((item) => !item.isDraft && _isConversationAvailable(item))
        .map((AiConversation conversation) => conversation.copyWith())
        .toList();
    result.sort((AiConversation left, AiConversation right) {
      final time = right.updatedAt.compareTo(left.updatedAt);
      return time == 0 ? left.id.compareTo(right.id) : time;
    });
    return List<AiConversation>.unmodifiable(result);
  }

  RemoteLibraryUpdate? get lastLibraryUpdate => _lastLibraryUpdate;
  String? get libraryUpdateError => _libraryUpdateError;
  int get libraryContentRevision => _libraryContentRevision;
  bool get checkingLibraryUpdate => _checkingLibraryUpdate;
  bool get homeAssetsLoading => _homeAssetsLoading;
  int get homeAssetsLoaded => _homeAssetsLoaded;
  int get homeAssetsTotal => _homeAssetsTotal;
  bool get hasGames => _games.isNotEmpty;
  String? resolvedAssetPath(String remotePath) =>
      _resolvedAssetPaths[remotePath];
  AppCopy get copy => AppCopy(_language);
  List<GameInfo> get games => List<GameInfo>.unmodifiable(_games);
  List<GameInfo> get personalizedRecommendedGames {
    if (_switchingIdentityScope) return const [];
    final favorites = _favoriteCreatedAtBySlug.keys.toSet();
    if (!identical(_personalizedCatalog, _games) ||
        !setEquals(favorites, _personalizedFavoriteSlugs)) {
      _personalizedSlate = const PersonalGameRecommender().recommend(
        catalog: _games,
        favoriteSlugs: favorites,
      );
      _personalizedCatalog = _games;
      _personalizedFavoriteSlugs = favorites;
    }
    return _personalizedSlate;
  }

  List<GameInfo> get dailyRecommendedGames {
    // Missing catalog data must not rewrite an existing daily recommendation
    // history as an empty selection during a recoverable startup failure.
    if (_switchingIdentityScope || _games.isEmpty) return const <GameInfo>[];
    final today = DailyGameRecommender.localDateKey(DateTime.now());
    final before = _dailyRecommendationHistory
        .where((record) => record.date == today)
        .firstOrNull;
    final next = const DailyGameRecommender().update(
      now: DateTime.now(),
      games: _games,
      history: _dailyRecommendationHistory,
      favoriteSlugs: _favoriteCreatedAtBySlug.keys.toSet(),
      recentlyViewed: _recentGameRecords,
    );
    final current = next.where((record) => record.date == today).firstOrNull;
    if (current != null &&
        (before == null || !listEquals(before.gameIds, current.gameIds))) {
      _dailyRecommendationHistory = next;
      _dailyRecommendationsDirty = true;
      final preferences = _preferencesService;
      _dailyRecommendationSaveQueue = _dailyRecommendationSaveQueue
          .then((_) async {
            await preferences.saveDailyRecommendations(next);
            _dailyRecommendationsDirty = false;
          })
          .catchError((Object error) {
            debugPrint('[recommendations] save failed: $error');
          });
    }
    final gamesById = <String, GameInfo>{
      for (final game in _games) game.id: game,
    };
    return List<GameInfo>.unmodifiable(
      current?.gameIds.map((id) => gamesById[id]).whereType<GameInfo>() ??
          const <GameInfo>[],
    );
  }

  List<GameInfo> get favoriteGames {
    final result = _games.where(isFavorite).toList(growable: true)
      ..sort((left, right) {
        final leftCreatedAt =
            _favoriteCreatedAtBySlug[left.slug] ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
        final rightCreatedAt =
            _favoriteCreatedAtBySlug[right.slug] ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
        return rightCreatedAt.compareTo(leftCreatedAt);
      });
    return List<GameInfo>.unmodifiable(result);
  }

  int get favoriteCount => _requirePersonalAccount && identityUserId == null
      ? 0
      : _favoriteCreatedAtBySlug.length;
  List<SearchHistoryRecord> get searchHistory =>
      List<SearchHistoryRecord>.unmodifiable(_searchHistory);

  List<RecentGameRecord> get recentGameRecords =>
      List<RecentGameRecord>.unmodifiable(_recentGameRecords);

  List<GameInfo> get recentlyViewedGames {
    final gamesBySlug = <String, GameInfo>{
      for (final game in _games) game.slug.trim().toLowerCase(): game,
    };
    return List<GameInfo>.unmodifiable(
      _recentGameRecords
          .map((record) => gamesBySlug[record.normalizedGameSlug])
          .whereType<GameInfo>(),
    );
  }

  int get recentlyViewedCount => _recentGameRecords.length;

  bool isFavorite(GameInfo game) {
    if (_requirePersonalAccount && identityUserId == null) return false;
    final slug = game.slug.trim();
    return slug.isNotEmpty && _favoriteCreatedAtBySlug.containsKey(slug);
  }

  GameInfo get featuredGame => selectedGame;
  GameInfo get selectedGame {
    if (_games.isEmpty) {
      return GameInfo.empty();
    }
    return _games.firstWhere(
      (game) => game.id == _selectedGameId,
      orElse: () => _games.first,
    );
  }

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

  bool get assistantKnowledgeAvailable => hasGames && !_gameCatalogFailed;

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
        gameId: featuredGame.id,
        answerMode: chatAnswerMode(useGlobalMode: useGlobalMode),
        useGlobalMode: useGlobalMode,
        useCurrentGameKnowledge: globalUseCurrentGameKnowledge,
      );

  static const int _maxActivities = 50;

  void _recordActivity({
    required AppActivityKind kind,
    required String title,
    required String message,
    DateTime? createdAt,
    String? conversationId,
    String? messageId,
    int? identityEpoch,
  }) {
    if (_switchingIdentityScope ||
        (identityEpoch != null && identityEpoch != _identityScopeEpoch)) {
      return;
    }
    final DateTime occurredAt = createdAt ?? DateTime.now();
    final AppActivity? existing = _activities
        .where((AppActivity activity) => activity.kind == kind)
        .cast<AppActivity?>()
        .firstWhere(
          (AppActivity? activity) => activity != null,
          orElse: () => null,
        );
    final AppActivity activity = AppActivity(
      id: existing?.id ?? 'activity-${DateTime.now().microsecondsSinceEpoch}',
      kind: kind,
      title: title,
      message: message,
      createdAt: occurredAt,
      conversationId: conversationId,
      messageId: messageId,
    );
    _activities = latestActivitiesByKind(<AppActivity>[
      activity,
      ..._activities,
    ], maxEntries: _maxActivities);
    _queueActivitySave();
    notifyListeners();
  }

  void _recordLibraryLoadFailure(String message, {int? identityEpoch}) {
    final String normalized = message.trim();
    if (normalized.isEmpty) return;
    _recordActivity(
      identityEpoch: identityEpoch,
      kind: AppActivityKind.libraryLoadFailed,
      title: copy.activityLibraryLoadFailedTitle,
      message: copy.activityLibraryLoadFailedMessage(normalized),
    );
  }

  void _queueActivitySave() {
    _activitiesDirty = true;
    _activitySaveRevision++;
    _saveActivitySnapshot();
  }

  Future<void> _saveActivitySnapshot() {
    final preferences = _preferencesService;
    final revision = _activitySaveRevision;
    final List<AppActivity> snapshot = List<AppActivity>.from(_activities);
    final operation = _activitySaveQueue.then((_) async {
      await preferences.saveActivities(snapshot);
      if (identical(preferences, _preferencesService) &&
          revision == _activitySaveRevision) {
        _activitiesDirty = false;
      }
    });
    _activitySaveQueue = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {
        debugPrint('[activities] local save failed');
      },
    );
    return operation;
  }

  Future<void> markActivitiesRead() async {
    if (_switchingIdentityScope) return;
    final bool hasUnread = _activities.any(
      (AppActivity activity) => !activity.isRead,
    );
    if (!hasUnread) {
      return;
    }
    _activities = _activities
        .map((AppActivity activity) => activity.copyWith(isRead: true))
        .toList(growable: false);
    _queueActivitySave();
    notifyListeners();
  }

  /// Marks one notification as read without changing the rest of the center.
  /// This is used when a user follows a notification into its target session.
  Future<void> markActivityRead(String activityId) async {
    if (_switchingIdentityScope) return;
    final AppActivity? target = _activities
        .where((AppActivity activity) => activity.id == activityId)
        .cast<AppActivity?>()
        .firstWhere(
          (AppActivity? activity) => activity != null,
          orElse: () => null,
        );
    if (target == null || target.isRead) return;
    _activities = _activities
        .map(
          (AppActivity activity) => activity.id == activityId
              ? activity.copyWith(isRead: true)
              : activity,
        )
        .toList(growable: false);
    _queueActivitySave();
    notifyListeners();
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

  void _migrateActivityTargets() {
    bool changed = false;
    final List<AppActivity> migrated = _activities
        .map((AppActivity item) {
          final AppActivity resolved = resolveActivityTarget(item);
          if (resolved.conversationId != item.conversationId ||
              resolved.messageId != item.messageId) {
            changed = true;
          }
          return resolved;
        })
        .toList(growable: false);
    if (!changed) return;
    _activities = migrated;
    _queueActivitySave();
  }

  String? _inferActivityConversationId(AppActivity activity) {
    // Completed and failed notifications are timestamped next to the answer
    // commit. Prefer that temporal link so a global answer mentioning the
    // featured game's title is not mistaken for a game-scoped session.
    String? nearestId;
    Duration? nearestDistance;
    for (final AiConversation conversation in _conversations.values) {
      final bool hasAssistantMessage = conversation.messages.any(
        (ChatMessage message) => message.role == ChatRole.assistant,
      );
      if (!hasAssistantMessage) continue;
      final Duration distance = _conversationActivityDistance(
        conversation,
        activity.createdAt,
      );
      if (nearestDistance == null || distance < nearestDistance) {
        nearestDistance = distance;
        nearestId = conversation.id;
      }
    }
    if (nearestId != null) return nearestId;

    final RegExpMatch? titleMatch = RegExp(
      r'《([^》]+)》',
    ).firstMatch(activity.message);
    final String? gameTitle = titleMatch?.group(1)?.trim();
    if (gameTitle != null && gameTitle.isNotEmpty) {
      for (final GameInfo game in _games) {
        if (game.title.trim() == gameTitle ||
            game.title.toLowerCase().contains(gameTitle.toLowerCase()) ||
            gameTitle.toLowerCase().contains(game.title.toLowerCase())) {
          final String id = _conversationKeyForGameId(game.id);
          if (_conversations.containsKey(id)) return id;
        }
      }
    }

    return null;
  }

  String? _inferActivityMessageId(String conversationId, DateTime createdAt) {
    final AiConversation? conversation = _conversations[conversationId];
    if (conversation == null) return null;
    ChatMessage? nearest;
    Duration? nearestDistance;
    for (final ChatMessage message in conversation.messages) {
      if (message.role != ChatRole.assistant) continue;
      final Duration distance = message.timestamp.difference(createdAt).abs();
      if (nearestDistance == null || distance < nearestDistance) {
        nearestDistance = distance;
        nearest = message;
      }
    }
    return nearest?.id;
  }

  Duration _conversationActivityDistance(
    AiConversation conversation,
    DateTime createdAt,
  ) {
    Duration? nearest;
    for (final ChatMessage message in conversation.messages) {
      if (message.role != ChatRole.assistant) continue;
      final Duration distance = message.timestamp.difference(createdAt).abs();
      if (nearest == null || distance < nearest) nearest = distance;
    }
    return nearest ?? conversation.updatedAt.difference(createdAt).abs();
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
    unawaited(() async {
      if (_remoteAssetService.usesPublishedLibrary) await retryGameCatalog();
      if (!_controllerDisposed) await _initializeRemoteLibrary();
    }());
    if (_aiApiConfig.isConfigured && !_aiApiConfig.accountService) {
      unawaited(_refreshAiModelsOnInitialize());
    }
    notifyListeners();
  }

  Future<void> _restoreStartupData() async {
    _language = await _preferencesService.loadLanguage();
    _colorScheme = await _preferencesService.loadColorScheme();
    _skinShopState = await _preferencesService.loadSkinShopState();
    await applySeasonalSkinAutoEquip(notify: false);
    _voiceReplyEnabled = await _preferencesService.loadVoiceReplyEnabled();
    final AssistantMode savedAssistantMode = await _preferencesService
        .loadAssistantMode();
    _assistantMode =
        savedAssistantMode == AssistantMode.realtimeVoice &&
            !realtimeVoiceAvailable
        ? AssistantMode.textAndDictation
        : savedAssistantMode;
    _checkForUpdates = await _preferencesService.loadCheckForUpdates();
    _gameAnswerMode = await _preferencesService.loadGameAnswerMode();
    _globalAnswerMode = await _preferencesService.loadGlobalAnswerMode();
    _globalUseCurrentGameKnowledge = await _preferencesService
        .loadGlobalUseCurrentGameKnowledge();
    _customAiPresets = await _preferencesService.loadAiCustomPresets();
    _aiApiConfig = await _preferencesService.loadAiApiConfig();
    _selectedConversationId = await _preferencesService
        .loadSelectedConversationId();
    final List<AppActivity> storedActivities = await _preferencesService
        .loadActivities();
    _activities = latestActivitiesByKind(
      storedActivities,
      maxEntries: _maxActivities,
    );
    if (_activities.length != storedActivities.length) {
      _queueActivitySave();
    }
    try {
      final records = await _preferencesService.loadFavoriteGames();
      _favoriteCreatedAtBySlug
        ..clear()
        ..addEntries(
          records.map(
            (record) => MapEntry(record.gameSlug.trim(), record.createdAt),
          ),
        )
        ..removeWhere((slug, _) => slug.isEmpty);
      _favoriteRecordsLoaded = true;
      _committedFavoriteSlugs
        ..clear()
        ..addAll(_favoriteCreatedAtBySlug.keys);
    } catch (error) {
      debugPrint('[favorites] load failed: $error');
      _favoriteCreatedAtBySlug.clear();
      _favoriteRecordsLoaded = false;
    }
    try {
      _searchHistory = await _preferencesService.loadSearchHistory();
    } catch (error) {
      debugPrint('[search-history] load failed: $error');
      _searchHistory = <SearchHistoryRecord>[];
    }
    try {
      _recentGameRecords = await _preferencesService.loadRecentGames();
    } catch (error) {
      debugPrint('[recent-games] load failed: $error');
      _recentGameRecords = <RecentGameRecord>[];
    }
    try {
      _dailyRecommendationHistory = await _preferencesService
          .loadDailyRecommendations();
    } catch (error) {
      debugPrint('[recommendations] load failed: $error');
      _dailyRecommendationHistory = <DailyRecommendationRecord>[];
    }
    if (_isSaveableCustomPreset(_aiApiConfig)) {
      _customAiPresets = _upsertCustomPreset(_customAiPresets, _aiApiConfig);
      await _preferencesService.saveAiCustomPresets(_customAiPresets);
    }
    if (_remoteAssetService.serviceOrigin case final origin?) {
      configureApplicationLibrary(origin);
    }
    await _restoreGameGallerySelections();
    await _remoteAssetService.restoreCatalog();
    // Restore an origin-scoped SQL snapshot before loading public metadata.
    // Network refresh must not gate accounts, settings or chat.
    if (!_remoteAssetService.usesPublishedLibrary ||
        _remoteAssetService.catalog != null) {
      try {
        await _loadGameCatalog();
      } catch (_) {
        // The catalog lane retains the failure and owns its retry action.
      }
    }
    await _ensureLibraryCacheLoaded();
    _selectedGameId = _resolveSelectedGameId(_selectedGameId);
    await _restoreConversations();
    _refreshConversationMetadata();
    _migrateActivityTargets();
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
    );
    _syncAssistantSession();
    await _persistSelectedConversationId();
    debugPrint(
      '[updates] initialize loaded games: ${_games.map((g) => '${g.slug}:${g.title}').join(', ')}',
    );
    _aiConnectivityStatus = ConnectivityStatus.unknown(
      !_aiApiConfig.isConfigured ? '未配置 AI 服务' : '未检测',
    );
    for (final source in _assetSourceConfigs) {
      _assetSourceStatuses[source.id] = ConnectivityStatus.unknown('未检测');
    }
  }

  Future<void> setLanguage(AppLanguage next) async {
    if (_language == next) {
      return;
    }

    _language = next;
    final epoch = _identityScopeEpoch;
    await retryGameCatalog();
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return;
    _selectedGameId = _resolveSelectedGameId(_selectedGameId);
    _refreshConversationMetadata();
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
    );
    await _persistSelectedConversationId();
    await _preferencesService.saveLanguage(next);
    await _ttsService.setLanguage(next);
    notifyListeners();
  }

  Future<void> reloadGames() async {
    final epoch = _identityScopeEpoch;
    if (!await _loadGameCatalog()) return;
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return;
    _refreshConversationMetadata();
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
    );
    await _persistSelectedConversationId();
    notifyListeners();
  }

  Future<void> setColorScheme(ColorSchemeOption next) async {
    if (_colorScheme == next) {
      return;
    }

    _colorScheme = next;
    await _preferencesService.saveColorScheme(next);
    notifyListeners();
  }

  Future<void> setCheckForUpdates(bool enabled) async {
    if (_checkForUpdates == enabled) return;
    _checkForUpdates = enabled;
    await _preferencesService.saveCheckForUpdates(enabled);
    notifyListeners();
  }

  /// Wait for durable writes before handing the app to a Windows installer.
  Future<void> prepareForAppUpdate() async {
    void checkIdle() {
      if (_generationStates.values.any((state) => state.isSending) ||
          _isListening) {
        throw StateError('请先结束 AI 回复或语音输入，再安装更新');
      }
    }

    checkIdle();
    await _commitConversationState();
    await Future.wait<void>([
      _conversationSaveQueue,
      ?_aiConfigSaveQueue,
      _selectedConversationSaveQueue,
      _drainActivityWrites(),
      _favoriteMutationQueue,
      _searchHistoryMutationQueue,
      _recentGamesMutationQueue,
      _dailyRecommendationSaveQueue,
    ]).timeout(const Duration(seconds: 15));
    await _commitConversationState();
    await _drainActivityWrites();
    checkIdle();
  }

  Future<void> disposeServices() async {
    _controllerDisposed = true;
    _cancelGameCatalogRequest();
    gameVotes.dispose();
    _favoriteStatistics?.dispose();
    _nationalDayList?.dispose();
    for (final _ChatGenerationState generation in _generationStates.values) {
      generation.wasStopped = true;
      final Completer<void>? generationAbort = generation.abort;
      if (generationAbort != null && !generationAbort.isCompleted) {
        generationAbort.complete();
      }
    }
    Object? saveFailure;
    StackTrace? saveStack;
    try {
      await Future.wait<void>([
        for (final state in _generationStates.values)
          if (state.finished != null) state.finished!.future,
      ]).timeout(const Duration(seconds: 15));
      await _commitConversationState();
      await _drainActivityWrites();
    } catch (error, stack) {
      saveFailure = error;
      saveStack = stack;
    }
    await _aiConfigSaveQueue;
    await _selectedConversationSaveQueue;
    await _searchHistoryMutationQueue;
    await _recentGamesMutationQueue;
    await _speechService.cancelListening();
    await _ttsService.stop();
    _aiService.dispose();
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

  @override
  void dispose() {
    _controllerDisposed = true;
    assistantSession.dispose();
    assistantContentChanges.dispose();
    _cancelGameCatalogRequest();
    _invalidateAssetAccessStatus();
    _favoriteStatistics?.dispose();
    super.dispose();
    _remoteAssetService.dispose();
  }
}

class _StreamTextBatcher {
  _StreamTextBatcher(this._onFlush);

  final void Function(String delta) _onFlush;
  final StringBuffer _buffer = StringBuffer();
  Timer? _timer;

  void add(String delta) {
    if (delta.isEmpty) return;
    _buffer.write(delta);
    _timer ??= Timer(const Duration(milliseconds: 40), flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_buffer.isEmpty) return;
    final String delta = _buffer.toString();
    _buffer.clear();
    _onFlush(delta);
  }

  void dispose() {
    flush();
  }
}

class _ChatGenerationState {
  String? userMessageId;
  Completer<void>? finished;
  AiApiConfig? requestConfig;
  bool isSending = false;
  Completer<void>? abort;
  bool wasStopped = false;
  bool syntheticRun = false;
  bool checkpointRestored = false;
  AiRunResult? runResult;
  int runSequence = 0;
  String? runId;
  String? contextKey;
  DateTime? runStartedAt;
  DateTime? runCompletedAt;
  AiRunStatus? runStatus;
  int operationToken = 0;
  int contextEpoch = 0;
  final List<AiRunEvent> runEvents = <AiRunEvent>[];
  final Set<(String, int, AiRunEventType)> eventIds = {};
  List<AiRunEvent>? cachedEvents;
  List<AiRunEvent> get eventSnapshot =>
      cachedEvents ??= List<AiRunEvent>.unmodifiable(runEvents);
  bool useGlobalMode = false;
}
