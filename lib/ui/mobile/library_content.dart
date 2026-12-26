import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/browse_session.dart';
import '../../app/state/browse_session_provider.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/ui_tokens.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/models/game_metadata_text.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/catalog_empty_state.dart';
import '../shared/content_cards.dart';
import '../shared/content_entrance.dart';
import '../shared/library_catalog_status.dart';
import '../shared/library_check_progress.dart';
import '../shared/library_viewport.dart';
import 'keyboard_first_back.dart';
import 'game_cover.dart';

class MobileLibraryContent extends ConsumerStatefulWidget {
  const MobileLibraryContent({super.key, required this.onOpenGame});

  final ValueChanged<GameInfo> onOpenGame;

  @override
  ConsumerState<MobileLibraryContent> createState() =>
      _MobileLibraryContentState();
}

class _MobileLibraryContentState extends ConsumerState<MobileLibraryContent> {
  final _search = TextEditingController();
  final _scroll = ScrollController(keepScrollOffset: false);
  LibraryBrowseState get _browse => ref.read(browseSessionProvider).library;
  int get _category => _browse.category;

  static const _categories = [
    ('all', '全部', 'All'),
    ('strategy', '策略', 'Strategy'),
    ('family', '家庭', 'Family'),
    ('party', '聚会', 'Party'),
    ('cooperative', '合作', 'Co-op'),
    ('two_player', '双人', 'Two-player'),
  ];

