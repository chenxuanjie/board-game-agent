import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../core/localization/app_copy.dart';
import '../../core/localization/app_language.dart';
import '../../core/models/app_activity.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/activities/state/activities_provider.dart';
import '../../features/assistant/services/ai_service.dart';
import '../../features/assistant/services/conversation_store.dart';
import '../../features/assistant/services/realtime_voice_service.dart';
import '../../features/assistant/services/speech_service.dart';
import '../../features/assistant/services/tts_service.dart';
import '../../features/assistant/state/ai_config_provider.dart';
import '../../features/assistant/state/ai_run_provider.dart';
import '../../features/assistant/state/assistant_domain.dart';
import '../../features/assistant/state/assistant_session_provider.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/assistant/state/voice_provider.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/services/game_manifest_service.dart';
import '../../features/games/services/game_vote_service.dart';
import '../../features/games/services/remote_game_vote_store.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/games/state/favorites_provider.dart';
import '../../features/games/state/gallery_selections_provider.dart';
import '../../features/games/state/rankings_provider.dart';
import '../../features/identity/state/account_workspace_bridge.dart';
import '../../features/library/services/remote_asset_service.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../../features/library/state/library_resources_provider.dart';
import '../../features/library/state/library_source_provider.dart';
import '../../features/library/state/library_updates_provider.dart';
import '../../features/library/state/service_connectivity_provider.dart';
import '../../features/settings/services/preferences_service.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../../features/skins/state/skin_shop_provider.dart';

import 'browse_session.dart';
import 'browse_session_provider.dart';
import 'provider_runtime.dart';
import 'workspace_lifecycle.dart';

export '../../features/library/state/library_source_provider.dart'
    show LibraryLoadState;
export '../../features/assistant/state/ai_config_provider.dart'
    show AiServiceCheckStage;
export '../../features/assistant/state/assistant_model_catalog.dart'
    show AiModelLoadState;

part 'app_controller/identity_scope.dart';

class AppController extends ChangeNotifier {
  late final ProviderContainer providers;
  WorkspaceLifecycleCoordinator get workspace =>
      providers.read(workspaceLifecycleProvider.notifier);
  AppSettings get settings => providers.read(appSettingsProvider.notifier);
  SkinShop get skins => providers.read(skinShopProvider.notifier);
  Activities get activityLog => providers.read(activitiesProvider.notifier);
  AiConfig get ai => providers.read(aiConfigProvider.notifier);

