import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webdav_settings/webdav_settings.dart';

import '../../app/state/browse_session_provider.dart';
import '../../core/models/app_activity.dart';
import '../../core/theme/app_motion.dart';
import '../../features/activities/state/activities_provider.dart';
import '../../features/assistant/models/ai_conversation.dart';
import '../../features/assistant/state/assistant_session_provider.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/games/state/favorites_provider.dart';
import '../../features/library/models/desktop_library_resource.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../../features/library/state/library_updates_provider.dart';
import '../../features/settings/services/settings_transfer_service.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/account_menu.dart';
import '../shared/account_screen.dart';
import '../shared/app_failure_notice.dart';
import '../shared/app_page_transition.dart';
import '../shared/game_cover_motion.dart';
import '../shared/game_ranking_screen.dart';
import '../shared/library_check_progress.dart';
import '../shared/library_update_review.dart';
import '../shared/personal_account_access.dart';
import 'business_panes.dart';
import 'desktop_resolved_image.dart';
import 'desktop_responsive.dart';
import 'favorites_pane.dart';
import 'game_detail_pane.dart';
import 'games_pane.dart';
import 'home_pane.dart';
import 'home_search_overlay.dart';
import 'national_day_page.dart';
import 'settings_pane.dart';
import 'sidebar.dart';
import 'theme.dart';

class DesktopWorkspace extends ConsumerStatefulWidget {
  const DesktopWorkspace({
    super.key,
    required this.onOpenAbout,
    this.onCheckUpdates,
    this.webDavSettingsController,
    this.transferService,
    this.initialPage = 'home',
    this.navigationEntry = false,
    this.initialSearch = false,
    this.initialGame,
  });

  final VoidCallback onOpenAbout;
  final VoidCallback? onCheckUpdates;
  final WebDavSettingsController? webDavSettingsController;
  final SettingsTransferService? transferService;
  final String initialPage;
  final bool navigationEntry;
  final bool initialSearch;
  final GameInfo? initialGame;
  @override
  ConsumerState<DesktopWorkspace> createState() => _DesktopWorkspaceState();
}

class _DesktopWorkspaceState extends ConsumerState<DesktopWorkspace> {
  static const Duration _favoriteSnackBarDuration = AppMotion.notice;

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _coverLayerKey = GlobalKey();
  final _detailHeroKey = GlobalKey();
  CoverOrigin? _coverOrigin;
  ({GameInfo game, Rect begin, Rect end, int generation, Size viewport})?
  _coverFlight;
  int _coverGeneration = 0;
  final Set<String> _favoriteSaving = {};
  final Map<String, bool> _favoritePreview = {};
  final _activityLink = LayerLink();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchTapRegionGroup = Object();
  final Map<String, ScrollController> _pageScrolls = {};
  ScrollController get _scroll => _pageScrolls.putIfAbsent(
    _page,
    () => ScrollController(keepScrollOffset: false),
  );
  bool _searchOpen = false;
  bool _accountRouteOpen = false;
  bool _clearingSearch = false;
  String _localPage = 'home';
  GameInfo? _initialDetailGame;
  String? _detailGameId;

  GameInfo get _detailGame {
    final targetId = _initialDetailGame?.id ?? _detailGameId;
    if (targetId == null) return ref.read(selectedGameProvider);
    return ref
            .read(catalogSnapshotProvider)
            .where((game) => game.id == targetId)
            .firstOrNull ??
        _initialDetailGame ??
        ref.read(selectedGameProvider);
  }

  String get _page => _localPage;
  set _page(String value) {
    _localPage = value;
    if (!widget.navigationEntry) {
      ref.read(browseSessionProvider).destination = value;
    }
  }

  bool _focusAiSettings = false;
  String _gameDetailReturnPage = 'games';
  String? _libraryGameSlug;
  DesktopLibraryResourceType? _libraryFilter;
  static const _routes = [
    'home',
    'games',
    'assistant',
    'favorites',
    'rankings',
    'settings',
  ];
  bool get _featurePage => ['assistant', 'library', 'rankings'].contains(_page);

