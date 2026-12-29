import '../shared/publication_banner.dart';
import '../shared/tv_cast_button.dart';
import 'dart:async';
import '../../features/library/state/update_history.dart';
import '../shared/game_play_facts.dart';
import '../shared/game_expansion_details.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../core/theme/ui_tokens.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/models/game_metadata_text.dart';
import '../../features/games/services/related_game_recommender.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/identity/state/account_runtime.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../desktop/desktop_resolved_image.dart';
import '../desktop/desktop_responsive.dart';
import '../shared/account_screen.dart';
import '../shared/content_cards.dart';
import '../shared/documents/document_viewer_launcher.dart';
import '../shared/favorite_feedback.dart';
import '../shared/game_comments.dart';
import '../shared/game_cover_motion.dart';
import '../shared/hover_carousel_controls.dart';
import 'assistant_chat_screen.dart';
import 'game_content_card.dart';
import 'game_cover.dart';

class GameDetailScreen extends ConsumerStatefulWidget {
  const GameDetailScreen({
    super.key,
    required this.game,
    this.coverOrigin,
    this.publication,
  });
  final UpdateBatch? publication;

  final GameInfo game;
  final CoverOrigin? coverOrigin;

  @override
  ConsumerState<GameDetailScreen> createState() => _GameDetailScreenState();
}

class _GameDetailScreenState extends ConsumerState<GameDetailScreen> {
  late final PageController _galleryController;
  int _galleryIndex = 0;
  final _expansionKey = GlobalKey<ExpansionTargetState>();
  bool _openingRulebook = false;

