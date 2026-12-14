import 'dart:async';

import 'package:app_ai_assistant/model_access.dart';
import 'package:app_core/http_client.dart';
import 'package:app_update/app_update.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:webdav_settings/webdav_settings.dart';
import 'package:window_manager/window_manager.dart';

import 'app/state/app_bootstrap.dart';
import 'app/state/workspace_lifecycle.dart';
import 'core/localization/app_language.dart';
import 'core/platform/android_public_reminders.dart';
import 'core/platform/native_window_surface.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/color_scheme_option.dart';
import 'features/activities/state/activities_provider.dart';
import 'features/assistant/services/account_ai_http_client.dart';
import 'features/assistant/services/ag_ui_conversation.dart';
import 'features/assistant/services/ai_run_telemetry.dart';
import 'features/assistant/services/app_agent_tools.dart';
import 'features/assistant/services/app_navigation_intent.dart';
import 'features/assistant/services/board_game_ai_service.dart';
import 'features/assistant/services/conversation_store.dart';
import 'features/assistant/services/realtime_voice_service.dart';
import 'features/assistant/services/responses_compaction_store.dart';
import 'features/assistant/services/responses_rules_workflow.dart';
import 'features/assistant/services/speech_service.dart';
import 'features/assistant/services/tts_service.dart';
import 'features/assistant/services/web_ai_http_client.dart';
import 'features/assistant/state/ai_config_provider.dart';
import 'features/community/services/android_realtime_reminders.dart';
import 'features/community/state/public_sync_provider.dart';
import 'features/games/models/game_info.dart';
import 'features/games/services/game_manifest_service.dart';
import 'features/games/services/game_vote_service.dart';
import 'features/games/state/browsing_history_provider.dart';
import 'features/games/state/rankings_provider.dart';
import 'features/identity/models/service_configuration.dart';
import 'features/identity/state/account_runtime.dart';
import 'features/identity/state/service_connection_provider.dart';
import 'features/library/state/library_source_provider.dart';
import 'features/library/state/library_updates_provider.dart';
import 'features/library/state/service_connectivity_provider.dart';
import 'features/settings/services/board_game_app_update_service.dart';
import 'features/settings/services/preferences_service.dart';
import 'features/settings/services/public_release_monitor.dart';
import 'features/settings/services/settings_transfer_service.dart';
import 'features/settings/services/workspace_update_service.dart';
import 'features/settings/state/app_settings_provider.dart';
import 'ui/desktop/desktop_responsive.dart';
import 'ui/desktop/desktop_window_frame.dart';
import 'ui/desktop/theme.dart';
import 'ui/desktop/workspace.dart';
import 'ui/mobile/assistant_chat_screen.dart';
import 'ui/mobile/game_detail_screen.dart';
import 'ui/mobile/game_search_screen.dart';
import 'ui/mobile/home_screen.dart';
import 'ui/mobile/library_content.dart';
import 'ui/mobile/settings_screen.dart';
import 'ui/shared/account_screen.dart';
import 'ui/shared/assistant/agent_write_confirmation.dart';
import 'ui/shared/game_ranking_screen.dart';
import 'ui/shared/ranking_navigation.dart';
import 'ui/shared/spatial/spatial_workspace.dart';

@pragma('vm:entry-point')
Future<void> publicReminderMain() => runAndroidRealtimeReminders();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _configureWindowsWindow();

  final preferencesService = PreferencesService();
  final initialColorScheme = await _loadInitialColorScheme(preferencesService);

  final updateStore = SecureWebDavSettingsStore(appId: 'board_game_agent');
  final updateSettingsController = WebDavSettingsController(
    store: updateStore,
    connectionTester: DefaultWebDavConnectionTester(appId: 'board_game_agent'),
  );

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
      providers: providers,
      updateSettingsController: updateSettingsController,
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

class BoardGameAgentApp extends StatefulWidget {
  const BoardGameAgentApp({
    super.key,
    required this.providers,
    required this.updateSettingsController,
    this.rankingNavigation,
    this.writeConfirmation,
  });

