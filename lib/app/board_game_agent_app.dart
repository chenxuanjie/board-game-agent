import '../ui/tv/tv_host.dart';
import '../ui/tv/web_tv_layer.dart';
import '../features/television/tv_controller.dart';
import '../features/television/tv_lan_protocol.dart';
import '../ui/mobile/connect_tv_screen.dart';
import '../core/models/app_activity.dart';
import '../ui/mobile/android_update_page.dart';
import '../ui/shared/library_update_review.dart';
import '../features/library/state/update_history.dart';
import '../core/platform/update_notifications.dart';
import 'package:app_notifications/app_notifications.dart';
import 'dart:async';
import '../features/community/services/android_interactions.dart';
import '../features/community/state/game_comments_provider.dart';
import '../ui/shared/comments/interaction_panel.dart';

import 'package:app_update/app_update.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:window_manager/window_manager.dart';

import '../core/localization/app_language.dart';
import '../core/platform/android_public_reminders.dart';
import '../core/platform/native_window_surface.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/color_scheme_option.dart';
import '../features/activities/state/activities_provider.dart';
import '../features/assistant/services/conversation_store.dart';
import '../features/assistant/state/conversations_provider.dart';
import '../features/community/state/public_sync_provider.dart';
import '../features/games/state/browsing_history_provider.dart';
import '../features/games/state/rankings_provider.dart';
import '../features/identity/models/service_configuration.dart';
import '../features/identity/state/account_runtime.dart';
import '../features/identity/state/service_connection_provider.dart';
import '../features/library/state/library_updates_provider.dart';
import '../features/library/state/service_connectivity_provider.dart';
import '../features/settings/services/board_game_app_update_service.dart';
import '../features/settings/services/public_release_monitor.dart';
import '../features/settings/services/settings_transfer_service.dart';
import '../features/settings/services/workspace_update_service.dart';
import '../features/settings/state/app_settings_provider.dart';
import '../features/settings/state/settings_transfer_provider.dart';
import '../ui/desktop/desktop_responsive.dart';
import '../ui/desktop/desktop_window_frame.dart';
import '../ui/desktop/theme.dart';
import '../ui/desktop/workspace.dart';
import '../ui/mobile/game_detail_screen.dart';
import '../ui/mobile/home_screen.dart';
import '../ui/mobile/settings_screen.dart';
import '../ui/shared/account_screen.dart';
import '../ui/shared/assistant/agent_write_confirmation.dart';
import '../ui/shared/game_ranking_screen.dart';
import '../ui/shared/ranking_navigation.dart';
import '../ui/shared/spatial/spatial_workspace.dart';
import 'agent_page_routes.dart';
import 'state/app_bootstrap.dart';
import 'state/workspace_lifecycle.dart';

class BoardGameAgentApp extends StatefulWidget {
  const BoardGameAgentApp({
    super.key,
    required this.providers,
    this.androidTv = false,
    this.rankingNavigation,
    this.writeConfirmation,
  });

  final bool androidTv;
  final ProviderContainer providers;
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

