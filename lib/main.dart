import 'features/identity/state/service_connection_provider.dart';
import 'features/community/state/public_sync_provider.dart';
import 'features/assistant/services/conversation_store.dart';
import 'dart:async';
import 'core/platform/native_window_surface.dart';
import 'ui/shared/spatial/spatial_workspace.dart';

import 'package:app_update/app_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'features/settings/state/app_settings_provider.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:app_ai_assistant/model_access.dart';
import 'package:webdav_settings/webdav_settings.dart';
import 'package:window_manager/window_manager.dart';

import 'features/assistant/services/board_game_ai_service.dart';
import 'features/assistant/services/web_ai_http_client.dart';
import 'features/assistant/services/account_ai_http_client.dart';
import 'features/assistant/services/ag_ui_conversation.dart';
import 'package:app_core/http_client.dart';
import 'features/games/services/game_manifest_service.dart';
import 'features/games/services/game_vote_service.dart';
import 'features/settings/services/preferences_service.dart';
import 'features/settings/services/settings_transfer_service.dart';
import 'features/library/state/library_source_provider.dart';

import 'features/settings/services/board_game_app_update_service.dart';
import 'features/settings/services/workspace_update_service.dart';
import 'features/settings/services/public_release_monitor.dart';
import 'features/community/services/android_realtime_reminders.dart';
import 'core/platform/android_public_reminders.dart';
import 'features/assistant/services/speech_service.dart';
import 'features/assistant/services/tts_service.dart';
import 'features/assistant/services/realtime_voice_service.dart';
import 'features/assistant/services/responses_compaction_store.dart';
import 'features/assistant/services/ai_run_telemetry.dart';
import 'features/assistant/services/responses_rules_workflow.dart';
import 'features/identity/services/account_service.dart';
import 'features/identity/models/service_configuration.dart';
import 'app/state/app_controller.dart';

import 'app/state/workspace_lifecycle.dart';
import 'core/localization/app_language.dart';
import 'core/theme/color_scheme_option.dart';
import 'core/theme/app_theme.dart';

import 'ui/mobile/home_screen.dart';
import 'ui/mobile/settings_screen.dart';
import 'ui/mobile/game_detail_screen.dart';
import 'ui/shared/game_ranking_screen.dart';
import 'ui/shared/ranking_navigation.dart';
import 'features/assistant/services/app_agent_tools.dart';
import 'features/assistant/services/app_navigation_intent.dart';
import 'ui/shared/assistant/agent_write_confirmation.dart';
import 'features/games/models/game_info.dart';
import 'ui/mobile/assistant_chat_screen.dart';
import 'ui/mobile/game_search_screen.dart';
import 'ui/mobile/library_content.dart';
import 'ui/shared/account_scope.dart';
import 'ui/shared/account_screen.dart';
import 'ui/desktop/workspace.dart';
import 'ui/desktop/desktop_window_frame.dart';
import 'ui/desktop/desktop_responsive.dart';
import 'ui/desktop/theme.dart';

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

  late final AccountService accountService;
  AccountAiHttpClient aiTransport() => AccountAiHttpClient(
    account: () => accountService,
    byok: kIsWeb ? WebAiHttpClient() : createAppHttpClient(),
  );
  final modelHttpClient = aiTransport();
  final responsesClient = OpenAiDartResponsesAiClient(
    httpClient: modelHttpClient,
    streamClientFactory: aiTransport,
  );
  final rankingNavigation = RankingNavigation();
  final writeConfirmation = AgentWriteConfirmation();
  late final AppController controller;
  String? activeAccountScope() {
    final scope = accountService.currentAccountScope;
    return accountService.dataScopeReady &&
            scope != null &&
            scope == controller.identityUserId
        ? scope
        : null;
  }

  controller = AppController(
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
              controller: controller,
              account: accountService,
              navigation: rankingNavigation,
              confirmation: writeConfirmation,
              accountScope: activeAccountScope,
              conversation: conversation,
              prompt: prompt,
              language: language,
              history: history,
              remoteAssets: controller.providers.read(
                remoteAssetServiceProvider,
              ),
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

  accountService = AccountService(providers: controller.providers);
  runApp(
    BoardGameAgentApp(
      controller: controller,
      updateSettingsController: updateSettingsController,
      accountService: accountService,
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
    required this.controller,
    required this.updateSettingsController,
    this.accountService,
    this.rankingNavigation,
    this.writeConfirmation,
  });

  final AppController controller;
  final WebDavSettingsController updateSettingsController;
  final AccountService? accountService;
  final RankingNavigation? rankingNavigation;
  final AgentWriteConfirmation? writeConfirmation;
  @override
  State<BoardGameAgentApp> createState() => _BoardGameAgentAppState();
}