  @override
  void initState() {
    super.initState();
    _search.text = _browse.query;
    _search.addListener(_queryChanged);
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _queryChanged() {
    if (_browse.query != _search.text) {
      _browse.query = _search.text;
      _browse.resetPosition();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(catalogSnapshotProvider);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final query = _search.text.trim().toLowerCase();
    final games = _browse.filter(ref.read(catalogSnapshotProvider));

    final page = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Image.asset(
                    'assets/desktop/home/logo.png',
                    width: 50,
                    height: 50,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          copy.appTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: AppPalette.of(context).textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                key: const ValueKey('mobile-library-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: copy.localized(
                    '搜索桌游 / 机制 / 作者',
                    'Search games / mechanics / designers',
                  ),
                  hintStyle: TextStyle(
                    color: AppPalette.of(context).textSecondary,
                    fontSize: 14,
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: AppPalette.of(context).textSecondary,
                  ),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: copy.localized('清除搜索', 'Clear search'),
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(Icons.close_rounded),
                        ),
                  filled: true,
                  fillColor: AppPalette.of(context).inputSurface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            LibraryCheckProgress(),
            if (ref.read(catalogSnapshotProvider).isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LibraryCatalogStatus(),
              ),
            SizedBox(
              height: 44,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                itemCount: _categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 7),
                itemBuilder: (context, index) {
                  final selected = _category == index;
                  return ChoiceChip(
                    key: ValueKey('mobile-library-category-$index'),
                    label: Text(
                      copy.localized(
                        _categories[index].$2,
                        _categories[index].$3,
                      ),
                    ),
                    selected: selected,
                    onSelected: (_) => setState(() {
                      _browse.category = index;
                      _browse.resetPosition();
                    }),
                    showCheckmark: false,
                    backgroundColor: AppPalette.of(context).surfaceContainer,
                    selectedColor: AppPalette.of(context).primary,
                    labelStyle: TextStyle(
                      color: selected
                          ? AppPalette.of(context).onPrimary
                          : AppPalette.of(context).textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            if (_browse.hasFilters || _browse.sort != 'catalog')
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('mobile-library-clear-filters'),
                  onPressed: () => setState(_browse.clearFilters),
                  child: Text(
                    copy.localized('清除筛选与排序', 'Clear filters and sorting'),
                  ),
                ),
              ),
            Expanded(
              child: games.isEmpty
                  ? Center(
                      child: CatalogEmptyState(
                        emptyMessage: copy.localized(
                          '没有找到桌游',
                          'No games found',
                        ),
                        onClear: _browse.hasFilters || query.isNotEmpty
                            ? () => setState(() {
                                _search.clear();
                                _browse.clearFilters();
                              })
                            : null,
                        clearLabel: copy.localized(
                          '清除搜索和筛选',
                          'Clear search and filters',
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = ((constraints.maxWidth - 20) / 172)
                            .floor()
                            .clamp(2, 4);
                        final width =
                            (constraints.maxWidth - 32 - (columns - 1) * 12) /
                            columns;
                        final coverHeight = width * 4 / 3;
                        final infoHeight = games
                            .map(
                              (game) =>
                                  _GameCard.infoHeight(context, game, width),
                            )
                            .reduce((a, b) => a > b ? a : b);
                        return LibraryViewport(
                          state: _browse,
                          ids: games.map((g) => g.id).toList(),
                          layout: (
                            constraints.maxWidth,
                            columns,
                            coverHeight,
                            infoHeight,
                          ),
                          controller: _scroll,
                          estimate: (index) =>
                              (index ~/ columns) *
                              (coverHeight + infoHeight + 12),
                          builder: (keys) => GridView.builder(
                            controller: _scroll,
                            key: const ValueKey('mobile-library-grid'),
                            padding: const EdgeInsets.fromLTRB(
                              UiTokens.pageInset,
                              0,
                              UiTokens.pageInset,
                              UiTokens.sectionGap,
                            ),
                            itemCount: games.length,
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                  mainAxisExtent: coverHeight + infoHeight,
                                ),
                            itemBuilder: (context, index) => ContentEntrance(
                              key: ValueKey(
                                'mobile-library-entrance-${games[index].id}',
                              ),
                              order: index,
                              animate:
                                  index < 6 &&
                                  _browse.revealed.add(games[index].id),
                              changeIdentity: (
                                index,
                                games[index].title,
                                games[index].score,
                                games[index].coverAssetPath,
                              ),
                              child: _GameCard(
                                key: keys[games[index].id],

                                game: games[index],
                                coverHeight: coverHeight,
                                onOpen: () => widget.onOpenGame(games[index]),
                              ),
                            ),
                          ),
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

class _GameCard extends ConsumerWidget {
  static double infoHeight(BuildContext context, GameInfo game, double width) {
    double measure(
      String text,
      TextStyle style,
      double maxWidth, {
      int? maxLines,
    }) {
      if (text.isEmpty) return 0;
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: maxLines,
      )..layout(maxWidth: maxWidth);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final body = ContentCardStyle.body(context);
    final scoreHeight = measure(
      game.score,
      ContentCardStyle.score(context),
      width - 24,
    );
    final iconHeight = MediaQuery.textScalerOf(context).scale(14) * 1.2;
    final ratingHeight = scoreHeight > iconHeight ? scoreHeight : iconHeight;
    return (52 +
            measure(
              game.title,
              ContentCardStyle.title(context),
              width - 24,
              maxLines: 2,
            ) +
            ContentAttributeTags.heightFor(context, _tags(game), width - 24) +
            ratingHeight.clamp(18.0, double.infinity) +
            measure(
              GameMetadataText.players(game.playerCount),
              body,
              width - 41,
            ) +
            measure(GameMetadataText.playTime(game.playTime), body, width - 41))
        .ceilToDouble();
  }

  const _GameCard({
    super.key,
    required this.game,
    required this.coverHeight,
    required this.onOpen,
  });

  final GameInfo game;
  final double coverHeight;
  final VoidCallback onOpen;

  static List<String> _tags(GameInfo game) => game.categoryLine
      .split(RegExp(r'[/／,，·]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .take(2)
      .toList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tags = _tags(game);
    return Material(
      color: AppPalette.of(context).surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ContentCardStyle.radius),
        side: BorderSide(color: AppPalette.of(context).outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('mobile-library-game-${game.id}'),
        borderRadius: BorderRadius.circular(ContentCardStyle.radius),
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: coverHeight,
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: Center(
                  child: MobileGameCover(game: game, fit: BoxFit.contain),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      game.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ContentCardStyle.title(context),
                    ),
                    const SizedBox(height: 4),
                    if (tags.isNotEmpty) ContentAttributeTags(tags: tags),
                    const SizedBox(height: 8),
                    ContentRating(score: game.score),
                    const Spacer(),
                    _GameCardFact(
                      icon: Icons.people_alt_rounded,
                      text: GameMetadataText.players(game.playerCount),
                    ),
                    const SizedBox(height: 4),
                    _GameCardFact(
                      icon: Icons.schedule_rounded,
                      text: GameMetadataText.playTime(game.playTime),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GameCardFact extends StatelessWidget {
  const _GameCardFact({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 12, color: AppPalette.of(context).textSecondary),
      const SizedBox(width: 5),
      Expanded(
        child: Text(
          text,
          softWrap: true,
          style: ContentCardStyle.body(context),
        ),
      ),
    ],
  );
}
