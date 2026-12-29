import 'core/platform/android_tv.dart';
import 'features/settings/services/wifi_prefetch_stub.dart'
    if (dart.library.io) 'features/settings/services/wifi_prefetch.dart';
import 'dart:async';

import 'package:app_ai_assistant/model_access.dart';
import 'package:app_core/http_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:webdav_settings/webdav_settings.dart';
import 'package:window_manager/window_manager.dart';

import 'app/board_game_agent_app.dart';
import 'app/state/app_bootstrap.dart';
import 'core/theme/color_scheme_option.dart';
import 'features/assistant/services/account_ai_http_client.dart';
import 'features/assistant/services/ag_ui_conversation.dart';
import 'features/assistant/services/ai_run_telemetry.dart';
import 'app/app_agent_tools.dart';
import 'features/assistant/services/board_game_ai_service.dart';
import 'features/assistant/services/realtime_voice_service.dart';
import 'features/assistant/services/responses_compaction_store.dart';
import 'features/assistant/services/responses_rules_workflow.dart';
import 'features/assistant/services/speech_service.dart';
import 'features/assistant/services/tts_service.dart';
import 'features/assistant/services/web_ai_http_client.dart';
import 'features/community/services/android_realtime_reminders.dart';
import 'features/games/services/game_manifest_service.dart';
import 'features/games/services/game_vote_service.dart';
import 'features/identity/state/account_runtime.dart';
import 'features/library/state/library_source_provider.dart';
import 'features/settings/services/preferences_service.dart';
import 'features/settings/state/settings_transfer_provider.dart';
import 'ui/desktop/desktop_responsive.dart';
import 'ui/shared/assistant/agent_write_confirmation.dart';
import 'ui/shared/ranking_navigation.dart';

@pragma('vm:entry-point')
Future<void> wifiPrefetchMain() => runWifiPrefetch();

@pragma('vm:entry-point')
Future<void> publicReminderMain() => runAndroidRealtimeReminders();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _configureWindowsWindow();

  final preferencesService = PreferencesService();
  final initialColorScheme = await _loadInitialColorScheme(preferencesService);

  late final AccountRuntime accountRuntime;
  AccountAiHttpClient aiTransport() => AccountAiHttpClient(
    account: () => accountRuntime,
    byok: kIsWeb ? WebAiHttpClient() : createAppHttpClient(),
  );
  final modelHttpClient = aiTransport();
  final responsesClient = OpenAiDartResponsesAiClient(
    httpClient: modelHttpClient,
    streamClientFactory: aiTransport,
  );
  final rankingNavigation = RankingNavigation();
  final writeConfirmation = AgentWriteConfirmation();
  late final ProviderContainer providers;
  providers = createWorkspace(
    preferencesService: preferencesService,
    providerOverrides: [
      webDavSettingsControllerProvider.overrideWith((ref) {
        final controller = WebDavSettingsController(
          store: SecureWebDavSettingsStore(appId: 'board_game_agent'),
          connectionTester: DefaultWebDavConnectionTester(
            appId: 'board_game_agent',
          ),
        );
        ref.onDispose(controller.dispose);
        return controller;
      }),
    ],
    initialColorScheme: initialColorScheme,
    gameVotes: GameVoteService(preferences: preferencesService),
    aiService: BoardGameAiService(
      aiClient: OpenAiDartAiClient(
        httpClient: modelHttpClient,
        streamClientFactory: aiTransport,
      ),
      onDispose: modelHttpClient.close,
      agentConversation: AgUiConversation(
        modelHttpClient,
        openRankings: rankingNavigation.open,
        receiptStorage: const FlutterSecureStorage(),
        bindTools: (conversation, prompt, language, history) =>
            bindAppAgentTools(
              context: providers.read(appAgentToolContextProvider),
              navigation: rankingNavigation,
              confirmation: writeConfirmation,
              accountReady: () => accountRuntime.dataScopeReady,
              conversation: conversation,
              prompt: prompt,
              language: language,
              history: history,
              remoteAssets: providers.read(remoteAssetServiceProvider),
            ),
      ),
      responsesWorkflow: ResponsesRulesWorkflow(
        responsesClient: responsesClient,
        compactionStore: SecureResponsesCompactionStore(),
        telemetrySink: SharedPreferencesAiRunTelemetrySink(),
      ),
    ),
    gameManifestService: GameManifestService(),
    speechService: SpeechService(),
    ttsService: TtsService(),
    realtimeVoiceService: const UnconfiguredRealtimeVoiceService(),
  );

  accountRuntime = bindAccount(providers: providers);
  runApp(
    BoardGameAgentApp(
      androidTv: await detectAndroidTv(),
      providers: providers,
      rankingNavigation: rankingNavigation,
      writeConfirmation: writeConfirmation,
    ),
  );
}

Future<void> _configureWindowsWindow() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
  await windowManager.ensureInitialized();
  const WindowOptions options = WindowOptions(
    title: '桌游助手',
    size: DesktopResponsive.desktopWindowDefaultSize,
    minimumSize: DesktopResponsive.desktopWindowMinimumSize,
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: false,
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });
}

Future<ColorSchemeOption> _loadInitialColorScheme(
  PreferencesService preferencesService,
) async {
  try {
    return await preferencesService.loadColorScheme();
  } catch (_) {
    // Keep the native launch path usable even if the preference store is
    // temporarily unavailable. The controller will retry during initialize.
    return defaultColorScheme;
  }
}