  ProviderSubscription<dynamic>? _reminderAccount;
  late final ProviderSubscription<bool> _updates;
  SettingsTransferService get _transferService =>
      _providerContainer.read(settingsTransferServiceProvider);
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
    onAvailable: _available,
  );

  StreamSubscription<String>? _notificationTaps;
  ProviderSubscription<bool>? _wifiSetting;
  final Map<String, UpdateTap> _queue = {};
  bool _dispatching = false;
  bool _aboutVisible = false;
  bool _updateVisible = false;
  bool _updateOpened = false;
  final _apkDownload = AndroidApkDownload();
  Timer? _retryTap;

  void _available(AppUpdateInfo info) {
    if (!mounted ||
        !info.isAvailable ||
        info.latestBuild == null ||
        info.latestVersion == null) {
      return;
    }
    final origin = _publicOrigin();
    if (AndroidPublicReminders.supported) _apkDownload.remember(origin, info);
    _providerContainer
        .read(activitiesProvider.notifier)
        .recordAppUpdate(
          version: info.latestVersion!,
          build: info.latestBuild!,
          origin: origin.origin,
        );
    if (AndroidPublicReminders.supported &&
        _providerContainer
            .read(appSettingsProvider)
            .autoDownloadAppUpdateOnWifi) {
      unawaited(WifiUpdates.request(origin, info.latestBuild!));
    }
  }

  Future<void> _readyPackage() async {
    if (!mounted ||
        !_initializationComplete ||
        !AndroidPublicReminders.supported) {
      return;
    }
    final origin = _publicOrigin();
    final status = await WifiUpdates.status(origin);
    if (!mounted ||
        _publicOrigin() != origin ||
        !status.ready ||
        status.version.isEmpty ||
        _account?.dataScopeReady == false) {
      return;
    }
    _providerContainer
        .read(activitiesProvider.notifier)
        .recordAppUpdate(
          version: status.version,
          build: status.build,
          ready: true,
          origin: origin.origin,
        );
  }

  void _enqueueTap(String value) {
    final tap = UpdateTap.parse(value);
    if (tap == null || !mounted) return;
    if (tap.target == NotificationTarget.update && _updateVisible) return;
    _queueTap(value, tap);
  }

  void _queueTap(String value, UpdateTap tap) {
    if (!mounted) return;
    _queue[value] = tap;
    if (_queue.length > 8) _queue.remove(_queue.keys.first);
    _drainTaps();
  }

  void _drainTaps() {
    if (!mounted ||
        _dispatching ||
        _queue.isEmpty ||
        !_initializationComplete) {
      return;
    }
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final nav = _agentRootNavigator();
    final androidUpdate =
        AndroidPublicReminders.supported &&
        _queue.values.first.target == NotificationTarget.update;
    if (nav == null ||
        !androidUpdate &&
            _providerContainer
                .read(libraryUpdatesProvider.notifier)
                .appUpdateInProgress) {
      _retryTap?.cancel();
      _retryTap = Timer(const Duration(milliseconds: 350), _drainTaps);
      return;
    }
    _dispatching = true;
    final key = _queue.keys.first, tap = _queue[key]!;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted || nav != _agentRootNavigator() || nav.overlay == null) {
          return;
        }
        final origin = _publicOrigin();
        if (tap.origin != null && tap.origin != origin.origin) return;
        final context = nav.overlay!.context;
        switch (tap.target) {
          case NotificationTarget.interaction:
            await openAndroidInteractions(
              nav,
              _providerContainer,
              tap.interaction!,
            );
          case NotificationTarget.catalog:
          case NotificationTarget.library:
            final revision = tap.revision;
            if (revision != null) {
              await _providerContainer
                  .read(libraryUpdatesProvider.notifier)
                  .checkForLibraryUpdatesQuick(knownRevision: revision);
            }
            if (!context.mounted || !mounted || origin != _publicOrigin()) {
              return;
            }
            final target = revision == null
                ? null
                : '${catalogScope(origin.origin)}:$revision';
            await showLibraryUpdateReview(
              context,
              targetKey: target,
              editionId: tap.editionId,
            );
          case NotificationTarget.update:
            await _readyPackage();
            if (!mounted || origin != _publicOrigin()) return;
            _readNotice(AppActivityKind.appUpdate, null);
            await _openAbout(checkOnOpen: true);
        }
      } catch (error) {
        debugPrint('[notifications] ${error.runtimeType}');
      } finally {
        _queue.remove(key);
        _dispatching = false;
        _drainTaps();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _readNotice(AppActivityKind kind, String? key) {
    final log = _providerContainer.read(activitiesProvider.notifier);
    for (final a in log.activities) {
      if (a.kind == kind && (key == null || key == a.targetKey)) {
        unawaited(log.markActivityRead(a.id));
        break;
      }
    }
  }

  Uri _publicOrigin() =>
      _account?.connection.configuration?.origin ??
      Uri.parse(ServiceConfiguration.defaultUpdateOrigin);

  @override
  void initState() {
    super.initState();
    widget.rankingNavigation?.resolveNavigator = _rankingNavigator;
    widget.writeConfirmation?.resolveNavigator = _agentRootNavigator;
    WidgetsBinding.instance.addObserver(this);

    if (AndroidPublicReminders.supported) {
      if (boardGameUpdateTarget == AppUpdateTarget.android) {
        _notificationTaps = AppNotifications.taps.listen(
          _enqueueTap,
          onError: (Object _) {},
        );
      }
      WifiUpdates.channel.setMethodCallHandler((call) async {
        if (call.method == 'ready') await _readyPackage();
      });
      _wifiSetting = _providerContainer.listen(
        appSettingsProvider.select((s) => s.autoDownloadAppUpdateOnWifi),
        (_, next) {
          if (_initializationComplete) unawaited(_configurePublicReminders());
        },
      );
      _reminderAccount = _providerContainer.listen(commentsControllerProvider, (
        _,
        next,
      ) {
        if (_initializationComplete) {
          unawaited(_configureInteractionReminders());
        }
      });
    }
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

  @override
  void dispose() {
    widget.rankingNavigation?.resolveNavigator = null;
    widget.writeConfirmation?.resolveNavigator = null;
    WidgetsBinding.instance.removeObserver(this);
    _retryTap?.cancel();
    _apkDownload.dispose();
    _wifiSetting?.close();
    unawaited(_notificationTaps?.cancel());
    if (AndroidPublicReminders.supported) {
      WifiUpdates.channel.setMethodCallHandler(null);
    }
    _reminderAccount?.close();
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
    _windowChrome.sidebarVisible.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_initializationComplete && state == AppLifecycleState.resumed) {
      _drainTaps();
      unawaited(_configurePublicReminders());
      _providerContainer
          .read(appBootstrapProvider)
          .scheduleDailyRefresh(refreshNow: true);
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
                  child: kIsWeb
                      ? WebTvLayer(
                          initialization: _initialization,
                          child: child ?? const SizedBox.shrink(),
                        )
                      : child ?? const SizedBox.shrink(),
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
            initialRoute:
                kIsWeb && TvLanPairing.parse(Uri.base.toString()) != null
                ? '/connect-tv'
                : null,
            routes: {
              if (kIsWeb)
                '/connect-tv': (_) => ConnectTvScreen(
                  account: _providerContainer.read(tvControllerProvider),
                  initialPairing: TvLanPairing.parse(Uri.base.toString()),
                ),
              GameRankingScreen.routeName: (context) =>
                  RankingPresentation.observe(
                    context,
                    desktopLayout
                        ? DesktopWorkspace(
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
                focusAiSettings: true,
                onOpenAbout: _openAbout,
              ),
            },
            onGenerateRoute: (settings) => buildAgentPageRoute(
              settings,
              desktop: desktopLayout,
              providers: _providerContainer,
              openAbout: _openAbout,
            ),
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

                if (widget.androidTv) return const TvHost();
                _scheduleStartupUpdateCheck(context);
                if (_showAccountLoginAtRoot) {
                  return AccountScreen(onBack: _returnFromAccountLogin);
                }
                if (_providerContainer.read(colorSchemeProvider) ==
                    ColorSchemeOption.spatialCinema) {
                  return SpatialWorkspace(
                    navigatorKey: _spatialNavigatorKey,
                    onGenerateRoute: (settings) => buildAgentPageRoute(
                      settings,
                      desktop: false,
                      providers: _providerContainer,
                      openAbout: _openAbout,
                    ),
                    key: ValueKey(_account?.nicknameKey),

                    onOpenAbout: _openAbout,
                    onCheckUpdates: () => _openAbout(checkOnOpen: true),
                  );
                }
                if (desktopLayout) {
                  return DesktopWorkspace(
                    key: ValueKey(_account?.nicknameKey),

                    onOpenAbout: _openAbout,
                    onCheckUpdates: () => _openAbout(checkOnOpen: true),
                  );
                }
                return HomeScreen(
                  key: ValueKey(_account?.nicknameKey),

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
      await _providerContainer.read(webDavSettingsControllerProvider)?.load();
      await _transferService.recover();
      await _providerContainer
          .read(appBootstrapProvider)
          .initialize(enableVoice: !widget.androidTv);
      await _account?.initialize();
      // Prime statistics even while the ranking entry is hidden. The account
      // coordinator publishes signed-in favorites independently.
      unawaited(
        _providerContainer.read(rankingsProvider).refreshFavoriteRankings(),
      );
      _initializationComplete = true;
      unawaited(_pruneStaleActivities());
      _drainTaps();
      if (mounted) {
        _providerContainer.read(appBootstrapProvider).scheduleDailyRefresh();
      }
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
    final service = _createUpdateService();
    try {
      if (AndroidPublicReminders.supported) {
        final origin = _publicOrigin();
        final info = await service.check();
        if (!mounted ||
            !context.mounted ||
            origin != _publicOrigin() ||
            !info.isAvailable ||
            !_providerContainer.read(checkForUpdatesProvider)) {
          return;
        }
        final status = await WifiUpdates.status(origin);
        if (!mounted ||
            !context.mounted ||
            origin != _publicOrigin() ||
            _updateOpened ||
            !_providerContainer.read(checkForUpdatesProvider)) {
          return;
        }
        if (!status.ready || status.build != info.latestBuild) {
          _available(info);
        } else {
          _apkDownload.remember(origin, info);
        }
        if (shouldPromptOnAndroidStartup(info, status)) {
          await _showAndroidUpdate(initial: info, initialStatus: status);
        }
        return;
      }
      if (!context.mounted) return;
      await checkForUpdateOnStartup(
        context: context,
        appId: 'board_game_agent',
        updateService: service,
        disposeUpdateService: false,
      );
    } catch (_) {
      // Startup checks are optional when the service is unreachable.
    } finally {
      service.dispose();
      release();
    }
  }

  Future<void> _showAndroidUpdate({
    AppUpdateInfo? initial,
    PackageState? initialStatus,
  }) async {
    final context = _navigatorKey.currentState?.overlay?.context;
    if (context == null || _updateVisible) return;
    _updateVisible = true;
    _updateOpened = true;
    final release = _providerContainer
        .read(libraryUpdatesProvider.notifier)
        .suspendLibraryUpdatePrompts();
    final service = _createUpdateService();
    final origin = _publicOrigin();
    final chinese = _providerContainer.read(appCopyProvider).isChinese;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AndroidUpdateDialog(
          service: service,
          origin: origin,
          chinese: chinese,
          download: _apkDownload,
          initial: initial,
          initialStatus: initialStatus,
        ),
      );
    } finally {
      _updateVisible = false;
      release();
    }
  }

  Future<void> _pruneStaleActivities() async {
    if (!mounted) return;
    int? installedBuild;
    try {
      final info = await PackageInfo.fromPlatform();
      installedBuild = int.tryParse(info.buildNumber);
    } catch (_) {
      // Tests and unsupported platforms may omit native package metadata.
    }
    if (!mounted) return;
    final activeIds = _providerContainer
        .read(conversationListProvider)
        .records
        .keys
        .toSet();
    _providerContainer
        .read(activitiesProvider.notifier)
        .pruneStale(
          installedBuild: installedBuild,
          activeConversationIds: activeIds,
        );
  }

  Future<void> _openAbout({bool checkOnOpen = false}) async {
    if (checkOnOpen && AndroidPublicReminders.supported) {
      await _showAndroidUpdate();
      return;
    }
    final navigator = _navigatorKey.currentState;
    if (navigator == null || _aboutVisible) return;
    _aboutVisible = true;
    final release = _providerContainer
        .read(libraryUpdatesProvider.notifier)
        .suspendLibraryUpdatePrompts();
    try {
      final android = AndroidPublicReminders.supported;
      final chinese = _providerContainer.read(appCopyProvider).isChinese;
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) {
            final about = AppAboutPage(
              checkOnOpen: !kIsWeb && !android && checkOnOpen,
              config: AppAboutConfig(
                appName: _providerContainer
                    .read(appSettingsProvider.notifier)
                    .copy
                    .appTitle,
                subtitle: '桌游入口与统一 AI 助手',
                appIcon: const _BoardGameAppMark(),
                fallbackVersion: '版本不可用',
                fallbackBuild: '—',
                showUpdate:
                    !android && !kIsWeb && boardGameUpdateTarget != null,
                updateCheckSubtitle:
                    boardGameUpdateTarget == AppUpdateTarget.windows
                    ? '检查 Windows 安装包更新'
                    : '检查 Android 安装包更新',
              ),
              updateService: _createUpdateService(),
            );
            if (!android) return about;
            return Material(
              child: Column(
                children: [
                  Expanded(child: about),
                  AndroidUpdateTile(
                    key: ValueKey(_publicOrigin()),
                    origin: _publicOrigin(),
                    chinese: chinese,
                    download: _apkDownload,
                    onTap: (info) => _showAndroidUpdate(initial: info),
                  ),
                ],
              ),
            );
          },
        ),
      );
    } finally {
      _aboutVisible = false;
      release();
    }
  }

  WorkspaceUpdateService _createUpdateService() => WorkspaceUpdateService(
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
  Future<void> _configureInteractionReminders() async {
    if (!AndroidPublicReminders.supported || !mounted) return;
    final service = _providerContainer.read(commentsControllerProvider);
    try {
      if (service != null && !service.readOnly && service.isActive()) {
        final tap = await AndroidInteractions.takeTap();
        if (tap != null && tap['scope'] == service.scope) {
          _queueTap(
            'interaction:${tap['scope']}:${tap['id']}',
            UpdateTap.interaction(tap),
          );
        }
      }
      if (mounted &&
          identical(
            service,
            _providerContainer.read(commentsControllerProvider),
          )) {
        await AndroidInteractions.bind(service);
      }
    } catch (_) {
      debugPrint('[reminders] account reminder unavailable');
    }
  }

  Future<void> _configurePublicReminders() async {
    if (boardGameUpdateTarget != AppUpdateTarget.android || !mounted) return;
    try {
      await WifiUpdates.configure(
        _publicOrigin(),
        _providerContainer
            .read(appSettingsProvider)
            .autoDownloadAppUpdateOnWifi,
      );
      if (!mounted) return;
      await AndroidPublicReminders.configure(
        _publicOrigin(),
        _providerContainer.read(appSettingsProvider.notifier).checkForUpdates,
      );
    } catch (_) {
      // System notification restrictions must not block in-app updates.
    }
    if (!mounted) return;
    unawaited(_readyPackage());
    await _configureInteractionReminders();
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