class _BoardGameAgentAppState extends State<BoardGameAgentApp>
    with WidgetsBindingObserver {
  ProviderContainer get _providerContainer => widget.controller.providers;
  late final ProviderSubscription<bool> _updates;
  late final SettingsTransferService _transferService = SettingsTransferService(
    aiSettings: widget.controller.ai,
    webDav: widget.updateSettingsController,
    account: widget.accountService,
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
  late ({String? key, bool? ready, bool? signedIn, String? error, bool login})
  _lastRootAccount;

  ({String? key, bool? ready, bool? signedIn, String? error, bool login})
  get _rootAccount => (
    key: widget.accountService?.nicknameKey,
    ready: widget.accountService?.dataScopeReady,
    signedIn: widget.accountService?.isSignedIn,
    error: widget.accountService?.error,
    login: _showAccountLoginAtRoot,
  );
  late final ProviderSubscription<Uri?> _libraryOrigin;
  String? _releaseNotificationContext;
  late bool _lastCheckUpdates = widget.controller.settings.checkForUpdates;
  late final _releaseMonitor = PublicReleaseMonitor(
    origin: _publicOrigin,
    enabled: () =>
        widget.controller.settings.checkForUpdates &&
        widget.accountService?.dataScopeReady != false,
    platform: kIsWeb
        ? null
        : switch (boardGameUpdateTarget) {
            AppUpdateTarget.android => 'android',
            AppUpdateTarget.windows => 'windows',
            null => null,
          },
    service: _createUpdateService,
    onAvailable: (info) => widget.controller.activityLog.recordAppUpdate(
      version: info.latestVersion!,
      build: info.latestBuild!,
    ),
  );

  Uri _publicOrigin() =>
      widget.accountService?.connection.configuration?.origin ??
      Uri.parse(ServiceConfiguration.defaultUpdateOrigin);

  @override
  void initState() {
    super.initState();
    widget.rankingNavigation?.resolveNavigator = _rankingNavigator;
    widget.writeConfirmation?.resolveNavigator = _agentRootNavigator;
    WidgetsBinding.instance.addObserver(this);

    _lastRootAccount = _rootAccount;
    _lastCheckUpdates = widget.controller.settings.checkForUpdates;
    _updates = _providerContainer.listen(
      checkForUpdatesProvider,
      (_, enabled) => _handleUpdatePreference(enabled),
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
          unawaited(widget.controller.connectivity.initializeLibrary());
        });
      },
      fireImmediately: true,
    );
    widget.accountService?.addListener(_handleAccountChange);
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
        widget.accountService?.dataScopeReady == false) {
      return null;
    }
    return root;
  }

  NavigatorState? _rankingNavigator() {
    final root = _agentRootNavigator();
    if (root == null) return null;
    if (widget.controller.colorScheme != ColorSchemeOption.spatialCinema) {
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
    final controller = widget.controller;
    final page = args.intent.page;
    if (desktop) {
      return DesktopWorkspace(
        controller: controller,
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
      unawaited(controller.recent.recordRecentlyViewed(game));
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => GameDetailScreen(controller: controller, game: game),
        ),
      );
    }

    return switch (page) {
      AppNavigationPage.home => HomeScreen(
        controller: controller,
        initialDestination: 'home',
        onOpenAbout: _openAbout,
        onCheckUpdates: () => _openAbout(checkOnOpen: true),
        transferService: _transferService,
      ),
      AppNavigationPage.settings => MobileSettingsScreen(
        controller: controller,
        onOpenAbout: _openAbout,
        transferService: _transferService,
      ),
      AppNavigationPage.library => Scaffold(
        appBar: AppBar(
          title: Text(controller.copy.localized(page.zh, page.en)),
        ),
        body: SafeArea(
          child: MobileLibraryContent(
            controller: controller,
            onOpenGame: openGame,
          ),
        ),
      ),
      AppNavigationPage.search ||
      AppNavigationPage.favorites => MobileGameSearchScreen(
        controller: controller,
        favoritesOnly: page == AppNavigationPage.favorites,
        onOpenGame: openGame,
      ),
      AppNavigationPage.gameDetail => GameDetailScreen(
        controller: controller,
        game: args.game!,
      ),
      AppNavigationPage.globalAssistant ||
      AppNavigationPage.gameAssistant => AssistantChatScreen(
        controller: controller,
        useGlobalMode: page == AppNavigationPage.globalAssistant,
        customTitle: page == AppNavigationPage.globalAssistant
            ? controller.copy.globalAiTitle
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
        unawaited(widget.controller.daily.generate());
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
    widget.accountService?.removeListener(_handleAccountChange);
    _providerContainer.read(publicReleaseMonitorProvider.notifier).attach(null);
    _releaseMonitor.dispose();
    widget.accountService?.dispose();
    final controller = widget.controller;
    unawaited(
      controller
          .disposeServices()
          .catchError((Object _) {
            debugPrint('[chat] local save incomplete during service disposal');
          })
          .whenComplete(controller.dispose),
    );
    widget.updateSettingsController.dispose();
    _windowChrome.sidebarVisible.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_initializationComplete && state == AppLifecycleState.resumed) {
      unawaited(widget.controller.daily.generate());
      _scheduleDailyRefresh();
      unawaited(widget.controller.updates.checkForLibraryUpdatesQuick());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = Consumer(
      builder: (context, ref, _) {
        ref.watch(appLanguageProvider);
        ref.watch(colorSchemeProvider);
        return _buildApplication(context);
      },
    );
    final accounts = widget.accountService;
    final scoped = accounts == null
        ? app
        : AccountScope(service: accounts, child: app);
    return UncontrolledProviderScope(
      container: _providerContainer,
      child: scoped,
    );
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
              widget.controller.colorScheme == ColorSchemeOption.spatialCinema,
          child: MaterialApp(
            builder: (context, child) {
              final accounts = widget.accountService;
              if (accounts == null ||
                  accounts.dataScopeReady ||
                  (_showAccountLoginAtRoot && !accounts.isSignedIn)) {
                return ValueListenableBuilder<bool>(
                  valueListenable: _windowChrome.sidebarVisible,
                  child: child ?? const SizedBox.shrink(),
                  builder: (context, hasSidebar, child) => DesktopWindowFrame(
                    spatial:
                        widget.controller.colorScheme ==
                        ColorSchemeOption.spatialCinema,
                    sidebarVisible:
                        desktopLayout &&
                        _initializationComplete &&
                        !_showAccountLoginAtRoot &&
                        hasSidebar &&
                        widget.controller.colorScheme !=
                            ColorSchemeOption.spatialCinema,
                    child: child!,
                  ),
                );
              }
              // Remove the prior account's UI from the tree while its writes drain.
              return DesktopWindowFrame(
                spatial:
                    widget.controller.colorScheme ==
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
                            controller: widget.controller,
                            webDavSettingsController:
                                widget.updateSettingsController,
                            transferService: _transferService,
                            initialPage: 'rankings',
                            onOpenAbout: _openAbout,
                            onCheckUpdates: () => _openAbout(checkOnOpen: true),
                          )
                        : GameRankingScreen(
                            controller: widget.controller,
                            onOpenGame: (game) {
                              unawaited(
                                widget.controller.recent.recordRecentlyViewed(
                                  game,
                                ),
                              );
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => GameDetailScreen(
                                    controller: widget.controller,
                                    game: game,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
              '/settings/ai': (_) => MobileSettingsScreen(
                controller: widget.controller,
                transferService: _transferService,
                focusAiSettings: true,
                onOpenAbout: _openAbout,
              ),
            },
            onGenerateRoute: (settings) =>
                _agentPageRoute(settings, desktop: desktopLayout),
            navigatorKey: _navigatorKey,
            navigatorObservers: [_windowChrome],
            title: widget.controller.copy.appTitle,
            debugShowCheckedModeBanner: false,
            locale: widget.controller.language == AppLanguage.en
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
                ? buildDesktopTheme(activePalette: widget.controller.palette)
                : AppTheme.buildTheme(widget.controller.palette),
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
                    message: widget.controller.copy.startupDataUnavailable,
                  );
                }

                _scheduleStartupUpdateCheck(context);
                if (_showAccountLoginAtRoot) {
                  return AccountScreen(onBack: _returnFromAccountLogin);
                }
                if (widget.controller.colorScheme ==
                    ColorSchemeOption.spatialCinema) {
                  return SpatialWorkspace(
                    navigatorKey: _spatialNavigatorKey,
                    onGenerateRoute: (settings) =>
                        _agentPageRoute(settings, desktop: false),
                    key: ValueKey(widget.accountService?.nicknameKey),
                    controller: widget.controller,
                    transferService: _transferService,
                    onOpenAbout: _openAbout,
                    onCheckUpdates: () => _openAbout(checkOnOpen: true),
                  );
                }
                if (desktopLayout) {
                  return DesktopWorkspace(
                    key: ValueKey(widget.accountService?.nicknameKey),
                    controller: widget.controller,
                    webDavSettingsController: widget.updateSettingsController,
                    transferService: _transferService,
                    onOpenAbout: _openAbout,
                    onCheckUpdates: () => _openAbout(checkOnOpen: true),
                  );
                }
                return HomeScreen(
                  key: ValueKey(widget.accountService?.nicknameKey),
                  controller: widget.controller,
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
      await widget.controller.initialize();
      await widget.accountService?.initialize();
      // Prime statistics even while the ranking entry is hidden. The account
      // coordinator publishes signed-in favorites independently.
      unawaited(widget.controller.rankings.refreshFavoriteRankings());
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
        !widget.controller.settings.checkForUpdates) {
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
    final release = widget.controller.updates.suspendLibraryUpdatePrompts();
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
    final release = widget.controller.updates.suspendLibraryUpdatePrompts();
    try {
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AppAboutPage(
            checkOnOpen: !kIsWeb && checkOnOpen,
            config: AppAboutConfig(
              appName: widget.controller.copy.appTitle,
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
                if (widget.accountService?.dataScopeReady == false) {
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
        widget.controller.settings.checkForUpdates,
      );
    } catch (_) {
      // Optional reminder setup must not block normal startup or account state.
    }
  }

  void _handleUpdatePreference(bool enabled) {
    if (_lastCheckUpdates != enabled && _initializationComplete) {
      unawaited(_configurePublicReminders());
    }
    if (!_lastCheckUpdates && enabled) {
      unawaited(widget.accountService?.publicSync.retry());
    }
    _lastCheckUpdates = enabled;
  }

  void _returnFromAccountLogin() {
    if (widget.accountService?.dataScopeReady != true) return;
    setState(() {
      _showAccountLoginAtRoot = false;
      _lastRootAccount = _rootAccount;
    });
  }

  void _handleAccountChange() {
    if (!mounted) return;
    final account = widget.accountService;
    final key = widget.accountService?.nicknameKey;
    if (_lastRootAccount.key != null && key != _lastRootAccount.key) {
      // Replace the navigation tree and its root destination together. Popping
      // home and then pushing login reveals the home during the route animation.
      _showAccountLoginAtRoot =
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.windows &&
          account?.isSignedIn == false;
      _navigatorKey = GlobalKey<NavigatorState>();
      _windowChrome.reset();
    }
    final notificationContext = account?.dataScopeReady == true
        ? '${account!.connection.serviceAddress}|$key'
        : null;
    if (_releaseNotificationContext != notificationContext) {
      _releaseNotificationContext = notificationContext;
      _releaseMonitor.resetNotificationContext();
    }
    final snapshot = _rootAccount;
    if (snapshot != _lastRootAccount) {
      setState(() => _lastRootAccount = snapshot);
    }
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