  final ProviderContainer providers;
  final WebDavSettingsController updateSettingsController;
  final RankingNavigation? rankingNavigation;
  final AgentWriteConfirmation? writeConfirmation;
  @override
  State<BoardGameAgentApp> createState() => _BoardGameAgentAppState();
}

class _BoardGameAgentAppState extends State<BoardGameAgentApp>
    with WidgetsBindingObserver {
  ProviderContainer get _providerContainer => widget.providers;
  AccountRuntime? get _account =>
      _providerContainer.read(accountStatusProvider)?.actions;

  late final ProviderSubscription<bool> _updates;
  late final SettingsTransferService _transferService = SettingsTransferService(
    aiSettings: _providerContainer.read(aiConfigProvider.notifier),
    webDav: widget.updateSettingsController,
    account: _account,
  );
  late Future<void> _initialization;
  GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final _spatialNavigatorKey = GlobalKey<NavigatorState>();
  final _windowChrome = DesktopWindowChromeObserver(
    workspaceRouteNames: {GameRankingScreen.routeName},
  );
  bool _initializationComplete = false;
  bool _showAccountLoginAtRoot = false;
  bool _startupUpdateCheckScheduled = false;
  late final ProviderSubscription<Uri?> _libraryOrigin;
  late final _releaseMonitor = PublicReleaseMonitor(
    origin: _publicOrigin,
    enabled: () =>
        _providerContainer.read(appSettingsProvider.notifier).checkForUpdates &&
        _account?.dataScopeReady != false,
    platform: kIsWeb
        ? null
        : switch (boardGameUpdateTarget) {
            AppUpdateTarget.android => 'android',
            AppUpdateTarget.windows => 'windows',
            null => null,
          },
    service: _createUpdateService,
    onAvailable: (info) => _providerContainer
        .read(activitiesProvider.notifier)
        .recordAppUpdate(
          version: info.latestVersion!,
          build: info.latestBuild!,
        ),
  );

  Uri _publicOrigin() =>
      _account?.connection.configuration?.origin ??
      Uri.parse(ServiceConfiguration.defaultUpdateOrigin);

  @override
  void initState() {
    super.initState();
    widget.rankingNavigation?.resolveNavigator = _rankingNavigator;
    widget.writeConfirmation?.resolveNavigator = _agentRootNavigator;
    WidgetsBinding.instance.addObserver(this);

    _updates = _providerContainer.listen(
      checkForUpdatesProvider,
      _handleUpdatePreference,
    );
    _libraryOrigin = _providerContainer.listen(
      serviceConnectionProvider.select((connection) => connection?.origin),
      (_, origin) {
        if (_initializationComplete) unawaited(_configurePublicReminders());
        if (origin == null) return;
        // Let the old source and all its projections invalidate first.
        scheduleMicrotask(() {
          if (!mounted ||
              _providerContainer.read(serviceConnectionProvider)?.origin !=
                  origin) {
            return;
          }
          unawaited(
            _providerContainer
                .read(serviceConnectivityProvider.notifier)
                .initializeLibrary(),
          );
        });
      },
      fireImmediately: true,
    );

    _providerContainer
        .read(publicReleaseMonitorProvider.notifier)
        .attach(_releaseMonitor);
    _initialization = _initialize();
  }

  NavigatorState? _agentRootNavigator() {
    final root = _navigatorKey.currentState;
    if (root == null ||
        !_initializationComplete ||
        _showAccountLoginAtRoot ||
        _account?.dataScopeReady == false) {
      return null;
    }
    return root;
  }

  NavigatorState? _rankingNavigator() {
    final root = _agentRootNavigator();
    if (root == null) return null;
    if (_providerContainer.read(colorSchemeProvider) !=
        ColorSchemeOption.spatialCinema) {
      return root;
    }
    // The nested navigator is interactive only while the root workspace is on top.
    return RankingNavigation.currentRoute(root)?.settings.name == '/'
        ? _spatialNavigatorKey.currentState
        : null;
  }

  Route<void>? _agentPageRoute(
    RouteSettings settings, {
    required bool desktop,
  }) {
    final args = settings.arguments;
    if (settings.name != AppPagePresentation.routeName ||
        args is! AppPagePresentation) {
      return null;
    }
    return MaterialPageRoute<void>(
      settings: settings,
      builder: (context) => RankingPresentation.observe(
        context,
        _agentPage(context, args, desktop: desktop),
      ),
    );
  }

  Widget _agentPage(
    BuildContext context,
    AppPagePresentation args, {
    required bool desktop,
  }) {
    final page = args.intent.page;
    if (desktop) {
      return DesktopWorkspace(
        webDavSettingsController: widget.updateSettingsController,
        transferService: _transferService,
        initialPage: switch (page) {
          AppNavigationPage.search => 'home',
          AppNavigationPage.gameDetail => 'gameDetail',
          AppNavigationPage.gameAssistant => 'assistant',
          _ => page.id,
        },
        navigationEntry: true,
        initialSearch: page == AppNavigationPage.search || args.focusSearch,
        initialGame: page == AppNavigationPage.gameDetail ? args.game : null,
        onOpenAbout: _openAbout,
        onCheckUpdates: () => _openAbout(checkOnOpen: true),
      );
    }

    void openGame(GameInfo game) {
      unawaited(
        _providerContainer
            .read(recentGamesProvider.notifier)
            .recordRecentlyViewed(game),
      );
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => GameDetailScreen(game: game)),
      );
    }

    return switch (page) {
      AppNavigationPage.home => HomeScreen(
        initialDestination: 'home',
        onOpenAbout: _openAbout,
        onCheckUpdates: () => _openAbout(checkOnOpen: true),
        transferService: _transferService,
      ),
      AppNavigationPage.settings => MobileSettingsScreen(
        onOpenAbout: _openAbout,
        transferService: _transferService,
      ),
      AppNavigationPage.library => Scaffold(
        appBar: AppBar(
          title: Text(
            _providerContainer
                .read(appSettingsProvider.notifier)
                .copy
                .localized(page.zh, page.en),
          ),
        ),
        body: SafeArea(child: MobileLibraryContent(onOpenGame: openGame)),
      ),
      AppNavigationPage.search ||
      AppNavigationPage.favorites => MobileGameSearchScreen(
        favoritesOnly: page == AppNavigationPage.favorites,
        onOpenGame: openGame,
      ),
      AppNavigationPage.gameDetail => GameDetailScreen(game: args.game!),
      AppNavigationPage.globalAssistant ||
      AppNavigationPage.gameAssistant => AssistantChatScreen(
        useGlobalMode: page == AppNavigationPage.globalAssistant,
        customTitle: page == AppNavigationPage.globalAssistant
            ? _providerContainer
                  .read(appSettingsProvider.notifier)
                  .copy
                  .globalAiTitle
            : null,
      ),
    };
  }

  Timer? _midnight;
  void _scheduleDailyRefresh() {
    _midnight?.cancel();
    final now = DateTime.now();
    _midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        if (!mounted) return;
        unawaited(
          _providerContainer
              .read(dailyRecommendationsProvider.notifier)
              .generate(),
        );
        _scheduleDailyRefresh();
      },
    );
  }

  @override
  void dispose() {
    _midnight?.cancel();
    widget.rankingNavigation?.resolveNavigator = null;
    widget.writeConfirmation?.resolveNavigator = null;
    WidgetsBinding.instance.removeObserver(this);
    _updates.close();
    _libraryOrigin.close();

    _providerContainer.read(publicReleaseMonitorProvider.notifier).attach(null);
    _releaseMonitor.dispose();
    _account?.close();
    unawaited(
      _providerContainer
          .read(appBootstrapProvider)
          .disposeServices()
          .catchError((Object error) {
            if (error is ConversationSaveException) {
              debugPrint('[chat] conversation save failed during shutdown');
            } else {
              debugPrint(
                '[app] service shutdown failed (${error.runtimeType})',
              );
            }
          })
          .whenComplete(_providerContainer.dispose),
    );
    widget.updateSettingsController.dispose();
    _windowChrome.sidebarVisible.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_initializationComplete && state == AppLifecycleState.resumed) {
      unawaited(
        _providerContainer
            .read(dailyRecommendationsProvider.notifier)
            .generate(),
      );
      _scheduleDailyRefresh();
      unawaited(
        _providerContainer
            .read(libraryUpdatesProvider.notifier)
            .checkForLibraryUpdatesQuick(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = Consumer(
      builder: (context, ref, _) {
        ref.watch(appLanguageProvider);
        ref.watch(colorSchemeProvider);
        ref.watch(
          accountStatusProvider.select(
            (a) => (a?.key, a?.ready, a?.session.user != null, a?.error),
          ),
        );
        ref.listen(accountStatusProvider.select((a) => a?.key), (
          previous,
          next,
        ) {
          if (previous == null || previous == next) return;
          _showAccountLoginAtRoot =
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.windows &&
              _account?.isSignedIn == false;
          _navigatorKey = GlobalKey<NavigatorState>();
          _windowChrome.reset();
        });
        ref.listen(
          accountStatusProvider.select(
            (a) => a?.ready == true ? (a!.address, a.key) : null,
          ),
          (_, _) => _releaseMonitor.resetNotificationContext(),
        );
        return _buildApplication(context);
      },
    );
    return UncontrolledProviderScope(container: _providerContainer, child: app);
  }

  Widget _buildApplication(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Theme and workspace must use the same decision, including after a
        // browser resize. Otherwise desktop menus inherit the mobile theme.
        final bool desktopLayout =
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) ||
            (kIsWeb &&
                (DesktopResponsive.supportsDesktopViewport(
                  constraints.biggest,
                )));
        return NativeWindowSurface(
          enabled:
              _providerContainer.read(colorSchemeProvider) ==
              ColorSchemeOption.spatialCinema,
          child: MaterialApp(
            builder: (context, child) {
              final accounts = _account;
              if (accounts == null ||
                  accounts.dataScopeReady ||
                  (_showAccountLoginAtRoot && !accounts.isSignedIn)) {
                return ValueListenableBuilder<bool>(
                  valueListenable: _windowChrome.sidebarVisible,
                  child: child ?? const SizedBox.shrink(),
                  builder: (context, hasSidebar, child) => DesktopWindowFrame(
                    spatial:
                        _providerContainer.read(colorSchemeProvider) ==
                        ColorSchemeOption.spatialCinema,
                    sidebarVisible:
                        desktopLayout &&
                        _initializationComplete &&
                        !_showAccountLoginAtRoot &&
                        hasSidebar &&
                        _providerContainer.read(colorSchemeProvider) !=
                            ColorSchemeOption.spatialCinema,
                    child: child!,
                  ),
                );
              }
              // Remove the prior account's UI from the tree while its writes drain.
              return DesktopWindowFrame(
                spatial:
                    _providerContainer.read(colorSchemeProvider) ==
                    ColorSchemeOption.spatialCinema,
                child: Scaffold(
                  body: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (accounts.error == null)
                          const CircularProgressIndicator()
                        else ...[
                          const Text('账号数据切换未完成'),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => unawaited(accounts.restore()),
                            child: const Text('重试'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
            routes: {
              GameRankingScreen.routeName: (context) =>
                  RankingPresentation.observe(
                    context,
                    desktopLayout
                        ? DesktopWorkspace(
                            webDavSettingsController:
                                widget.updateSettingsController,
                            transferService: _transferService,
                            initialPage: 'rankings',
                            onOpenAbout: _openAbout,
                            onCheckUpdates: () => _openAbout(checkOnOpen: true),
                          )
                        : GameRankingScreen(
                            onOpenGame: (game) {
                              unawaited(
                                _providerContainer
                                    .read(recentGamesProvider.notifier)
                                    .recordRecentlyViewed(game),
                              );
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => GameDetailScreen(game: game),
                                ),
                              );
                            },
                          ),
                  ),
              '/settings/ai': (_) => MobileSettingsScreen(
                transferService: _transferService,
                focusAiSettings: true,
                onOpenAbout: _openAbout,
              ),
            },
            onGenerateRoute: (settings) =>
                _agentPageRoute(settings, desktop: desktopLayout),
            navigatorKey: _navigatorKey,
            navigatorObservers: [_windowChrome],
            title: _providerContainer
                .read(appSettingsProvider.notifier)
                .copy
                .appTitle,
            debugShowCheckedModeBanner: false,
            locale:
                _providerContainer.read(appLanguageProvider) == AppLanguage.en
                ? const Locale('en')
                : const Locale.fromSubtags(
                    languageCode: 'zh',
                    scriptCode: 'Hans',
                  ),
            supportedLocales: const <Locale>[
              Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
              Locale('en'),
            ],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: desktopLayout
                ? buildDesktopTheme(
                    activePalette: _providerContainer.read(appPaletteProvider),
                  )
                : AppTheme.buildTheme(
                    _providerContainer.read(appPaletteProvider),
                  ),
            home: FutureBuilder<void>(
              future: _initialization,
              builder: (context, snapshot) {
                if (!_initializationComplete &&
                    snapshot.connectionState != ConnectionState.done) {
                  return const _StartupScreen();
                }

                if (snapshot.hasError) {
                  return _StartupErrorScreen(
                    onRetry: () {
                      setState(() {
                        _initialization = _initialize();
                      });
                    },
                    message: _providerContainer
                        .read(appSettingsProvider.notifier)
                        .copy
                        .startupDataUnavailable,
                  );
                }

                _scheduleStartupUpdateCheck(context);
                if (_showAccountLoginAtRoot) {
                  return AccountScreen(onBack: _returnFromAccountLogin);
                }
                if (_providerContainer.read(colorSchemeProvider) ==
                    ColorSchemeOption.spatialCinema) {
                  return SpatialWorkspace(
                    navigatorKey: _spatialNavigatorKey,
                    onGenerateRoute: (settings) =>
                        _agentPageRoute(settings, desktop: false),
                    key: ValueKey(_account?.nicknameKey),

                    transferService: _transferService,
                    onOpenAbout: _openAbout,
                    onCheckUpdates: () => _openAbout(checkOnOpen: true),
                  );
                }
                if (desktopLayout) {
                  return DesktopWorkspace(
                    key: ValueKey(_account?.nicknameKey),

                    webDavSettingsController: widget.updateSettingsController,
                    transferService: _transferService,
                    onOpenAbout: _openAbout,
                    onCheckUpdates: () => _openAbout(checkOnOpen: true),
                  );
                }
                return HomeScreen(
                  key: ValueKey(_account?.nicknameKey),

                  transferService: _transferService,
                  onOpenAbout: _openAbout,
                  onCheckUpdates: () => _openAbout(checkOnOpen: true),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _initialize() async {
    _initializationComplete = false;
    try {
      await widget.updateSettingsController.load();
      await _transferService.recover();
      await _providerContainer.read(appBootstrapProvider).initialize();
      await _account?.initialize();
      // Prime statistics even while the ranking entry is hidden. The account
      // coordinator publishes signed-in favorites independently.
      unawaited(
        _providerContainer.read(rankingsProvider).refreshFavoriteRankings(),
      );
      _initializationComplete = true;
      if (mounted) _scheduleDailyRefresh();
      unawaited(_configurePublicReminders());
    } catch (error, stackTrace) {
      debugPrint('[startup] initialization failed: $error');
      debugPrint('$stackTrace');
      rethrow;
    }
  }

  void _scheduleStartupUpdateCheck(BuildContext context) {
    // Web is upgraded by replacing/rebuilding the Docker deployment. Persisted
    // native update preferences must never trigger an installer check here.
    if (kIsWeb ||
        _startupUpdateCheckScheduled ||
        !_providerContainer
            .read(appSettingsProvider.notifier)
            .checkForUpdates) {
      return;
    }
    _startupUpdateCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.mounted) return;
      unawaited(_checkStartupUpdate(context));
    });
  }

  Future<void> _checkStartupUpdate(BuildContext context) async {
    if (kIsWeb) return;
    final release = _providerContainer
        .read(libraryUpdatesProvider.notifier)
        .suspendLibraryUpdatePrompts();
    try {
      await checkForUpdateOnStartup(
        context: context,
        appId: 'board_game_agent',
        updateService: _createUpdateService(),
      );
    } finally {
      release();
    }
  }

  Future<void> _openAbout({bool checkOnOpen = false}) async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    final release = _providerContainer
        .read(libraryUpdatesProvider.notifier)
        .suspendLibraryUpdatePrompts();
    try {
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AppAboutPage(
            checkOnOpen: !kIsWeb && checkOnOpen,
            config: AppAboutConfig(
              appName: _providerContainer
                  .read(appSettingsProvider.notifier)
                  .copy
                  .appTitle,
              subtitle: '桌游入口与统一 AI 助手',
              appIcon: const _BoardGameAppMark(),
              fallbackVersion: '版本不可用',
              fallbackBuild: '—',
              showUpdate: !kIsWeb && boardGameUpdateTarget != null,
              updateCheckSubtitle:
                  boardGameUpdateTarget == AppUpdateTarget.windows
                  ? '检查 Windows 安装包更新'
                  : '检查 Android 安装包更新',
            ),
            updateService: _createUpdateService(),
          ),
        ),
      );
    } finally {
      release();
    }
  }

  AppUpdateService _createUpdateService() => WorkspaceUpdateService(
    create: (beforeInstall) => createBoardGameUpdateService(
      originProvider: _publicOrigin,
      beforeInstall: beforeInstall,
      onWindowsInstallerLaunched: () => windowManager.destroy(),
    ),
    prepare: () async {
      if (_transferService.isBusy) {
        throw AppUpdateFailure('设置正在保存，请完成后重试');
      }
      try {
        return await _providerContainer
            .read(workspaceLifecycleProvider.notifier)
            .prepareForAppUpdate(
              drainAdditionalWrites: () async {
                if (_account?.dataScopeReady == false) {
                  throw StateError('账号数据正在切换');
                }
                if (_transferService.isBusy) throw StateError('设置正在保存');
              },
            );
      } on ConversationSaveException catch (error) {
        throw AppUpdateFailure(error.message);
      } catch (_) {
        throw AppUpdateFailure('请结束正在进行的操作，再重试更新');
      }
    },
  );
  Future<void> _configurePublicReminders() async {
    try {
      await AndroidPublicReminders.configure(
        _publicOrigin(),
        _providerContainer.read(appSettingsProvider.notifier).checkForUpdates,
      );
    } catch (_) {
      // Optional reminder setup must not block normal startup or account state.
    }
  }

  void _handleUpdatePreference(bool? previous, bool enabled) {
    if (_initializationComplete) {
      unawaited(_configurePublicReminders());
    }
    if (previous == false && enabled) {
      unawaited(_account?.publicSync.retry());
    }
  }

  void _returnFromAccountLogin() {
    if (_account?.dataScopeReady != true) return;
    setState(() {
      _showAccountLoginAtRoot = false;
    });
  }
}

class _BoardGameAppMark extends StatelessWidget {
  const _BoardGameAppMark();

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(22),
    child: Image.asset(
      'branding/app_icon.png',
      width: 88,
      height: 88,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
      semanticLabel: '桌游助手应用图标',
    ),
  );
}

class _StartupScreen extends StatelessWidget {
  const _StartupScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      key: ValueKey('app-startup-loading'),
      body: Center(child: CircularProgressIndicator()),
    );
  }
}

class _StartupErrorScreen extends StatelessWidget {
  const _StartupErrorScreen({required this.onRetry, required this.message});

  final VoidCallback onRetry;
  final String message;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.error_outline_rounded, size: 44),
              const SizedBox(height: 14),
              Text('启动失败', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(onPressed: onRetry, child: const Text('重试')),
            ],
          ),
        ),
      ),
    );
  }
}