  @override
  void initState() {
    super.initState();
    final session = ref.read(browseSessionProvider);
    _initialDetailGame = widget.initialGame;
    _page = widget.initialPage == 'home' && !widget.navigationEntry
        ? session.destination
        : widget.initialPage;
    if (!_routes.contains(_page) && _page != 'gameDetail') _page = 'home';
    if (_page == 'gameDetail') {
      _detailGameId =
          widget.initialGame?.id ??
          (ref.read(catalogSnapshotProvider).isNotEmpty
              ? ref.read(selectedGameProvider).id
              : null);
    }
    _gameDetailReturnPage = session.detailReturn;
    if (_page == 'games') _search.text = session.library.query;

    _search.addListener(_refreshSearch);
    _searchFocus.addListener(_handleSearchFocusChanged);
    if (widget.initialSearch) {
      _searchOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchOpen) _searchFocus.requestFocus();
      });
    }
    if (_page == 'games') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _page == 'games') _checkGameUpdates();
      });
    }
  }

  @override
  void dispose() {
    _search.removeListener(_refreshSearch);
    _searchFocus.removeListener(_handleSearchFocusChanged);
    _search.dispose();
    _searchFocus.dispose();
    for (final controller in _pageScrolls.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _navigate(String page, {bool focusAiSettings = false}) {
    _rememberPosition();
    _coverGeneration++;
    _coverFlight = null;
    _dismissSearch(clearQuery: true);
    if (page == 'assistant') {
      ref.read(conversationListProvider).ensureAssistantSession();
    }
    setState(() {
      _page = page;
      _initialDetailGame = null;
      _detailGameId = null;
      _focusAiSettings = focusAiSettings;
      if (page == 'library') {
        _libraryGameSlug = null;
        _libraryFilter = null;
      }
    });
    if (page == 'games') {
      _search.text = ref.read(browseSessionProvider).library.query;
    } else {
      _restorePageOffset(page);
    }
    if (page == 'games') _checkGameUpdates();
  }

  void _checkGameUpdates() {
    if (ref.read(documentResolverProvider).libraryAccessAllowed) {
      unawaited(
        ref.read(libraryUpdatesProvider.notifier).checkForLibraryUpdatesQuick(),
      );
    }
  }

  void _setLibraryFilter(DesktopLibraryResourceType? filter) {
    if (_libraryFilter == filter) return;
    setState(() => _libraryFilter = filter);
  }

  int get _selectedRouteIndex {
    if (_page == 'gameDetail' || _page == 'library') return 1;
    final index = _routes.indexOf(_page);
    return index < 0 ? 0 : index;
  }

  void _selectRoute(int index, {bool closeDrawer = false}) {
    if (closeDrawer) Navigator.maybePop(context);
    _navigate(_routes[index]);
  }

  void _game(GameInfo game) {
    _rememberPosition();
    final source = _coverOrigin;
    _coverOrigin = null;
    _coverFlight = null;
    final generation = ++_coverGeneration;
    _dismissSearch(clearQuery: true);
    unawaited(
      ref.read(recentGamesProvider.notifier).recordRecentlyViewed(game),
    );
    ref.read(selectedGameIdProvider.notifier).selectForBrowsing(game.id);
    final origin = _page == 'gameDetail' ? _gameDetailReturnPage : _page;
    setState(() {
      _gameDetailReturnPage = origin == 'gameDetail' ? 'games' : origin;
      _initialDetailGame = null;
      _detailGameId = game.id;
      _page = 'gameDetail';
      if (!widget.navigationEntry) {
        ref.read(browseSessionProvider).detailReturn = _gameDetailReturnPage;
      }
    });
    _restorePageOffset('gameDetail', offset: 0);
    if (source?.matches(game.coverAssetPath) == true &&
        !AppMotion.reduced(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _page != 'gameDetail' ||
            generation != _coverGeneration) {
          return;
        }
        final target = _detailHeroKey.currentContext?.findRenderObject();
        final layer = _coverLayerKey.currentContext?.findRenderObject();
        if (target is! RenderBox ||
            layer is! RenderBox ||
            !target.hasSize ||
            !layer.hasSize) {
          return;
        }
        final origin = layer.localToGlobal(Offset.zero);
        setState(
          () => _coverFlight = (
            game: game,
            begin: source!.rect.shift(-origin),
            end: (target.localToGlobal(Offset.zero) & target.size).shift(
              -origin,
            ),
            generation: generation,
            viewport: layer.size,
          ),
        );
      });
    }
  }

  void _openNationalDay() {
    _dismissSearch(clearQuery: true);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (pageContext) => DesktopNationalDayPage(
          onOpenGame: (game) {
            Navigator.of(pageContext).pop();
            _game(game);
          },
        ),
      ),
    );
  }

  void _openRules(GameInfo game) {
    _dismissSearch(clearQuery: true);
    ref.read(selectedGameIdProvider.notifier).selectForBrowsing(game.id);
    setState(() {
      _page = 'library';
      _libraryGameSlug = game.slug;
      _libraryFilter = null;
    });
  }

  void _askAi(GameInfo game) {
    _dismissSearch(clearQuery: true);
    if (!ref.read(conversationListProvider).openGameAssistant(game.id)) return;
    setState(() => _page = 'assistant');
  }

  void _dismissFavoriteSnackBar() {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  }

  void _showFavoriteSnackBar({
    required String message,
    SnackBarAction? action,
  }) {
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: _favoriteSnackBarDuration,
        persist: false,
        action: action,
      ),
    );
  }

  Future<void> _toggleFavorite(GameInfo game) async {
    if (!requirePersonalAccount(context)) return;
    if (_favoriteSaving.contains(game.id)) return;
    setState(() {
      _favoriteSaving.add(game.id);
      _favoritePreview[game.id] = !ref
          .read(favoritesProvider.notifier)
          .isFavorite(game);
    });
    _dismissFavoriteSnackBar();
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
      }
    }
    if (!mounted) return;

    final copy = ref.read(appSettingsProvider.notifier).copy;
    if (!saved) {
      showAppFailureNotice(context, copy.favoriteSaveFailed);
      return;
    }

    final isFavorite = ref.read(favoritesProvider.notifier).isFavorite(game);
    // The selected heart already confirms an addition locally. Keep Undo for
    // removals and global notices only for failures requiring user action.
    if (isFavorite) return;
    _showFavoriteSnackBar(
      message: isFavorite ? copy.favoriteAdded : copy.favoriteRemoved,
      action: isFavorite
          ? null
          : SnackBarAction(
              label: copy.favoriteUndo,
              onPressed: () => unawaited(_toggleFavorite(game)),
            ),
    );
  }

  Future<void> _openAccount() async {
    if (_accountRouteOpen) return;
    _accountRouteOpen = true;
    try {
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => const AccountScreen()));
    } finally {
      _accountRouteOpen = false;
    }
  }

  Future<void> _openActivityCenter() async {
    if (!mounted) return;
    final size = MediaQuery.sizeOf(context);
    final width = math.min(math.max(240, size.width * .36), 332).toDouble();
    final height = math.min(math.max(180, size.height - 100), 520).toDouble();
    var markedRead = false;
    await showGeneralDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      barrierDismissible: true,
      barrierLabel: ref.read(appSettingsProvider.notifier).copy.activityTitle,
      transitionDuration: AppMotion.duration(context, AppMotion.menu),
      pageBuilder: (dialogContext, _, _) {
        if (!markedRead) {
          markedRead = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(
                ref.read(activitiesProvider.notifier).markActivitiesRead(),
              );
            }
          });
        }
        return Stack(
          children: [
            CompositedTransformFollower(
              link: _activityLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.bottomRight,
              followerAnchor: Alignment.topRight,
              offset: Offset(0, 8),
              child: UnconstrainedBox(
                alignment: Alignment.topRight,
                child: SizedBox(
                  width: width,
                  child: DesktopActivityPopup(
                    maxHeight: height,
                    onClose: () => Navigator.of(dialogContext).pop(),
                    onActivityTap: (activity) => _handleActivityTap(
                      activity,
                      closePanel: () => Navigator.of(dialogContext).pop(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _handleActivityTap(AppActivity activity, {VoidCallback? closePanel}) {
    closePanel?.call();
    unawaited(
      ref.read(activitiesProvider.notifier).markActivityRead(activity.id),
    );
    activity = ref
        .read(conversationListProvider)
        .resolveActivityTarget(activity);
    if (activity.kind == AppActivityKind.appUpdate) {
      (widget.onCheckUpdates ?? widget.onOpenAbout)();
      return;
    }
    if (activity.kind == AppActivityKind.libraryUpdate) {
      unawaited(showLibraryUpdateReview(context));
      return;
    }
    if (activity.kind == AppActivityKind.libraryLoadFailed) {
      _navigate('library');
      return;
    }
    final conversationId = activity.conversationId;
    if (conversationId == null ||
        !ref
            .read(conversationListProvider)
            .conversations
            .any((AiConversation item) => item.id == conversationId)) {
      if (activity.kind == AppActivityKind.aiCompleted ||
          activity.kind == AppActivityKind.aiFailed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ref
                  .read(appSettingsProvider.notifier)
                  .copy
                  .activityConversationUnavailable,
            ),
          ),
        );
      }
      return;
    }
    ref
        .read(assistantSessionProvider)
        .selectConversation(conversationId, messageId: activity.messageId);
    setState(() => _page = 'assistant');
  }

  void _refreshSearch() {
    if (_page == 'games' && !_clearingSearch) {
      final browse = ref.read(browseSessionProvider).library;
      if (browse.query != _search.text) {
        browse.query = _search.text;
        browse.resetPosition();
      }
    }
    if (mounted) setState(() {});
  }

  void _handleSearchFocusChanged() {
    if (_searchFocus.hasFocus && !_searchOpen && mounted) {
      setState(() => _searchOpen = true);
    }
  }

  void _openSearch() {
    if (!_searchOpen) setState(() => _searchOpen = true);
  }

  void _closeSearch() {
    _searchFocus.unfocus();
    _search.clear();
    if (_searchOpen) setState(() => _searchOpen = false);
  }

  void _dismissSearch({bool clearQuery = false}) {
    _searchFocus.unfocus();
    if (clearQuery) {
      _clearingSearch = true;
      _search.clear();
      _clearingSearch = false;
    }
    _searchOpen = false;
  }

  void _rememberPosition() {
    if (_scroll.hasClients) {
      ref.read(browseSessionProvider).pageOffsets[_page] = _scroll.offset;
    }
  }

  void _restorePageOffset(String page, {double? offset}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _page != page || !_scroll.hasClients) return;
      _scroll.jumpTo(
        (offset ?? ref.read(browseSessionProvider).pageOffsets[page] ?? 0)
            .clamp(0.0, _scroll.position.maxScrollExtent),
      );
    });
  }

  void _clearSearch() {
    _search.clear();
    _searchFocus.requestFocus();
    _openSearch();
  }

  void _setSearchQuery(String value) {
    _search.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    _searchFocus.requestFocus();
    _openSearch();
  }

  void _recordSearch(String value) {
    unawaited(ref.read(searchHistoryProvider.notifier).recordSearch(value));
  }

  void _clearSearchHistory() {
    unawaited(ref.read(searchHistoryProvider.notifier).clearSearchHistory());
  }

  void _removeSearchHistoryEntry(String value) {
    unawaited(ref.read(searchHistoryProvider.notifier).removeSearch(value));
  }

  void _submitSearch(String value) {
    _recordSearch(value);
    _openSearch();
  }

  void _openSearchGame(GameInfo game, String query) {
    _recordSearch(query);
    _game(game);
  }

  void _openSearchRules(GameInfo game) {
    _recordSearch(_search.text);
    _openRules(game);
  }

  void _openSearchAi(GameInfo game) {
    _recordSearch(_search.text);
    _askAi(game);
  }

  void _openAllSearchResults() {
    _recordSearch(_search.text);
    _navigate('games');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(appPaletteProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(searchHistoryProvider);
    ref.watch(selectedGameProvider);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final narrow = DesktopResponsive.isNarrow(width);
        final compact = !narrow && constraints.maxWidth < 1200;
        final assistantRail = !narrow && _page == 'assistant';
        final metrics = DesktopResponsive.metricsFor(
          Size(constraints.maxWidth, constraints.maxHeight),
        );
        // The Windows shell uses the full available window width. DesktopMetrics
        // still scale visual dimensions, but no longer cap the dashboard canvas
        // at 1280 * scale, which previously created internal dead space.
        final canvasWidth = constraints.maxWidth;
        final canvas = SizedBox(
          width: canvasWidth,
          height: constraints.maxHeight,
          child: Row(
            children: [
              if (!narrow)
                DesktopSidebar(
                  copy: ref.read(appSettingsProvider.notifier).copy,
                  compact: compact || assistantRail,
                  assistantRail: assistantRail,
                  matchFullHeader: !compact && assistantRail,
                  selectedIndex: _selectedRouteIndex,
                  onSelect: _selectRoute,
                ),
              Expanded(
                child: _workspaceBody(
                  compact: compact,
                  narrow: narrow,
                  width: width,
                ),
              ),
            ],
          ),
        );
        final body = narrow
            ? canvas
            : Align(alignment: Alignment.topCenter, child: canvas);
        return DesktopMetricsScope(
          metrics: metrics,
          child: Scaffold(
            key: _scaffoldKey,
            backgroundColor: desktopColors(context).background,
            drawer: narrow
                ? Drawer(
                    width: 280,
                    shape: RoundedRectangleBorder(),
                    child: SafeArea(
                      child: DesktopSidebar(
                        copy: ref.read(appSettingsProvider.notifier).copy,
                        width: 280,
                        selectedIndex: _selectedRouteIndex,
                        onSelect: (index) =>
                            _selectRoute(index, closeDrawer: true),
                      ),
                    ),
                  )
                : null,
            body: GameCoverMotionScope(
              onCapture: (origin) => _coverOrigin = origin,
              child: body,
            ),
          ),
        );
      },
    );
  }

  Widget _workspaceBody({
    required bool compact,
    required bool narrow,
    required double width,
  }) => Focus(
    onKeyEvent: (node, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape &&
          _searchOpen) {
        _closeSearch();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.navigationEntry &&
            (_page != 'gameDetail' || _initialDetailGame == null))
          const Align(alignment: Alignment.centerLeft, child: BackButton()),
        if (_page != 'gameDetail' &&
            (_page == 'home' || _page == 'games' || narrow))
          _topBar(compact: compact, narrow: narrow),
        if (_page == 'games') LibraryCheckProgress(),
        Expanded(
          child: AppPageTransition(
            key: ValueKey('desktop-page-transition'),
            identity: (_page, _page == 'gameDetail' ? _detailGame.id : null),
            child: Stack(
              key: _coverLayerKey,
              fit: StackFit.expand,
              children: [
                if (_featurePage)
                  Positioned.fill(
                    child: switch (_page) {
                      'rankings' => GameRankingScreen(
                        onOpenGame: _game,
                        onBack: () {
                          if (Navigator.of(context).canPop()) {
                            Navigator.of(context).pop();
                          } else {
                            _navigate('home');
                          }
                        },
                      ),
                      'assistant' => DesktopAssistantPane(
                        viewportWidth: width,
                        onOpenGame: _game,
                        onOpenRules: _openRules,
                        onConfigureAi: () =>
                            _navigate('settings', focusAiSettings: true),
                      ),
                      'library' => DesktopLibraryPane(
                        key: ValueKey(_libraryGameSlug ?? 'all-library-files'),

                        filter: _libraryFilter,
                        gameSlug: _libraryGameSlug,
                        onFilterChanged: _setLibraryFilter,
                        onShowAllResources: () => _navigate('library'),
                      ),
                      _ => SizedBox.shrink(),
                    },
                  ),
                if (!_featurePage)
                  Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      key: ValueKey('desktop-page-scroll-$_page'),
                      controller: _scroll,
                      child: Column(
                        children: [
                          DesktopResponsiveFrame(
                            maxWidth: DesktopResponsive.maxContentWidthFor(
                              _page,
                            ),
                            fluid: DesktopResponsive.usesFluidPageWidth(_page),
                            padding: _page == 'gameDetail'
                                ? EdgeInsets.zero
                                : EdgeInsets.fromLTRB(
                                    narrow ? 10 : (_page == 'games' ? 20 : 15),
                                    0,
                                    narrow ? 10 : (_page == 'games' ? 20 : 12),
                                    14,
                                  ),
                            child: switch (_page) {
                              'home' => DesktopHomePane(
                                onNavigate: _navigate,
                                onOpenGame: _game,
                                onOpenNationalDay: _openNationalDay,
                              ),
                              'games' => DesktopGamesPane(
                                scrollController: _scroll,

                                showPreview: !narrow,
                                onNavigate: _navigate,
                                onOpenGame: _game,
                                onToggleFavorite: _toggleFavorite,
                              ),
                              'favorites' => DesktopFavoritesPane(
                                showPreview: !narrow,
                                onNavigate: _navigate,
                                onOpenGame: _game,
                                onToggleFavorite: _toggleFavorite,
                              ),
                              'gameDetail' => DesktopGameDetailPane(
                                coverKey: _detailHeroKey,
                                favoriteSaving: _favoriteSaving.contains(
                                  _detailGame.id,
                                ),
                                favoritePreview:
                                    _favoritePreview[_detailGame.id],

                                game: _detailGame,
                                backTooltip: _initialDetailGame != null
                                    ? MaterialLocalizations.of(
                                        context,
                                      ).backButtonTooltip
                                    : switch (_gameDetailReturnPage) {
                                        'rankings' =>
                                          ref
                                              .read(
                                                appSettingsProvider.notifier,
                                              )
                                              .copy
                                              .localized(
                                                '返回喜欢榜',
                                                'Back to Most liked',
                                              ),
                                        'home' =>
                                          ref
                                              .read(
                                                appSettingsProvider.notifier,
                                              )
                                              .copy
                                              .localized(
                                                '返回首页',
                                                'Back to Home',
                                              ),
                                        'favorites' =>
                                          ref
                                              .read(
                                                appSettingsProvider.notifier,
                                              )
                                              .copy
                                              .localized(
                                                '返回我的喜欢',
                                                'Back to My Likes',
                                              ),
                                        _ =>
                                          ref
                                              .read(
                                                appSettingsProvider.notifier,
                                              )
                                              .copy
                                              .localized(
                                                '返回游戏库',
                                                'Back to Game Library',
                                              ),
                                      },
                                onBack: () {
                                  if (_initialDetailGame != null) {
                                    Navigator.of(context).maybePop();
                                  } else {
                                    _navigate(_gameDetailReturnPage);
                                  }
                                },
                                onOpenRules: () => _openRules(_detailGame),
                                onAskAi: () => _askAi(_detailGame),
                                onToggleFavorite: _toggleFavorite,
                                onOpenGame: _game,
                              ),
                              'settings' => DesktopSettingsPane(
                                transferService: widget.transferService,
                                focusAiSettings: _focusAiSettings,
                                webDavSettingsController:
                                    widget.webDavSettingsController,
                                onOpenAbout: widget.onOpenAbout,
                                onCheckUpdates: widget.onCheckUpdates,
                              ),
                              _ => SizedBox(
                                height: 500,
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        ref
                                            .read(appSettingsProvider.notifier)
                                            .copy
                                            .localized(
                                              '找不到这个页面',
                                              'Page not found',
                                            ),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.headlineSmall,
                                      ),
                                      SizedBox(height: 12),
                                      TextButton(
                                        onPressed: () => _navigate('home'),
                                        child: Text(
                                          ref
                                              .read(
                                                appSettingsProvider.notifier,
                                              )
                                              .copy
                                              .localized(
                                                '返回首页',
                                                'Back to home',
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                if (narrow && _page == 'gameDetail')
                  Positioned(
                    right: 12,
                    top: 12,
                    child: IconButton(
                      key: ValueKey<String>('desktop-open-navigation'),
                      tooltip: ref
                          .read(appSettingsProvider.notifier)
                          .copy
                          .localized('打开导航', 'Open navigation'),
                      onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                      style: IconButton.styleFrom(
                        backgroundColor: Color(0xCC5A4B42),
                        foregroundColor: Colors.white,
                      ),
                      icon: Icon(Icons.menu_rounded),
                    ),
                  ),
                if (_coverFlight case final flight?)
                  if (_page == 'gameDetail' && flight.game.id == _detailGame.id)
                    Positioned.fill(
                      child: ClipRect(
                        child: GameCoverFlight(
                          key: ValueKey('cover-flight-${flight.generation}'),
                          begin: flight.begin,
                          end: flight.end,
                          viewport: flight.viewport,
                          child: DesktopResolvedImage(
                            assetPath: flight.game.coverAssetPath,
                            palette: ref.read(appPaletteProvider),
                          ),
                          onEnd: () =>
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted &&
                                    _coverFlight?.generation ==
                                        flight.generation) {
                                  setState(() => _coverFlight = null);
                                }
                              }),
                        ),
                      ),
                    ),
                if (_searchOpen)
                  Positioned(
                    left: DesktopMetricsScope.of(context).px(18),
                    right: DesktopMetricsScope.of(context).px(18),
                    top: 0,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: DesktopMetricsScope.of(context).px(780),
                        ),
                        child: DesktopHomeSearchOverlay(
                          key: ValueKey<String>('desktop-home-search-overlay'),
                          query: _search.text,
                          games: ref.read(catalogSnapshotProvider),

                          recentQueries: ref
                              .read(searchHistoryProvider.notifier)
                              .items
                              .map((record) => record.query)
                              .toList(growable: false),
                          tapRegionGroup: _searchTapRegionGroup,
                          onSelectQuery: _setSearchQuery,
                          onClearHistory: _clearSearchHistory,
                          onRemoveQuery: _removeSearchHistoryEntry,
                          onTapOutside: _closeSearch,
                          onOpenGame: _openSearchGame,
                          onOpenRules: _openSearchRules,
                          onAskAi: _openSearchAi,
                          onViewAll: _openAllSearchResults,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _topBar({required bool compact, required bool narrow}) {
    final showSearch = _page == 'home' || _page == 'games';
    final metrics = DesktopMetricsScope.of(context);
    return SizedBox(
      key: ValueKey<String>('desktop-top-bar'),
      height: metrics.px(showSearch ? 104 : 48),
      child: Padding(
        padding: metrics.insets(
          EdgeInsets.fromLTRB(20, showSearch ? 30 : 0, 18, showSearch ? 12 : 0),
        ),
        child: Row(
          children: [
            if (narrow) ...[
              IconButton(
                key: ValueKey<String>('desktop-open-navigation'),
                tooltip: ref
                    .read(appSettingsProvider.notifier)
                    .copy
                    .localized('打开导航', 'Open navigation'),
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                icon: Icon(
                  Icons.menu_rounded,
                  color: desktopColors(context).brown,
                ),
              ),
              SizedBox(width: metrics.px(6)),
            ],
            if (!showSearch) Spacer(),
            if (showSearch)
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: metrics.px(780)),
                    child: SizedBox(
                      key: ValueKey<String>('desktop-home-search-shell'),
                      width: double.infinity,
                      height: metrics.px(55),
                      child: AnimatedContainer(
                        duration: AppMotion.duration(
                          context,
                          AppMotion.feedback,
                        ),
                        decoration: BoxDecoration(
                          color: _searchFocus.hasFocus
                              ? desktopColors(context).card
                              : desktopTone(
                                  context,
                                  const Color(0xFFF8F2EA),
                                  DesktopToneRole.soft,
                                ),
                          borderRadius: BorderRadius.circular(
                            metrics.radius(26),
                          ),
                          border: Border.all(
                            color: _searchFocus.hasFocus
                                ? desktopColors(context).orange
                                : Colors.transparent,
                          ),
                          boxShadow: _searchFocus.hasFocus
                              ? <BoxShadow>[
                                  BoxShadow(
                                    color: Color(0x14FF6846),
                                    blurRadius: metrics.px(12),
                                    offset: Offset(0, metrics.px(2)),
                                  ),
                                ]
                              : null,
                        ),
                        child: TapRegion(
                          groupId: _searchTapRegionGroup,
                          child: TextField(
                            key: ValueKey<String>('desktop-home-search-field'),
                            controller: _search,
                            focusNode: _searchFocus,
                            onTap: _openSearch,
                            onSubmitted: _submitSearch,
                            style: TextStyle(
                              fontSize: metrics.font(19),
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF2F2924),
                            ),
                            decoration: InputDecoration(
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              isDense: true,
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                color: desktopColors(context).brown,
                                size: metrics.px(25),
                              ),
                              suffixIcon: _searchOpen
                                  ? IconButton(
                                      tooltip: _search.text.isEmpty
                                          ? ref
                                                .read(
                                                  appSettingsProvider.notifier,
                                                )
                                                .copy
                                                .localized(
                                                  '关闭搜索',
                                                  'Close search',
                                                )
                                          : ref
                                                .read(
                                                  appSettingsProvider.notifier,
                                                )
                                                .copy
                                                .localized(
                                                  '清空搜索',
                                                  'Clear search',
                                                ),
                                      onPressed: _search.text.isEmpty
                                          ? _closeSearch
                                          : _clearSearch,
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: metrics.px(20),
                                        color: desktopColors(
                                          context,
                                        ).secondaryText,
                                      ),
                                    )
                                  : null,
                              hintText: ref
                                  .read(appSettingsProvider.notifier)
                                  .copy
                                  .localized(
                                    '搜索桌游 / 机制 / 作者 / 玩法',
                                    'Search games / mechanics / designers / rules',
                                  ),
                              hintStyle: TextStyle(
                                color: Color(0xFFA89C90),
                                fontSize: metrics.font(19),
                                fontWeight: FontWeight.w400,
                              ),
                              contentPadding: EdgeInsets.symmetric(
                                vertical: metrics.px(14),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_page == 'home')
              CompositedTransformTarget(
                link: _activityLink,
                child: Consumer(
                  builder: (context, ref, _) => AccountMenuButton(
                    unreadCount: ref.watch(unreadActivityCountProvider),
                    onOpenAccount: _openAccount,
                    onOpenNotifications: _openActivityCenter,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
