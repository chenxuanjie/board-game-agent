import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/games/models/game_info.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/games/state/favorites_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/catalog_empty_state.dart';
import '../shared/library_catalog_status.dart';
import 'keyboard_first_back.dart';
import 'game_cover.dart';

class MobileGameSearchScreen extends ConsumerStatefulWidget {
  const MobileGameSearchScreen({
    super.key,
    required this.onOpenGame,
    this.favoritesOnly = false,
    this.recentOnly = false,
  });

  final ValueChanged<GameInfo> onOpenGame;
  final bool favoritesOnly;
  final bool recentOnly;

  @override
  ConsumerState<MobileGameSearchScreen> createState() =>
      _MobileGameSearchScreenState();
}

class _MobileGameSearchScreenState
    extends ConsumerState<MobileGameSearchScreen> {
  final _queryController = TextEditingController();

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(catalogProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(favoritesProvider);
    ref.watch(recentGamesProvider);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final query = _queryController.text.trim().toLowerCase();
    final games =
        (widget.favoritesOnly
                ? ref.read(favoritesProvider.notifier).favoriteGames
                : widget.recentOnly
                ? ref.read(recentGamesProvider.notifier).recentlyViewedGames
                : ref.read(catalogSnapshotProvider))
            .where(
              (game) =>
                  query.isEmpty ||
                  <String>[
                    game.title,
                    game.subtitle,
                    ...game.aliases,
                    ...game.designers,
                    ...game.keywords,
                    game.categoryLine,
                  ].any((value) => value.toLowerCase().contains(query)),
            )
            .toList(growable: false);

    final page = Scaffold(
      backgroundColor: const Color(0xFFFFFBF7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFFBF7),
        title: Text(
          copy.localized(
            widget.favoritesOnly
                ? '我的喜欢'
                : widget.recentOnly
                ? '最近浏览'
                : '搜索游戏',
            widget.favoritesOnly
                ? 'My likes'
                : widget.recentOnly
                ? 'Recently viewed'
                : 'Search games',
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: TextField(
                key: const ValueKey('mobile-game-query'),
                controller: _queryController,
                autofocus: !widget.favoritesOnly && !widget.recentOnly,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: copy.localized(
                    '游戏 / 机制 / 作者',
                    'Game / mechanism / designer',
                  ),
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: Color(0xFFF0E5DD)),
                  ),
                ),
              ),
            ),
            if (ref.read(catalogProvider.notifier).gameCatalogFailed &&
                ref.read(catalogSnapshotProvider).isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LibraryCatalogStatus(),
              ),
            Expanded(
              child: games.isEmpty
                  ? Center(
                      child: CatalogEmptyState(
                        emptyMessage: copy.localized(
                          widget.favoritesOnly && query.isEmpty
                              ? '还没有喜欢的桌游'
                              : widget.recentOnly && query.isEmpty
                              ? '还没有浏览记录'
                              : query.isEmpty &&
                                    !ref
                                        .read(catalogSnapshotProvider)
                                        .isNotEmpty
                              ? '暂无桌游资料'
                              : '没有找到桌游',
                          widget.favoritesOnly && query.isEmpty
                              ? 'No liked games yet'
                              : widget.recentOnly && query.isEmpty
                              ? 'No recently viewed games'
                              : query.isEmpty &&
                                    !ref
                                        .read(catalogSnapshotProvider)
                                        .isNotEmpty
                              ? 'No games yet'
                              : 'No games found',
                        ),
                        onClear: query.isEmpty
                            ? null
                            : () => setState(_queryController.clear),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: games.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final game = games[index];
                        return ListTile(
                          key: ValueKey('mobile-search-game-${game.id}'),
                          onTap: () => widget.onOpenGame(game),
                          tileColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: const BorderSide(color: Color(0xFFF1E9E2)),
                          ),
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(7),
                            child: SizedBox(
                              width: 42,
                              height: 54,
                              child: MobileGameCover(game: game),
                            ),
                          ),
                          title: Text(
                            game.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle:
                              game.subtitle.trim().isEmpty ||
                                  game.subtitle.trim() == game.title.trim()
                              ? null
                              : Text(
                                  game.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
    return KeyboardFirstBack(child: page);
  }
}
