import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/browse_session_provider.dart';
import '../../../features/activities/state/activities_provider.dart';
import '../../../features/assistant/state/assistant_session_provider.dart';
import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/games/state/browsing_history_provider.dart';
import '../../../features/games/state/catalog_provider.dart';
import '../../../features/games/state/favorites_provider.dart';
import '../../../features/library/state/library_source_provider.dart';
import '../../../features/library/state/library_updates_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import '../personal_account_access.dart';

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import '../../../app/state/browse_session.dart';
import '../../../core/models/app_activity.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/games/models/game_info.dart';
import '../../../features/settings/services/settings_transfer_service.dart';
import '../../desktop/business_panes.dart';
import '../../desktop/desktop_responsive.dart';
import '../../desktop/game_detail_pane.dart';
import '../../desktop/games_pane.dart';
import '../../desktop/national_day_page.dart';
import '../../desktop/settings_pane.dart';
import '../../mobile/game_detail_screen.dart';
import '../../mobile/library_content.dart';
import '../../mobile/national_day_screen.dart';
import '../../mobile/rule_materials_screen.dart';
import '../../mobile/settings_screen.dart';
import '../../mobile/universal_ai_screen.dart';
import '../account_menu.dart';
import '../account_screen.dart';
import '../app_failure_notice.dart';
import '../app_modals.dart';
import '../assistant/desktop_assistant_colors.dart';
import '../game_ranking_screen.dart';
import '../library_catalog_status.dart';
import '../library_update_review.dart';
import '../ranking_navigation.dart';
import 'spatial_banner.dart';
import 'spatial_material.dart';
import 'spatial_primitives.dart';
import 'spatial_recommendations.dart';

part 'spatial_business_pages.dart';

/// Fourth theme: a separate presentation shell, never DesktopWorkspace repaint.
/// Business pages select desktop or touch compositions inside the same shell.
class SpatialWorkspace extends ConsumerStatefulWidget {
  const SpatialWorkspace({
    super.key,
    required this.onOpenAbout,
    this.onCheckUpdates,
    this.transferService,
    this.navigatorKey,
    this.onGenerateRoute,
  });

  final VoidCallback onOpenAbout;
  final VoidCallback? onCheckUpdates;
  final SettingsTransferService? transferService;
  final GlobalKey<NavigatorState>? navigatorKey;
  final RouteFactory? onGenerateRoute;
  @override
  ConsumerState<SpatialWorkspace> createState() => _SpatialWorkspaceState();
}

class _SpatialWorkspaceState extends ConsumerState<SpatialWorkspace> {
  final _localNavigator = GlobalKey<NavigatorState>();
  GlobalKey<NavigatorState> get _navigator =>
      widget.navigatorKey ?? _localNavigator;
  final _search = TextEditingController();
  String _menu = 'home';
  String? _page, _sample;
  GameInfo? _detail;
  final _pageScrolls = <String, ScrollController>{};
  final _collectionBrowse = <String, LibraryBrowseState>{};
  final _favoriteSaving = <String>{};
  final _favoritePreview = <String, bool>{};
  bool _restoringSearch = false;
  bool? _compactLayout;

  @override
  void initState() {
    super.initState();

    _search.addListener(_searchChanged);
  }

  void _searchChanged() {
    if (_restoringSearch) return;
    if (_page == 'games' &&
        ref.read(browseSessionProvider).library.query != _search.text) {
      ref.read(browseSessionProvider).library
        ..query = _search.text
        ..resetPosition();
    }
    if (mounted) setState(() {});
  }

  void _restoreLibrarySearch() {
    final query = ref.read(browseSessionProvider).library.query;
    if (_search.text == query) return;
    _restoringSearch = true;
    _search.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _restoringSearch = false;
  }

  @override
  void dispose() {
    _search.dispose();
    for (final scroll in _pageScrolls.values) {
      scroll.dispose();
    }
    super.dispose();
  }

