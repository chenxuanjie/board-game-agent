import 'dart:async';

import 'package:board_game_agent/app/state/app_bootstrap.dart';
import 'package:board_game_agent/app/state/browse_session.dart';
import 'package:board_game_agent/app/state/browse_session_provider.dart';
import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_palette.dart';
import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/features/activities/state/activities_provider.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/services/realtime_voice_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/assistant/state/ai_config_provider.dart';
import 'package:board_game_agent/features/assistant/state/ai_run_provider.dart';
import 'package:board_game_agent/features/assistant/state/assistant_session_provider.dart';
import 'package:board_game_agent/features/assistant/state/conversations_provider.dart';
import 'package:board_game_agent/features/assistant/state/voice_provider.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/games/services/game_vote_service.dart';
import 'package:board_game_agent/features/games/services/remote_game_vote_store.dart';
import 'package:board_game_agent/features/games/state/browsing_history_provider.dart';
import 'package:board_game_agent/features/games/state/catalog_provider.dart';
import 'package:board_game_agent/features/games/state/favorites_provider.dart';
import 'package:board_game_agent/features/games/state/gallery_selections_provider.dart';
import 'package:board_game_agent/features/games/state/rankings_provider.dart';
import 'package:board_game_agent/features/identity/state/account_workspace_bridge.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/library/state/document_resolver_provider.dart';
import 'package:board_game_agent/features/library/state/library_resources_provider.dart';
import 'package:board_game_agent/features/library/state/library_updates_provider.dart';
import 'package:board_game_agent/features/library/state/service_connectivity_provider.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/features/settings/state/app_settings_provider.dart';
import 'package:board_game_agent/features/skins/state/skin_shop_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'riverpod_test_harness.dart';

/// Build the production dependency graph with deterministic test ports.
/// Tests own disposal because some explicitly exercise early shutdown.
ProviderContainer createTestWorkspace({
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
}) => createWorkspace(
  containerFactory: (overrides) =>
      createTestProviderContainer(overrides: overrides, autoDispose: false),
  preferencesService: preferencesService,
  aiService: aiService,
  gameManifestService: gameManifestService,
  remoteAssetService: remoteAssetService,
  speechService: speechService,
  ttsService: ttsService,
  realtimeVoiceService: realtimeVoiceService,
  initialColorScheme: initialColorScheme,
  gameVotes: gameVotes,
  favoriteRemoteProvider: favoriteRemoteProvider,
  favoriteScopeProvider: favoriteScopeProvider,
  conversationStore: conversationStore,
  providerOverrides: providerOverrides,
);

/// Short names for assertions; all reads go through the actual container.
extension WorkspaceFixture on ProviderContainer {
  WorkspaceLifecycleCoordinator get workspace =>
      read(workspaceLifecycleProvider.notifier);
  AppSettings get settings => read(appSettingsProvider.notifier);
  SkinShop get skins => read(skinShopProvider.notifier);
  Activities get activityLog => read(activitiesProvider.notifier);
  AiConfig get ai => read(aiConfigProvider.notifier);

  AssistantSessionController get assistantSession =>
      read(assistantSessionProvider);
  Conversations get history => read(conversationListProvider);
  AiRunController get runs => read(aiRunControllerProvider);
  VoiceController get voice => read(voiceControllerProvider);
  WorkspaceTransition get workspaceTransition =>
      read(workspaceTransitionProvider);
  BrowseSession get browseSession => read(browseSessionProvider);
  Favorites get favorites => read(favoritesProvider.notifier);
  RecentGames get recent => read(recentGamesProvider.notifier);
  SearchHistory get searches => read(searchHistoryProvider.notifier);
  GallerySelections get gallery => read(gallerySelectionsProvider.notifier);
  DailyRecommendations get daily => read(dailyRecommendationsProvider.notifier);
  Rankings get rankings => read(rankingsProvider);
  List<GameInfo> get dailyRecommendedGames =>
      read(dailyRecommendedGamesProvider);
  List<GameInfo> get personalizedRecommendedGames =>
      read(personalizedRecommendationsProvider);

  Catalog get catalog => read(catalogProvider.notifier);
  LibraryResources get resources => read(libraryResourcesProvider.notifier);
  LibraryUpdates get updates => read(libraryUpdatesProvider.notifier);
  DocumentResolver get documents => read(documentResolverProvider);
  ServiceConnectivity get connectivity =>
      read(serviceConnectivityProvider.notifier);

  String? get identityUserId => read(activeAccountScopeProvider).scopeKey;
  bool get isSwitchingIdentityScope =>
      read(workspaceIdentityUnavailableProvider);
  bool get preparingUpdate =>
      read(workspaceLifecycleProvider).isPreparingUpdate;
  bool get personalDataIdle =>
      !read(workspaceMutationsBlockedProvider) && workspace.allParticipantsIdle;
  AppLanguage get language => settings.language;
  ColorSchemeOption get colorScheme => settings.colorScheme;
  AppPalette get palette => read(appPaletteProvider);
  AppCopy get copy => settings.copy;
  List<GameInfo> get games => read(catalogSnapshotProvider);
  bool get hasGames => games.isNotEmpty;
  GameInfo get selectedGame => read(selectedGameProvider);
  void selectGame(String gameId) =>
      read(selectedGameIdProvider.notifier).selectForBrowsing(gameId);
  Future<void> initialize() => read(appBootstrapProvider).initialize();
  Future<void> disposeServices() =>
      read(appBootstrapProvider).disposeServices();
  Future<void> prepareForAppUpdate() async {
    final release = await workspace.prepareForAppUpdate();
    release();
  }

  Future<bool> reloadServicePersonalState({bool reloadConversations = true}) =>
      workspace.reloadIfIdle(
        hint: ScopeReloadHint(reloadConversations: reloadConversations),
      );
}
