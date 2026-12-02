import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/state/app_controller.dart';
import '../../core/theme/app_palette.dart';
import '../../features/games/models/game_info.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/library/services/tv_reading_history.dart';
import '../mobile/game_cover.dart';
import '../shared/account_scope.dart';
import 'tv_sign_in_page.dart';
import 'tv_focus_button.dart';
import 'tv_game_detail.dart';
import 'tv_online_status.dart';

enum _Destination { discover, catalog }

class TvWorkspace extends StatefulWidget {
  const TvWorkspace({
    super.key,
    required this.controller,
    this.onExitFullscreen,
  });

  final AppController controller;
  final VoidCallback? onExitFullscreen;

  @override
  State<TvWorkspace> createState() => _TvWorkspaceState();
}

class _TvWorkspaceState extends State<TvWorkspace> {
  static const _gamesPerPage = 24;
  static const _shelfLimit = 14;

  final _discoverNode = FocusNode(debugLabel: 'TV discover');
  final _catalogNode = FocusNode(debugLabel: 'TV catalog');
  final _entryNode = FocusNode(debugLabel: 'TV first game');
  final _scroll = ScrollController();

  _Destination _destination = _Destination.discover;
  int _page = 0;
  int _navigationRevision = 0;
  static const _readingHistory = TvReadingHistory();
  Future<void> _readingWrites = Future.value();
  TvReadingBookmark? _bookmark;
  String? _readingScope;
  bool _readingScopeSet = false;
  int _readingRevision = 0;