  void _select(String menu) {
    setState(() {
      _menu = menu;
      _detail = null;
      _page = menu == 'home' ? null : menu;
      if (menu == 'games') _restoreLibrarySearch();
    });
    if (menu == 'games') {
      unawaited(
        ref.read(libraryUpdatesProvider.notifier).checkForLibraryUpdatesQuick(),
      );
    }
    if (menu == 'assistant') {
      ref.read(conversationListProvider).ensureAssistantSession();
    }
  }

  void _openGame(GameInfo game) {
    ref.read(selectedGameIdProvider.notifier).selectForBrowsing(game.id);
    unawaited(
      ref.read(recentGamesProvider.notifier).recordRecentlyViewed(game),
    );
    setState(() => _detail = game);
  }

  void _back() {
    setState(() {
      if (_detail != null) {
        _detail = null;
      } else {
        _page = null;
        _menu = 'home';
      }
    });
  }

  void _askSpatialAi(GameInfo game) {
    if (!ref.read(conversationListProvider).openGameAssistant(game.id)) return;
    setState(() {
      _detail = null;
      _page = _menu = 'assistant';
    });
  }

  void _openDesktopRules(GameInfo game) => _navigator.currentState?.push<void>(
    MaterialPageRoute(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text(game.title)),
        body: DesktopLibraryPane(gameSlug: game.slug),
      ),
    ),
  );

  Future<void> _toggleSpatialFavorite(GameInfo game) async {
    if (!requirePersonalAccount(context)) return;
    if (_favoriteSaving.contains(game.id)) return;
    setState(() {
      _favoriteSaving.add(game.id);
      _favoritePreview[game.id] = !ref
          .read(favoritesProvider.notifier)
          .isFavorite(game);
    });
    var saved = false;
    try {
      saved = await ref.read(favoritesProvider.notifier).toggleFavorite(game);
    } catch (_) {
      saved = false;
    } finally {
      if (mounted) {
        setState(() {
          _favoriteSaving.remove(game.id);
          _favoritePreview.remove(game.id);
        });
        if (!saved) {
          showAppFailureNotice(
            context,
            ref.read(appSettingsProvider.notifier).copy.favoriteSaveFailed,
          );
        }
      }
    }
  }

  Future<void> _activities() async {
    AppActivity? selected;
    var displayed = false;
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) {
        if (!displayed) {
          displayed = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(
                ref.read(activitiesProvider.notifier).markActivitiesRead(),
              );
            }
          });
        }
        final size = MediaQuery.sizeOf(dialogContext);
        return Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: SizedBox(
            width: math.min(420, size.width - 32),
            child: SingleChildScrollView(
              child: DesktopActivityPopup(
                maxHeight: math.min(520, size.height - 64),
                onClose: () => Navigator.of(dialogContext).pop(),
                onActivityTap: (activity) {
                  selected = activity;
                  Navigator.of(dialogContext).pop();
                },
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || selected == null) return;
    final activity = ref
        .read(conversationListProvider)
        .resolveActivityTarget(selected!);
    if (activity.kind == AppActivityKind.appUpdate) {
      (widget.onCheckUpdates ?? widget.onOpenAbout)();
      return;
    }
    if (activity.kind == AppActivityKind.libraryUpdate) {
      await showLibraryUpdateReview(
        _navigator.currentState?.overlay?.context ?? context,
      );
    } else if (activity.kind == AppActivityKind.libraryLoadFailed) {
      _select('downloads');
    } else if (activity.conversationId case final id?) {
      if (!ref
          .read(conversationListProvider)
          .conversations
          .any((item) => item.id == id)) {
        showAppFailureNotice(
          context,
          ref
              .read(appSettingsProvider.notifier)
              .copy
              .activityConversationUnavailable,
        );
        return;
      }
      ref
          .read(assistantSessionProvider)
          .selectConversation(id, messageId: activity.messageId);
      setState(() {
        _detail = null;
        _menu = _page = 'assistant';
      });
    } else if (activity.kind == AppActivityKind.aiCompleted ||
        activity.kind == AppActivityKind.aiFailed) {
      showAppFailureNotice(
        context,
        ref
            .read(appSettingsProvider.notifier)
            .copy
            .activityConversationUnavailable,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(catalogProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(favoritesProvider);
    ref.watch(personalizedRecommendationsProvider);
    ref.watch(recentGamesProvider);
    return Scaffold(
      key: const ValueKey('spatial-workspace'),
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(
        builder: (context, box) {
          final mobile = box.maxWidth < 760,
              tablet = box.maxWidth >= 760 && box.maxWidth < 1020;
          if (_compactLayout != mobile) {
            _compactLayout = mobile;
            if (_page == 'games') _restoreLibrarySearch();
          }
          final assistantRail =
              !mobile && _page == 'assistant' && _detail == null;
          final width = mobile
              ? box.maxWidth * .95
              : tablet
              ? box.maxWidth * .94
              : math.min(assistantRail ? 1480.0 : 1160.0, box.maxWidth - 32);
          final height = mobile
              ? box.maxHeight * .94
              : math.min(tablet ? 720.0 : 710.0, box.maxHeight - 64);
          final nativeDesktop =
              !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
          final panel = SpatialGlass(
            key: const ValueKey('spatial-glass-window'),
            embedded: nativeDesktop,
            child: Row(
              children: [
                if (assistantRail)
                  _assistantRail()
                else if (!mobile)
                  _sidebar(tablet),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, contentBox) => DesktopMetricsScope(
                      metrics: DesktopResponsive.metricsFor(contentBox.biggest),
                      child: NavigatorPopHandler<void>(
                        onPopWithResult: (_) => _navigator.currentState?.pop(),
                        child: Navigator(
                          key: _navigator,
                          onGenerateRoute: (settings) {
                            if (settings.name == '/settings/ai') {
                              return MaterialPageRoute<void>(
                                settings: settings,
                                builder: (context) => LayoutBuilder(
                                  builder: (_, box) => _settingsPage(
                                    wide:
                                        MediaQuery.sizeOf(context).width >= 760,
                                    focusAi: true,
                                  ),
                                ),
                              );
                            }
                            if (settings.name == GameRankingScreen.routeName) {
                              return MaterialPageRoute<void>(
                                settings: settings,
                                builder: (context) =>
                                    RankingPresentation.observe(
                                      context,
                                      GameRankingScreen(onOpenGame: _openGame),
                                    ),
                              );
                            }
                            return widget.onGenerateRoute?.call(settings);
                          },
                          pages: [
                            MaterialPage<void>(
                              key: const ValueKey('spatial-home-route'),
                              child: _home(mobile: mobile, tablet: tablet),
                            ),
                            if (_page != null)
                              MaterialPage<void>(
                                key: ValueKey('spatial-$_page-route'),
                                child: _businessPage(
                                  wide: !mobile,
                                  viewportWidth: box.maxWidth,
                                ),
                              ),
                            if (_detail != null)
                              MaterialPage<void>(
                                key: ValueKey('spatial-detail-${_detail!.id}'),
                                child: _detailPage(wide: !mobile),
                              ),
                          ],
                          onDidRemovePage: (page) {
                            if (!mounted) return;
                            if (_detail != null &&
                                page.key ==
                                    ValueKey('spatial-detail-${_detail!.id}')) {
                              setState(() => _detail = null);
                            } else if (_page != null &&
                                page.key == ValueKey('spatial-$_page-route')) {
                              setState(() {
                                _page = null;
                                _menu = 'home';
                              });
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
          if (nativeDesktop) {
            return SizedBox.expand(
              key: const ValueKey('spatial-native-panel'),
              child: panel,
            );
          }
          return Stack(
            children: [
              const Positioned.fill(child: SpatialScene()),
              Positioned(
                top: 20,
                right: mobile ? 20 : 45,
                child: const SpatialCapsule(),
              ),
              Center(
                child: Padding(
                  padding: EdgeInsets.only(bottom: mobile ? 12 : 28),
                  child: SizedBox(
                    width: width,
                    height: math.max(200, height),
                    child: panel,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static const _mainItems = [
    ('home', '首页', Icons.home_rounded),
    ('games', '桌游库', Icons.grid_view_rounded),
    ('rankings', '排行榜', Icons.local_fire_department_rounded),
    ('favorites', '我的喜欢', Icons.add_rounded),
    ('assistant', 'AI 助手', Icons.auto_awesome_rounded),
  ];
  static const _collectionItems = [
    ('recent', '最近浏览', Icons.history_rounded),
    ('downloads', '资料下载', Icons.download_rounded),
    ('account', '账户', Icons.person_outline_rounded),
    ('settings', '设置', Icons.tune_rounded),
  ];

  Widget _assistantRail() {
    final palette = DesktopAssistantColors.palette(context);
    final items = [..._mainItems, ..._collectionItems];
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final english = <String, String>{
      'home': 'Home',
      'games': 'Game Library',
      'rankings': 'Rankings',
      'favorites': 'My Likes',
      'assistant': 'AI Assistant',
      'recent': 'Recently viewed',
      'downloads': 'Downloads',
      'account': 'Account',
      'settings': 'Settings',
    };
    return Material(
      key: const ValueKey('spatial-assistant-rail'),
      color: DesktopAssistantColors.rail(context),
      child: Container(
        width: 76,
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: palette.outline)),
        ),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(10, 26, 10, 24),
          children: [
            // Match the full Spatial sidebar's header + search + section offset
            // so switching into AI Assistant keeps every nav icon anchored in
            // place under the user's pointer.
            SizedBox(
              height: 120,
              child: Align(
                alignment: Alignment.topCenter,
                child: Image.asset(
                  'assets/desktop/home/logo.png',
                  width: 34,
                  height: 34,
                  excludeFromSemantics: true,
                ),
              ),
            ),
            for (final (index, item) in items.indexed) ...[
              if (index == _mainItems.length)
                SizedBox(
                  height: 48,
                  child: Center(
                    child: Divider(color: palette.outline, height: 1),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: SizedBox(
                  height: 34,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Semantics(
                        selected: item.$1 == _menu,
                        child: IconButton(
                          key: ValueKey('spatial-menu-${item.$1}'),
                          tooltip: copy.localized(item.$2, english[item.$1]!),
                          onPressed: () => _select(item.$1),
                          isSelected: item.$1 == _menu,
                          style: IconButton.styleFrom(
                            minimumSize: const Size(52, 34),
                            maximumSize: const Size(52, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                            backgroundColor: item.$1 == _menu
                                ? palette.primaryContainer
                                : null,
                            hoverColor: palette.primaryContainer.withValues(
                              alpha: .55,
                            ),
                            foregroundColor: item.$1 == _menu
                                ? palette.textPrimary
                                : palette.textSecondary,
                          ),
                          icon: Icon(item.$3, size: 17),
                        ),
                      ),
                      if (item.$1 == _menu)
                        Positioned(
                          left: 2,
                          child: IgnorePointer(
                            child: Container(
                              width: 3,
                              height: 16,
                              decoration: BoxDecoration(
                                color: palette.focusRing,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sidebar(bool tablet, {VoidCallback? dismiss}) => Container(
    key: const ValueKey('spatial-sidebar'),
    width: tablet ? 180 : 220,
    padding: const EdgeInsets.fromLTRB(20, 26, 14, 24),
    decoration: BoxDecoration(
      border: Border(
        right: BorderSide(color: Colors.white.withValues(alpha: .08)),
      ),
      gradient: !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
          ? null
          : LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.white.withValues(alpha: .02), Colors.transparent],
            ),
    ),
    child: ListView(
      children: [
        SizedBox(
          height: 36,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text(
                ref.read(appSettingsProvider.notifier).copy.appTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: const Color(0xFFE50914),
                  fontSize:
                      ref.read(appSettingsProvider.notifier).copy.isChinese
                      ? 24
                      : 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing:
                      ref.read(appSettingsProvider.notifier).copy.isChinese
                      ? -1.2
                      : -0.4,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .04),
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: Colors.white.withValues(alpha: .1)),
          ),
          child: Row(
            children: [
              const Icon(Icons.search_rounded, size: 15, color: Colors.white54),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  key: const ValueKey('spatial-search'),
                  controller: _search,
                  onSubmitted: (query) {
                    ref.read(browseSessionProvider).library
                      ..query = query
                      ..resetPosition();
                    _select('games');
                  },
                  style: const TextStyle(fontSize: 11.5, color: Colors.white),
                  decoration: const InputDecoration(
                    hintText: '搜索桌游',
                    hintStyle: TextStyle(fontSize: 11, color: Colors.white38),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (_search.text.isNotEmpty)
                InkWell(
                  onTap: _search.clear,
                  child: const Icon(
                    Icons.clear_rounded,
                    size: 14,
                    color: Colors.white60,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SizedBox(
          height: 16,
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.only(left: 10),
              child: Text(
                'HOME',
                style: TextStyle(
                  fontSize: 8.5,
                  letterSpacing: 1.2,
                  color: Colors.white38,
                ),
              ),
            ),
          ),
        ),
        for (final item in _mainItems) _menuItem(item, dismiss: dismiss),
        const SizedBox(height: 24),
        const SizedBox(
          height: 24,
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.only(left: 10),
              child: Text(
                'MY COLLECTION',
                style: TextStyle(
                  fontSize: 8.5,
                  letterSpacing: 1.2,
                  color: Colors.white38,
                ),
              ),
            ),
          ),
        ),
        for (final item in _collectionItems) _menuItem(item, dismiss: dismiss),
      ],
    ),
  );
  Widget _menuItem((String, String, IconData) item, {VoidCallback? dismiss}) =>
      SpatialSidebarButton(
        key: ValueKey('spatial-menu-${item.$1}'),
        title: item.$2,
        icon: item.$3,
        isActive: _menu == item.$1,
        onTap: () {
          dismiss?.call();
          _select(item.$1);
        },
      );

  Widget _accountMenu() => Consumer(
    builder: (context, ref, _) => AccountMenuButton(
      unreadCount: ref.watch(unreadActivityCountProvider),
      onOpenAccount: () => _select('account'),
      onOpenNotifications: _activities,
    ),
  );

  Widget _home({required bool mobile, required bool tablet}) {
    final query = _search.text.trim().toLowerCase();
    final games =
        (query.isEmpty
                ? ref.read(personalizedRecommendationsProvider)
                : ref.read(catalogSnapshotProvider))
            .where(
              (game) =>
                  query.isEmpty ||
                  '${game.title} ${game.subtitle} ${game.categoryLine}'
                      .toLowerCase()
                      .contains(query),
            )
            .toList();
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, box) {
          final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
          final inset = mobile ? 18.0 : 22.0;
          final header = Row(
            children: [
              if (mobile)
                IconButton(
                  key: const ValueKey('spatial-open-navigation'),
                  tooltip: '导航',
                  onPressed: () => showAppBottomSheet<void>(
                    context: context,
                    builder: (sheetContext) => _sidebar(
                      true,
                      dismiss: () => Navigator.of(sheetContext).pop(),
                    ),
                  ),
                  icon: const Icon(Icons.menu, size: 20),
                ),
              Expanded(
                child: Text(
                  _sample ?? 'Continue Browsing',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              if (!mobile) _accountMenu(),
            ],
          );
          final top = SizedBox(
            height: mobile ? 260 : 288,
            child: Row(
              children: [
                Expanded(
                  flex: mobile ? 1 : 5,
                  child: SpatialBanner(
                    onExplore: () => _select('games'),
                    onTopic: () => _select('topic'),
                    onAssistant: () => _select('assistant'),
                  ),
                ),
                if (!mobile) ...[
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: _movie(false)),
                ],
                if (!mobile && !tablet) ...[
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: _movie(true)),
                ],
              ],
            ),
          );
          final title = Row(
            children: [
              Expanded(
                child: Text(
                  query.isEmpty ? '推荐桌游' : '搜索结果 (${games.length})',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('spatial-more-recommendations'),
                tooltip: query.isEmpty ? '查看推荐桌游' : '查看桌游库',
                onPressed: () =>
                    _select(query.isEmpty ? 'recommendations' : 'games'),
                style: mobile
                    ? null
                    : IconButton.styleFrom(
                        minimumSize: const Size(20, 20),
                        maximumSize: const Size(20, 20),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                constraints: const BoxConstraints.tightFor(
                  width: 20,
                  height: 20,
                ),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.chevron_right, size: 17),
              ),
            ],
          );
          final shelf = _SpatialShelf(
            games: games,
            onOpenGame: _openGame,
            count: mobile
                ? 2
                : tablet
                ? 4
                : 6,
          );
          if (largeText ||
              box.maxHeight < 560 ||
              ref.read(catalogProvider.notifier).showGameCatalogNotice ||
              (ref.read(catalogSnapshotProvider).isEmpty &&
                  ref.read(catalogProvider.notifier).gameCatalogLoadState ==
                      LibraryLoadState.loading)) {
            return SingleChildScrollView(
              padding: EdgeInsets.all(inset),
              child: Column(
                children: [
                  header,
                  const SizedBox(height: 12),
                  LibraryCatalogStatus(home: true),
                  top,
                  const SizedBox(height: 18),
                  title,
                  const SizedBox(height: 10),
                  SizedBox(height: 240, child: shelf),
                ],
              ),
            );
          }
          return Padding(
            padding: EdgeInsets.fromLTRB(inset, 26, inset, mobile ? 24 : 80),
            child: Column(
              children: [
                header,
                const SizedBox(height: 12),
                LibraryCatalogStatus(home: true),
                top,
                const SizedBox(height: 18),
                title,
                const SizedBox(height: 10),
                Expanded(child: shelf),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _movie(bool second) => SpatialPoster(
    key: ValueKey(
      second ? 'spatial-movie-wednesday' : 'spatial-movie-night-agent',
    ),
    title: second ? 'WEDNESDAY' : 'NIGHT AGENT',
    match: second ? '96% Match' : '94% Match',
    genres: second ? 'Mystery  •  Comedy' : 'Thriller  •  Action',
    badge: 'N SERIES',
    imageUrl: second
        ? 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?w=500&q=80'
        : 'https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d?w=500&q=80',
    fallbackGradient: second
        ? const [Color(0xFF101A27), Color(0xFF1C3655), Color(0xFF090D14)]
        : const [Color(0xFF382B21), Color(0xFF6B513E), Color(0xFF14171A)],
    onSelect: () => setState(
      () => _sample = second ? 'Wednesday · 电影示例' : 'The Night Agent · 电影示例',
    ),
  );
}

class _SpatialShelf extends ConsumerWidget {
  const _SpatialShelf({
    required this.games,
    required this.onOpenGame,
    required this.count,
  });

  final List<GameInfo> games;
  final ValueChanged<GameInfo> onOpenGame;
  final int count;
  @override
  Widget build(BuildContext context, WidgetRef ref) => games.isEmpty
      ? const Center(child: Text('没有匹配的桌游'))
      : LayoutBuilder(
          builder: (context, box) {
            final width = (box.maxWidth - (count - 1) * 10) / count;
            final visible = games.take(count).toList();
            return Row(
              key: const ValueKey('spatial-game-shelf'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  SizedBox(
                    width: width,
                    child: Align(
                      alignment: Alignment.topCenter,
                      // Original wide Web card: 141 dp wide, 216 dp high.
                      // Extra native window height must not stretch the poster.
                      child: SizedBox(
                        height: width * 216 / 141,
                        child: SpatialGamePoster(
                          game: visible[i],
                          onOpen: () => onOpenGame(visible[i]),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        );
}