  @override
  void initState() {
    super.initState();
    _galleryController = PageController(viewportFraction: 0.88);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref.read(updateHistoryProvider.notifier).viewed(widget.game.id),
        );
      }
    });
  }

  @override
  void dispose() {
    _galleryController.dispose();
    super.dispose();
  }

  void _stepGalleryPage(int delta, int count) {
    if (count <= 1 || !_galleryController.hasClients) return;
    final next = (_galleryIndex + delta + count) % count;
    if (AppMotion.reduced(context)) {
      _galleryController.jumpToPage(next);
    } else {
      _galleryController.animateToPage(
        next,
        duration: AppMotion.scroll,
        curve: AppMotion.curve,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStatusProvider);
    ref.watch(appLanguageProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(conversationListProvider);
    ref.watch(recentGamesProvider);
    ref.watch(selectedGameIdProvider);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final game =
        ref
            .read(catalogSnapshotProvider)
            .where((value) => value.id == widget.game.id)
            .firstOrNull ??
        widget.game;
    final gallery = <String>{
      if (game.coverAssetPath.isNotEmpty) game.coverAssetPath,
      ...game.galleryAssetPaths,
    }.toList();
    if (gallery.isEmpty) gallery.add('');
    final tags = game.keywords.isNotEmpty
        ? game.keywords.take(6).toList()
        : game.categoryLine
              .split(RegExp(r'[/／,，·]'))
              .map((value) => value.trim())
              .where((value) => value.isNotEmpty)
              .toList();
    final summary = game.summary.trim().isEmpty ? '-' : game.summary;

    return Scaffold(
      key: const ValueKey('mobile-game-detail'),
      backgroundColor: AppPalette.of(context).pageBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      _roundButton(
                        backdropKey: const ValueKey(
                          'mobile-detail-back-backdrop',
                        ),
                        icon: Icons.arrow_back_ios_new_rounded,
                        tooltip: copy.localized('返回', 'Back'),
                        onTap: () => Navigator.of(context).pop(),
                      ),
                      const Spacer(),
                      TvCastButton(game: game),
                      _topBarBackdrop(
                        key: const ValueKey('mobile-detail-favorite-backdrop'),
                        child: FavoriteToggleButton(
                          key: ValueKey('mobile-detail-favorite-${game.id}'),

                          game: game,
                          color: AppPalette.of(context).primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _roundButton(
                        backdropKey: const ValueKey(
                          'mobile-detail-share-backdrop',
                        ),
                        asset: 'assets/mobile/detail/share.png',
                        tooltip: copy.localized('分享', 'Share'),
                        onTap: () async {
                          await Clipboard.setData(
                            ClipboardData(
                              text: '${game.title} — ${game.subtitle}',
                            ),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  copy.localized('已复制游戏信息', 'Game info copied'),
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    key: const ValueKey('mobile-game-detail-scroll'),
                    padding: const EdgeInsets.only(bottom: 18),
                    children: [
                      SizedBox(
                        height: (MediaQuery.sizeOf(context).width * 0.92).clamp(
                          270.0,
                          480.0,
                        ),
                        child: HoverCarouselControls(
                          enabled: kIsWeb && gallery.length > 1,
                          showControls:
                              kIsWeb &&
                              MediaQuery.sizeOf(context).width <
                                  DesktopResponsive.desktopWindowMinimumWidth,
                          keyPrefix: 'mobile-detail-gallery',
                          onPrevious: () =>
                              _stepGalleryPage(-1, gallery.length),
                          onNext: () => _stepGalleryPage(1, gallery.length),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              PageView.builder(
                                key: const ValueKey('mobile-detail-gallery'),
                                controller: _galleryController,
                                itemCount: gallery.length,
                                onPageChanged: (index) =>
                                    setState(() => _galleryIndex = index),
                                itemBuilder: (context, index) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  child: Semantics(
                                    label: copy.localized('查看大图', 'View image'),
                                    button: true,
                                    child: InkWell(
                                      onTap:
                                          AppPalette.of(context).scheme ==
                                                  ColorSchemeOption
                                                      .warmwoodStudy &&
                                              gallery[index].isNotEmpty
                                          ? () => _openGalleryImage(
                                              gallery[index],
                                            )
                                          : null,
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(22),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            if (index == 0 &&
                                                widget.coverOrigin != null)
                                              HeroMode(
                                                enabled: !AppMotion.reduced(
                                                  context,
                                                ),
                                                child: Hero(
                                                  tag: widget.coverOrigin!.tag,
                                                  child: _GalleryAsset(
                                                    game: game,
                                                    path: gallery[index],
                                                  ),
                                                ),
                                              )
                                            else
                                              _GalleryAsset(
                                                game: game,
                                                path: gallery[index],
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (gallery.length > 1)
                                Positioned(
                                  key: const ValueKey(
                                    'mobile-detail-gallery-indicator',
                                  ),
                                  bottom: 12,
                                  left: 0,
                                  right: 0,
                                  child: IgnorePointer(
                                    child: Center(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 7,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black45,
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: List.generate(
                                            gallery.length,
                                            (dot) => AnimatedContainer(
                                              duration: AppMotion.duration(
                                                context,
                                              ),
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 3,
                                                  ),
                                              width: dot == _galleryIndex
                                                  ? 18
                                                  : 6,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                color: dot == _galleryIndex
                                                    ? Colors.white
                                                    : Colors.white54,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 17),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: game.title,
                                          style: TextStyle(
                                            fontSize: 27,
                                            fontWeight: FontWeight.w700,
                                            color: AppPalette.of(
                                              context,
                                            ).textPrimary,
                                          ),
                                        ),
                                        if (game.subtitle.trim().isNotEmpty &&
                                            game.subtitle.trim() !=
                                                game.title.trim())
                                          TextSpan(
                                            text: '  ${game.subtitle}',
                                            style: TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w600,
                                              color: AppPalette.of(
                                                context,
                                              ).textSecondary,
                                            ),
                                          ),
                                      ],
                                    ),
                                    key: const ValueKey('mobile-detail-title'),
                                  ),
                                ),
                                Icon(
                                  Icons.star_rounded,
                                  size: 28,
                                  color: ContentCardStyle.ratingColor,
                                ),
                                Text(
                                  GameMetadataText.hasScore(game.score)
                                      ? game.score
                                      : copy.localized('暂无评分', 'Not rated'),
                                  style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w700,
                                    color: ContentCardStyle.ratingColor,
                                  ),
                                ),
                              ],
                            ),
                            if (GameMetadataText.showRatingCount(
                              game.score,
                              game.scoreCountLabel,
                            ))
                              Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  game.scoreCountLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppPalette.of(context).textSecondary,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 14),
                            if (widget.publication case final b?)
                              PublicationBanner(
                                game: game,
                                batch: b,
                                rules: () => _openDocument(game),
                                expansions: () =>
                                    revealExpansion(_expansionKey),
                              ),
                            if (game.heroTagline.trim().isNotEmpty &&
                                game.heroTagline.trim() != game.summary.trim())
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(15),
                                decoration: BoxDecoration(
                                  color: AppPalette.of(
                                    context,
                                  ).surfaceContainer,
                                  borderRadius: BorderRadius.circular(15),
                                  border: Border.all(
                                    color: AppPalette.of(context).outline,
                                  ),
                                ),
                                child: Text(
                                  game.heroTagline,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AppPalette.of(context).textSecondary,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: AppPalette.of(context).surfaceContainer,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppPalette.of(context).outline,
                                ),
                              ),
                              child: Row(
                                children: [
                                  _stat(
                                    Icons.people_alt_rounded,
                                    GameMetadataText.players(game.playerCount),
                                    copy.localized('游戏人数', 'Players'),
                                    const Color(0xFFEE8A45),
                                  ),
                                  _statDivider(),
                                  _stat(
                                    Icons.schedule_rounded,
                                    GameMetadataText.playTime(game.playTime),
                                    copy.localized('游戏时长', 'Play time'),
                                    AppPalette.of(context).primary,
                                  ),
                                  _statDivider(),
                                  _stat(
                                    Icons.bar_chart_rounded,
                                    game.complexity,
                                    copy.localized('游戏难度', 'Difficulty'),
                                    const Color(0xFFF6B833),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 13),
                            if (tags.isNotEmpty)
                              Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: tags
                                    .map(
                                      (tag) => Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppPalette.of(
                                            context,
                                          ).surfaceContainer,
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                        ),
                                        child: Text(
                                          tag,
                                          style: TextStyle(
                                            color: AppPalette.of(
                                              context,
                                            ).textPrimary,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            const SizedBox(height: 16),
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppPalette.of(context).surface,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    copy.localized('游戏简介', 'About this game'),
                                    style: ContentCardStyle.section(context),
                                  ),
                                  Text(
                                    summary,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(height: 1.6),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            if (game.expansions.isNotEmpty) ...[
                              ExpansionTarget(
                                key: _expansionKey,
                                child: GameExpansionDetails(
                                  game,

                                  compact: true,
                                  onAskAi: () => _askGame(game),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                            GamePlayFacts(
                              game: game,
                              copy: copy,
                              showCredits: true,
                            ),
                            const SizedBox(height: 16),
                            _relatedGames(game),
                            const SizedBox(height: 16),
                            Padding(
                              key: const ValueKey(
                                'mobile-game-comments-section',
                              ),
                              padding: const EdgeInsets.only(top: 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Divider(
                                    height: 24,
                                    color: AppPalette.of(
                                      context,
                                    ).outline.withValues(alpha: 0.32),
                                  ),
                                  GameCommentsPanel(
                                    key: ValueKey('comments-${game.slug}'),
                                    gameSlug: game.slug,
                                    gameTitle: game.title,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 9, 16, 10),
          decoration: BoxDecoration(
            color: AppPalette.of(context).pageBackground,
          ),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 588),
              child: _bottomActions(game),
            ),
          ),
        ),
      ),
    );
  }

  void _askGame(GameInfo game) {
    if (!ref.read(conversationListProvider).openGameAssistant(game.id)) return;
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => AssistantChatScreen()));
  }

  Future<void> _openGalleryImage(String path) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black87,
      transitionDuration: AppMotion.duration(context, AppMotion.content),
      pageBuilder: (context, animation, secondaryAnimation) => Material(
        color: Colors.transparent,
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: DesktopResolvedImage(
                  assetPath: path,
                  palette: AppPalette.of(context),
                  fit: BoxFit.contain,
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filledTonal(
                  tooltip: '关闭图片',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: .96, end: 1).animate(
                CurvedAnimation(parent: animation, curve: AppMotion.curve),
              ),
              child: child,
            ),
          ),
    );
  }

  Widget _bottomActions(GameInfo game) => LayoutBuilder(
    builder: (context, constraints) {
      final copy = ref.read(appSettingsProvider.notifier).copy;
      final palette = AppPalette.of(context);
      final actionShape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      );
      final rules = OutlinedButton.icon(
        key: const ValueKey('mobile-detail-rules'),
        onPressed: _openingRulebook ? null : () => _openDocument(game),
        icon: _openingRulebook
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.menu_book_rounded, size: 20),
        label: Text(copy.rulesBook),
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.primary,
          backgroundColor: palette.surfaceContainer,
          disabledForegroundColor: palette.primary.withValues(alpha: 0.65),
          disabledBackgroundColor: palette.surfaceContainer,
          side: BorderSide.none,
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          shape: actionShape,
        ),
      );
      final ai = FilledButton.icon(
        key: const ValueKey('mobile-detail-ask-ai'),
        onPressed: () => _askGame(game),
        icon: const Icon(Icons.smart_toy_rounded, size: 20),
        label: Text(copy.askAiAssistant),
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          shape: actionShape,
        ),
      );
      if (constraints.maxWidth < 300 ||
          MediaQuery.textScalerOf(context).scale(14) > 18) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [rules, const SizedBox(height: 8), ai],
        );
      }
      return Row(
        children: [
          Expanded(child: rules),
          const SizedBox(width: UiTokens.itemGap),
          Expanded(child: ai),
        ],
      );
    },
  );

  Widget _topBarBackdrop({Key? key, required Widget child}) => Material(
    key: key,
    color: AppPalette.of(context).surfaceContainer,
    borderRadius: BorderRadius.circular(18),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget _roundButton({
    Key? key,
    Key? backdropKey,
    IconData? icon,
    Color? iconColor,
    String? asset,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return _topBarBackdrop(
      key: backdropKey,
      child: IconButton(
        key: key,
        tooltip: tooltip,
        onPressed: onTap,
        icon: asset == null
            ? Icon(
                icon,
                size: 21,
                color: iconColor ?? AppPalette.of(context).textPrimary,
              )
            : _assetIcon(asset, 23),
      ),
    );
  }

  Widget _assetIcon(String path, double size) => ClipRect(
    child: SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Transform.scale(
          scale: 2.25,
          child: Image.asset(path, width: size, height: size),
        ),
      ),
    ),
  );

  Widget _statDivider() =>
      Container(width: 1, height: 32, color: AppPalette.of(context).outline);

  Widget _stat(IconData icon, String value, String label, Color iconColor) {
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: iconColor, size: 22),
          const SizedBox(width: 5),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value.trim().isEmpty ? '-' : value,
                  style: ContentCardStyle.title(context).copyWith(fontSize: 13),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppPalette.of(context).textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _relatedGames(GameInfo game) {
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final results = const RelatedGameRecommender().recommend(
      source: game,
      catalog: ref.read(catalogSnapshotProvider),
    );
    if (results.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('mobile-related-games-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy.localized('相关游戏', 'Related games'),
          style: ContentCardStyle.section(context),
        ),
        const SizedBox(height: 10),
        ContentCardStrip(
          keyPrefix: 'mobile-detail-related',
          itemCount: results.length,
          metadata: results.map(
            (result) => ContentCardStyle.attributes(result.game.categoryLine),
          ),
          itemBuilder: (context, index, metrics) => GameContentCard(
            key: ValueKey('mobile-related-game-${results[index].game.id}'),

            game: results[index].game,
            metrics: metrics,
            onTap: () => _openRelatedGame(results[index].game),
            description: _relatedReason(results[index].reason),
          ),
        ),
      ],
    );
  }

  String _relatedReason(String reason) => switch (reason) {
    'players' =>
      ref
          .read(appSettingsProvider.notifier)
          .copy
          .localized('适合相近人数', 'Similar player count'),
    'difficulty' =>
      ref
          .read(appSettingsProvider.notifier)
          .copy
          .localized('难度相近', 'Similar difficulty'),
    'rating' =>
      ref
          .read(appSettingsProvider.notifier)
          .copy
          .localized('按评分推荐', 'Recommended by rating'),
    _ =>
      ref
          .read(appSettingsProvider.notifier)
          .copy
          .localized('共同特色：$reason', 'Shared trait: $reason'),
  };

  Future<void> _openRelatedGame(GameInfo game) async {
    final currentGameId = widget.game.id;
    ref.read(selectedGameIdProvider.notifier).selectForBrowsing(game.id);
    await ref.read(recentGamesProvider.notifier).recordRecentlyViewed(game);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GameDetailScreen(game: game)),
    );
    if (mounted) {
      ref
          .read(selectedGameIdProvider.notifier)
          .selectForBrowsing(currentGameId);
    }
  }

  Future<void> _openDocument(GameInfo game) async {
    if (!ref.read(documentResolverProvider).libraryAccessAllowed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ref
                .read(appSettingsProvider.notifier)
                .copy
                .localized(
                  '公开资料暂不可用，请检查服务地址',
                  'Public library unavailable. Check the service URL.',
                ),
          ),
          persist: false,
          action:
              ref.read(accountStatusProvider)?.actions.supportsSignIn == true
              ? SnackBarAction(
                  label: ref
                      .read(appSettingsProvider.notifier)
                      .copy
                      .localized('连接设置', 'Connection settings'),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const AccountScreen()),
                  ),
                )
              : null,
        ),
      );
      return;
    }
    final title = ref.read(appSettingsProvider.notifier).copy.rulesBook;
    setState(() => _openingRulebook = true);
    var viewerOpened = false;
    try {
      final ResolvedDocument? document = await ref
          .read(documentResolverProvider)
          .resolveRulebookDocument(game);
      if (!mounted) return;
      if (document == null) {
        _documentUnavailable(title);
        return;
      }
      final viewer = DocumentViewerLauncher.open(
        context,

        document: document,
        title: title,
      );
      // Navigator's future completes when the viewer closes, not when it opens.
      viewerOpened = true;
      if (mounted) setState(() => _openingRulebook = false);
      await viewer;
    } catch (_) {
      if (mounted) {
        _documentUnavailable(title);
      }
    } finally {
      if (mounted && !viewerOpened) {
        setState(() => _openingRulebook = false);
      }
    }
  }

  void _documentUnavailable(String title) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ref
                .read(appSettingsProvider.notifier)
                .copy
                .documentUnavailable(title),
          ),
        ),
      );
  }
}

class _GalleryAsset extends ConsumerWidget {
  const _GalleryAsset({required this.game, required this.path});

  final GameInfo game;
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (path.isEmpty) {
      return MobileGameCover(game: game);
    }
    return DesktopResolvedImage(
      assetPath: path,
      palette: AppPalette.of(context),
    );
  }
}
