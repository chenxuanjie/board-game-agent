import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../core/localization/app_language.dart';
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
import '../../features/library/state/library_source_provider.dart';
import '../../features/library/state/service_connectivity_provider.dart';
import '../../features/settings/services/preferences_service.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../../features/skins/state/skin_shop_provider.dart';
import 'provider_runtime.dart';
import 'workspace_lifecycle.dart';

ProviderContainer createWorkspace({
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

  ProviderContainer Function(List<Override>)? containerFactory,
}) {
  final store = conversationStore ?? const ConversationStore();
  final identityUserId = preferencesService.identityUserId;
  late final ProviderContainer providers;
  late final AppBootstrap startup;
  final overrides = <Override>[
    assistantServicesProvider.overrideWithValue(
      AssistantServices(
        aiService,
        speechService,
        ttsService,
        realtimeVoiceService ?? const UnconfiguredRealtimeVoiceService(),
        () => startup._abortStartup(),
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
      final scope = providers.read(activeAccountScopeProvider);
      return ({required kind, required title, required message, targetKey}) {
        if (!startup._isClosed &&
            providers
                .read(workspaceLifecycleProvider.notifier)
                .canMutate(scope.epoch)) {
          providers
              .read(activitiesProvider.notifier)
              .record(
                kind: kind,
                title: title,
                message: message,
                targetKey: targetKey,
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
        conversationStore: store.forIdentityScope(
          identityUserId,
          store: preferencesService.personalStore,
        ),
        personalStore: preferencesService.personalStore,
      ),
    ),
    initialColorSchemeProvider.overrideWithValue(
      initialColorScheme ?? defaultColorScheme,
    ),
    languageEffectsProvider.overrideWithValue(
      (language) => startup._applyLanguage(language),
    ),
    aiConfigHooksProvider.overrideWithValue((
      service: aiService,
      invalidate: () =>
          providers.read(aiRunControllerProvider).invalidateActiveRuns(),
      clearRuns: (preserve) => providers
          .read(aiRunControllerProvider)
          .clearIncompatibleRunState(preserveActiveRuns: preserve),
      saveHistory: () =>
          providers.read(conversationListProvider).queueConversationSave(),
    )),
    rankingHooksProvider.overrideWithValue((
      guestVotes: gameVotes,
      remote: favoriteRemoteProvider,
      remoteScope: favoriteScopeProvider,
    )),
    workspacePortsProvider.overrideWithValue((
      preferences: preferencesService,
      conversations: store,
      activate: (scope) => startup._activateScope(scope),
      accountChanged: (target) {
        providers.read(aiConfigProvider.notifier).configureAccountAi(target);
        if (!providers
            .read(aiConfigProvider.notifier)
            .aiApiConfig
            .accountService) {
          unawaited(
            providers.read(aiConfigProvider.notifier).ensureAiModelsLoaded(),
          );
        }
      },
    )),
    ...providerOverrides,
  ];
  providers =
      containerFactory?.call(overrides) ??
      createAppProviderContainer(overrides: overrides);
  startup = providers.read(appBootstrapProvider);
  startup._bind();
  return providers;
}

/// Only startup, account activation and ordered shutdown span feature domains.
final appBootstrapProvider = Provider((ref) => AppBootstrap(ref));

class AppBootstrap {
  AppBootstrap(this._ref) {
    _ref.onDispose(() => _midnight?.cancel());
  }
  final Ref _ref;
  ProviderContainer get providers => _ref.container;
  bool _closing = false;
  bool get _isClosed => _closing || !_ref.mounted;
  int _identityScopeEpoch = 0;
  Future<void>? _initializationFuture;
  bool _startupDataRestored = false;
  Timer? _midnight;

  void scheduleDailyRefresh({bool refreshNow = false}) {
    if (_isClosed) return;
    if (refreshNow) {
      unawaited(
        providers.read(dailyRecommendationsProvider.notifier).generate(),
      );
    }
    _midnight?.cancel();
    final now = DateTime.now();
    _midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () => scheduleDailyRefresh(refreshNow: true),
    );
  }

  void _bind() {
    providers.read(appSettingsProvider);
    providers.read(aiConfigProvider);
    providers.read(activitiesProvider);
    providers.read(skinShopProvider);

    providers.read(assistantSessionProvider);
    providers.read(voiceControllerProvider);
    _bindGameProviders();
    providers.listen(catalogProvider, (previous, next) {
      if ((next.phase == LibraryLoadState.success ||
              next.phase == LibraryLoadState.empty) &&
          !identical(previous?.games, next.games) &&
          !_isClosed) {
        unawaited(
          providers.read(dailyRecommendationsProvider.notifier).generate(),
        );
      }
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
      providers.read(favoritesProvider.notifier).restore(),
      providers
          .read(searchHistoryProvider.notifier)
          .restore(required: switching),
      providers.read(recentGamesProvider.notifier).restore(required: switching),
      providers
          .read(dailyRecommendationsProvider.notifier)
          .restore(required: switching),
      providers.read(gallerySelectionsProvider.notifier).restore(),
    ]);
  }

  Future<void> initialize({bool enableVoice = true}) {
    if (_isClosed) {
      return Future<void>.error(StateError('Workspace is closed'));
    }
    return _initializationFuture ??= _initializeRetryable(enableVoice);
  }

  Future<void> _initializeRetryable(bool enableVoice) async {
    try {
      await _initialize(enableVoice);
    } catch (_) {
      // Only an in-flight or successful attempt is shared. Completed stages
      // remain reusable, while a failed stage can be retried in this process.
      _initializationFuture = null;
      rethrow;
    }
  }

  Future<void> _initialize(bool enableVoice) async {
    if (!_startupDataRestored) {
      await _restoreStartupData();
      _startupDataRestored = true;
    }

    if (enableVoice) {
      await providers.read(voiceControllerProvider).initialize();
    }
    // Start side effects only after all required startup stages have succeeded.
    providers.read(conversationListProvider).queueConversationSave();
    unawaited(
      providers.read(serviceConnectivityProvider.notifier).initializeLibrary(),
    );
    if (!providers.read(aiConfigProvider.notifier).aiApiConfig.accountService) {
      unawaited(
        providers.read(aiConfigProvider.notifier).ensureAiModelsLoaded(),
      );
    }
  }

  Future<void> _restoreStartupData() async {
    await providers.read(appSettingsProvider.notifier).restore();
    await providers.read(skinShopProvider.notifier).restore();

    await providers.read(voiceControllerProvider).restorePreferences();
    await providers.read(conversationListProvider).restorePreferences();
    await providers.read(aiConfigProvider.notifier).restore();
    await providers.read(activitiesProvider.notifier).restore();
    await _restoreGameProviders();
    await providers.read(catalogProvider.notifier).restore();
    await providers.read(conversationListProvider).restore();
    providers.read(assistantSessionProvider).sync();
  }

  Future<void> _applyLanguage(AppLanguage next) async {
    final epoch = _identityScopeEpoch;
    await providers.read(catalogProvider.notifier).retryGameCatalog();
    if (epoch != _identityScopeEpoch ||
        providers.read(workspaceIdentityUnavailableProvider)) {
      return;
    }

    await providers.read(conversationListProvider).refreshMetadata();
    await providers.read(assistantServicesProvider).tts.setLanguage(next);
  }

  Future<void> disposeServices() async {
    _closing = true;
    _midnight?.cancel();
    providers.read(aiConfigProvider.notifier).resetDiscovery();
    providers.read(catalogProvider.notifier).cancel();
    providers.read(serviceConnectivityProvider.notifier).cancel();

    final services = providers.read(assistantServicesProvider)..closing = true;
    final runs = providers.read(aiRunControllerProvider)..stopAll();
    final coordinator = providers.read(workspaceLifecycleProvider.notifier);
    final scope = providers.read(activeAccountScopeProvider);
    const timeout = WorkspaceLifecycleCoordinator.defaultDrainTimeout;

    Future<void> saveAfterGeneration() async {
      // Generation finalizers can enqueue their last local writes.
      try {
        await runs.waitForRuns().timeout(timeout);
      } finally {
        // Still flush pending writes if a run fails to stop. A failure keeps
        // the personal store open for the work that may still be finishing.
        await coordinator.drainForShutdown().timeout(timeout);
      }
    }

    try {
      // Slow or failed audio teardown must not skip the local commit.
      await Future.wait([
        saveAfterGeneration(),
        providers
            .read(voiceControllerProvider)
            .abortTransientWork()
            .timeout(timeout),
      ]);
      await scope.personalStore?.close();
    } finally {
      services.ai.dispose();
    }
  }

  Future<void> _abortStartup() async {
    _identityScopeEpoch++;
    providers.read(aiConfigProvider.notifier).invalidateAiModels();
    providers.read(assistantSessionProvider).sync();

    await _initializationFuture?.timeout(const Duration(seconds: 15));
  }

  Future<void> _activateScope(ActiveAccountScope scope) async {
    providers
        .read(selectedGameIdProvider.notifier)
        .select(
          providers.read(catalogSnapshotProvider).firstOrNull?.id ??
              'puerto-rico',
        );

    _bindGameProviders();

    const hint = ScopeReloadHint(reloadConversations: true);
    final commits = await Future.wait([
      providers.read(conversationListProvider).readForReload(scope, hint),
      providers.read(voiceControllerProvider).readForReload(scope, hint),
      providers.read(aiConfigProvider.notifier).readForReload(scope, hint),
    ]);
    bool current() =>
        !_isClosed &&
        providers.read(activeAccountScopeProvider) == scope &&
        providers.read(workspaceLifecycleProvider).isSwitching;
    if (!current()) return;
    await Future.wait([
      providers.read(skinShopProvider.notifier).restore(),
      providers.read(activitiesProvider.notifier).restore(),
      _restoreGameProviders(switching: true),
    ]);

    if (current()) {
      for (final commit in commits) {
        commit();
      }
    }
  }
}