  AssistantSessionController get assistantSession =>
      providers.read(assistantSessionProvider);
  Conversations get history => providers.read(conversationListProvider);
  AiRunController get runs => providers.read(aiRunControllerProvider);
  VoiceController get voice => providers.read(voiceControllerProvider);
  AssistantServices get _assistantServices =>
      providers.read(assistantServicesProvider);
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
       _baseConversationStore = conversationStore ?? const ConversationStore() {
    providers = createAppProviderContainer(
      overrides: [
        assistantServicesProvider.overrideWithValue(
          AssistantServices(
            aiService,
            speechService,
            ttsService,
            realtimeVoiceService ?? const UnconfiguredRealtimeVoiceService(),
            _abortStartup,
          ),
        ),
        gameManifestServiceProvider.overrideWithValue(gameManifestService),
        if (remoteAssetService != null)
          remoteAssetServiceProvider.overrideWith((ref) {
            ref.onDispose(remoteAssetService.dispose);
            return remoteAssetService;
          }),
        catalogReloadedProvider.overrideWith(
          (ref) =>
              () => ref.read(conversationListProvider).onCatalogReloaded(),
        ),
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
          service: aiService,
          invalidate: () => runs.invalidateActiveRuns(),
          clearRuns: (preserve) =>
              runs.clearIncompatibleRunState(preserveActiveRuns: preserve),
          saveHistory: () => history.queueConversationSave(),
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

    providers.read(assistantSessionProvider);
    providers.listen(conversationListProvider, (_, _) => _notifyListeners());
    providers.listen(aiRunControllerProvider, (_, _) => _notifyListeners());
    providers.listen(voiceControllerProvider, (_, _) => _notifyListeners());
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

  PreferencesService _preferencesService;
  final PreferencesService _basePreferencesService;
  final ConversationStore _baseConversationStore;
  String? get identityUserId => _preferencesService.identityUserId;
  bool get _switchingIdentityScope =>
      !_controllerDisposed &&
      providers.read(workspaceIdentityUnavailableProvider);
  bool get isSwitchingIdentityScope => _switchingIdentityScope;
  int _identityScopeEpoch = 0;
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
      workspace.allParticipantsIdle;
  Future<void>? _initializationFuture;
  bool _startupDataRestored = false;
  AppLanguage get _language => settings.language;
  String get _selectedGameId => providers.read(selectedGameIdProvider);
  set _selectedGameId(String id) =>
      providers.read(selectedGameIdProvider.notifier).select(id);
  AppLanguage get language => _language;
  ColorSchemeOption get colorScheme => settings.colorScheme;
  AppPalette get palette => providers.read(appPaletteProvider);
  AppCopy get copy => settings.copy;
  List<GameInfo> get games =>
      _resourcesDisposed ? const [] : providers.read(catalogSnapshotProvider);
  bool get hasGames => games.isNotEmpty;
  GameInfo get featuredGame => selectedGame;
  GameInfo get selectedGame => providers.read(selectedGameProvider);
  void selectGame(String gameId) {
    if (_switchingIdentityScope || _selectedGameId == gameId) return;
    _selectedGameId = gameId;
    _notifyListeners();
  }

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

    await voice.initialize();
    // Start side effects only after all required startup stages have succeeded.
    history.queueConversationSave();
    unawaited(connectivity.initializeLibrary());
    if (!ai.aiApiConfig.accountService) unawaited(ai.ensureAiModelsLoaded());
    notifyListeners();
  }

  Future<void> _restoreStartupData() async {
    await settings.restore();
    await skins.restore();

    await voice.restorePreferences();
    await history.restorePreferences();
    await ai.restore();
    await activityLog.restore();
    await _restoreGameProviders();
    await catalog.restore();
    await history.restore();
    assistantSession.sync();
  }

  Future<void> _applyLanguage(AppLanguage next) async {
    final epoch = _identityScopeEpoch;
    await catalog.retryGameCatalog();
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return;

    await history.refreshMetadata();
    await _assistantServices.tts.setLanguage(next);
    notifyListeners();
  }

  /// Wait for durable writes before handing off to the platform installer.
  Future<void> prepareForAppUpdate() async {
    final release = await workspace.prepareForAppUpdate();
    release();
  }

  Future<void> disposeServices() async {
    _controllerDisposed = true;
    ai.resetDiscovery();
    catalog.cancel();
    connectivity.cancel();

    _assistantServices.closing = true;
    runs.stopAll();
    Object? saveFailure;
    StackTrace? saveStack;
    const timeout = Duration(seconds: 15);
    Future<void> saveAfterGeneration() async {
      await runs.waitForRuns().timeout(timeout);
      // A slow microphone or transport cleanup must not skip the local commit.
      await Future.wait([
        history.commitConversationState(),
        activityLog.drainLocalWrites(),
        skins.drainLocalWrites(),
        runs.drainLocalWrites().timeout(timeout),
      ]);
    }

    try {
      await Future.wait([
        saveAfterGeneration(),
        voice.abortTransientWork().timeout(timeout),
      ]);
    } catch (error, stack) {
      saveFailure = error;
      saveStack = stack;
    }
    await ai.drain();
    await settings.drain();
    await Future.wait([
      favorites.drainLocalWrites(),
      recent.drainLocalWrites(),
      searches.drainLocalWrites(),
      gallery.drainLocalWrites(),
      daily.drainLocalWrites(),
      rankings.drainLocalWrites(),
    ]);

    _assistantServices.ai.dispose();
    if (saveFailure == null) await _preferencesService.personalStore?.close();
    if (saveFailure != null) Error.throwWithStackTrace(saveFailure, saveStack!);
  }

  void _notifyListeners() {
    if (!_controllerDisposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_resourcesDisposed) return;
    _resourcesDisposed = true;
    _controllerDisposed = true;

    _assistantServices.closing = true;
    runs.stopAll();
    ai.resetDiscovery();
    providers.dispose();
    super.dispose();
  }
}