  AppController get _controller => widget.controller;
  FocusNode get _currentNavNode =>
      _destination == _Destination.discover ? _discoverNode : _catalogNode;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AccountScope.maybeOf(context)?.currentAccountScope;
    if (_readingScopeSet && scope == _readingScope) return;
    _readingScopeSet = true;
    _readingScope = scope;
    _bookmark = null;
    final revision = ++_readingRevision;
    unawaited(_loadBookmark(scope, revision));
  }

  Future<void> _loadBookmark(String? scope, int revision) async {
    try {
      await _readingWrites;
      final bookmark = await _readingHistory.load(scope);
      if (mounted && revision == _readingRevision) {
        setState(() => _bookmark = bookmark);
      }
    } catch (_) {
      // Reading is still available if local preferences cannot be loaded.
    }
  }

  void _recordReading(String? scope, TvReadingBookmark bookmark) {
    if (!mounted ||
        scope != AccountScope.maybeOf(context)?.currentAccountScope) {
      return;
    }
    final revision = ++_readingRevision;
    _readingWrites = _readingWrites.then((_) async {
      try {
        await _readingHistory.save(scope, bookmark);
        if (mounted && revision == _readingRevision) {
          setState(() => _bookmark = bookmark);
        }
      } catch (_) {
        // A failed write leaves the last saved position available.
      }
    });
  }

  @override
  void dispose() {
    _discoverNode.dispose();
    _catalogNode.dispose();
    _entryNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _focusContent() {
    if (_entryNode.context != null && _entryNode.canRequestFocus) {
      FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
        _entryNode,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
      );
    }
  }

  void _changePage(VoidCallback update) {
    _navigationRevision++;
    setState(update);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) _focusContent();
    });
  }

  void _select(_Destination destination) {
    if (_destination == destination) {
      _focusContent();
      return;
    }
    _changePage(() => _destination = destination);
  }

  bool _popToWorkspace() {
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    if (route == null || !route.isActive || navigator == null) return false;
    navigator.popUntil((candidate) => identical(candidate, route));
    return true;
  }

  void _returnToDiscover() {
    if (!_popToWorkspace()) return;
    _changePage(() => _destination = _Destination.discover);
  }

  void _launchFromPhone(TvLaunchRequest request) {
    final game = _controller.games
        .where((game) => game.id == request.gameId)
        .firstOrNull;
    if (game == null) {
      final copy = _controller.copy;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            copy.localized(
              '这台电视的桌游库里没有找到这款桌游。',
              'This game is unavailable in the TV library.',
            ),
          ),
        ),
      );
      return;
    }
    if (!_popToWorkspace()) return;
    _navigationRevision++;
    unawaited(
      _openGame(game, openRulebook: request.target == TvLaunchTarget.rulebook),
    );
  }

  Future<void> _openGame(
    GameInfo game, {
    bool openRulebook = false,
    TvReadingBookmark? resume,
  }) async {
    final focusedCard = FocusManager.instance.primaryFocus;
    final revision = _navigationRevision;
    final scope = _readingScope;
    unawaited(_controller.recordRecentlyViewed(game));
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TvGameDetail(
          controller: _controller,
          game: game,
          openRulebook: openRulebook,
          resume: resume,
          onReadingProgress: (bookmark) => _recordReading(scope, bookmark),
        ),
      ),
    );
    if (mounted &&
        revision == _navigationRevision &&
        ModalRoute.isCurrentOf(context) == true &&
        focusedCard?.context != null &&
        focusedCard!.canRequestFocus) {
      focusedCard.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final copy = _controller.copy;
        final palette = AppPalette.of(context);
        final games = _controller.games;
        final account = AccountScope.maybeOf(context);
        final active = _destination;
        return Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final side = (constraints.maxWidth * .045).clamp(24.0, 64.0);
              final top = (constraints.maxHeight * .045).clamp(16.0, 38.0);
              final railWidth = (constraints.maxWidth * .18).clamp(
                124.0,
                204.0,
              );
              final gap = (side * .65).clamp(16.0, 36.0);
              return SafeArea(
                minimum: EdgeInsets.fromLTRB(side, top, side, top),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: railWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            right: BorderSide(color: palette.surfaceContainer),
                          ),
                        ),
                        child: SingleChildScrollView(
                          padding: EdgeInsets.only(right: gap * .55),
                          child: FocusTraversalGroup(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 6,
                                    bottom: 26,
                                    top: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(9),
                                        child: Image.asset(
                                          'branding/app_icon.png',
                                          width: 38,
                                          height: 38,
                                          excludeFromSemantics: true,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          copy.localized(
                                            '桌游导师',
                                            'Board Game Agent',
                                          ),
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleSmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                _navigationItem(
                                  _Destination.discover,
                                  label: copy.localized('发现', 'Discover'),
                                  icon: Icons.explore_outlined,
                                  node: _discoverNode,
                                ),
                                const SizedBox(height: 10),
                                _navigationItem(
                                  _Destination.catalog,
                                  label: copy.localized('桌游库', 'Library'),
                                  icon: Icons.grid_view_rounded,
                                  node: _catalogNode,
                                ),
                                if (account != null) ...[
                                  const SizedBox(height: 18),
                                  if (account.isSignedIn)
                                    TvOnlineStatus(
                                      key: ValueKey((
                                        account,
                                        account.currentAccountScope,
                                      )),
                                      account: account,
                                      focusContent: _focusContent,
                                      onDiscover: _returnToDiscover,
                                      onLaunch: _launchFromPhone,
                                    )
                                  else
                                    TvFocusButton(
                                      onPressed: account.isBusy
                                          ? null
                                          : () => Navigator.of(context)
                                                .push<void>(
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        TvSignInPage(
                                                          account: account,
                                                        ),
                                                  ),
                                                ),
                                      emphasized: true,
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(
                                          copy.localized(
                                            '用手机登录',
                                            'Sign in with phone',
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ),
                                ],
                                if (widget.onExitFullscreen
                                    case final exit?) ...[
                                  const SizedBox(height: 22),
                                  TextButton.icon(
                                    onPressed: exit,
                                    icon: const Icon(
                                      Icons.fullscreen_exit_rounded,
                                    ),
                                    label: Text(
                                      copy.localized('退出全屏', 'Exit fullscreen'),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: gap),
                    Expanded(
                      child: FocusTraversalGroup(
                        child: SingleChildScrollView(
                          key: PageStorageKey(active),
                          controller: _scroll,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final heading = active == _Destination.discover
                                  ? copy.localized('发现桌游', 'Discover games')
                                  : copy.localized('桌游库', 'Game library');
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    heading,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.displaySmall,
                                  ),
                                  const SizedBox(height: 18),
                                  if (games.isEmpty)
                                    _emptyCatalog()
                                  else if (active == _Destination.discover)
                                    _discover(games)
                                  else
                                    _catalog(games, constraints.maxWidth),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _navigationItem(
    _Destination item, {
    required String label,
    required IconData icon,
    required FocusNode node,
  }) {
    final selected = _destination == item;
    return TvFocusButton(
      focusNode: node,
      autofocus: selected && !_controller.hasGames,
      selected: selected,
      onRight: _focusContent,
      onPressed: () => _select(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 17))),
          ],
        ),
      ),
    );
  }

  Widget _emptyCatalog() {
    final copy = _controller.copy;
    final state = _controller.gameCatalogLoadState;
    final loading = state == LibraryLoadState.loading;
    final failed = _controller.gameCatalogFailed;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (loading) const LinearProgressIndicator(),
          Text(
            loading
                ? copy.localized('正在加载桌游目录…', 'Loading the game library…')
                : failed
                ? copy.localized(
                    '暂时无法加载桌游目录',
                    'The game library is unavailable',
                  )
                : copy.localized('桌游库暂无内容', 'The game library is empty'),
          ),
          const SizedBox(height: 14),
          TvFocusButton(
            focusNode: _entryNode,
            onLeft: _currentNavNode.requestFocus,
            onPressed: loading ? null : _controller.retryGameCatalog,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              child: Text(copy.retry),
            ),
          ),
        ],
      ),
    );
  }

  Widget _discover(List<GameInfo> games) {
    final copy = _controller.copy;
    final bookmark = _bookmark;
    final page = bookmark?.position.page;
    final lastGame = bookmark == null
        ? null
        : games.where((game) => game.id == bookmark.gameId).firstOrNull;
    final rows = [
      (
        id: 'recommended',
        title: copy.localized('今日推荐', 'Recommended today'),
        games: _controller.dailyRecommendedGames,
      ),
      (
        id: 'recent',
        title: copy.localized('最近浏览', 'Recently viewed'),
        games: _controller.recentlyViewedGames,
      ),
      (
        id: 'library',
        title: copy.localized('桌游目录', 'From the library'),
        games: games,
      ),
    ].where((row) => row.games.isNotEmpty).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lastGame != null && bookmark != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 22),
            child: TvFocusButton(
              onPressed: () =>
                  _openGame(lastGame, openRulebook: true, resume: bookmark),
              child: ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: Text(copy.localized('继续阅读', 'Continue reading')),
                subtitle: Text(
                  page == null
                      ? lastGame.title
                      : copy.localized(
                          '${lastGame.title} · 第 $page 页',
                          '${lastGame.title} · Page $page',
                        ),
                ),
              ),
            ),
          ),
        for (final (rowIndex, row) in rows.indexed)
          Padding(
            key: ValueKey(row.id),
            padding: const EdgeInsets.only(bottom: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  key: PageStorageKey('tv-shelf-${row.id}'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(right: 2, bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      for (final (index, game)
                          in row.games.take(_shelfLimit).indexed)
                        _tile(
                          game,
                          width: 146,
                          first: index == 0,
                          entry: rowIndex == 0 && index == 0,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _catalog(List<GameInfo> games, double width) {
    final copy = _controller.copy;
    final pageCount = (games.length / _gamesPerPage).ceil();
    final page = math.min(_page, pageCount - 1);
    final columns = (width / 146).floor().clamp(2, 7);
    const gap = 12.0;
    final tileWidth = (width - gap * (columns - 1)) / columns;
    final pageGames = games.skip(page * _gamesPerPage).take(_gamesPerPage);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              copy.localized('${games.length} 款桌游', '${games.length} games'),
            ),
            if (pageCount > 1) ...[
              _pageButton(
                icon: Icons.chevron_left,
                label: copy.localized('上一页', 'Previous page'),
                onPressed: page == 0
                    ? null
                    : () => _changePage(() => _page = page - 1),
              ),
              Text('${page + 1} / $pageCount'),
              _pageButton(
                icon: Icons.chevron_right,
                label: copy.localized('下一页', 'Next page'),
                onPressed: page + 1 == pageCount
                    ? null
                    : () => _changePage(() => _page = page + 1),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (index, game) in pageGames.indexed)
              _tile(
                game,
                width: tileWidth - .01,
                first: index % columns == 0,
                entry: index == 0,
              ),
          ],
        ),
      ],
    );
  }

  Widget _pageButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) => TvFocusButton(
    onPressed: onPressed,
    child: Semantics(
      label: label,
      child: SizedBox.square(dimension: 48, child: Icon(icon)),
    ),
  );

  Widget _tile(
    GameInfo game, {
    required double width,
    required bool first,
    required bool entry,
  }) {
    final palette = AppPalette.of(context);
    final metadata = [
      game.releaseYear,
      game.playerCount,
    ].where((part) => part.trim().isNotEmpty && part.trim() != '—').join(' · ');
    return SizedBox(
      key: ValueKey(game.id),
      width: width,
      child: TvFocusButton(
        autofocus: entry,
        focusNode: entry ? _entryNode : null,
        onLeft: first ? _currentNavNode.requestFocus : null,
        onPressed: () => _openGame(game),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 1.12,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: MobileGameCover(
                    controller: _controller,
                    game: game,
                    cacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
                        .ceil(),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 7, 6, 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      game.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (metadata.isNotEmpty)
                      Text(
                        metadata,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
