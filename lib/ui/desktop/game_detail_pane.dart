import '../shared/game_expansion_details.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/models/game_metadata_text.dart';
import '../../features/games/services/related_game_recommender.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/games/state/favorites_provider.dart';
import '../../features/games/state/gallery_selections_provider.dart';
import '../../features/library/models/game_resource.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/library/models/structured_faq.dart';
import '../../features/library/state/structured_faq_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/content_entrance.dart';
import '../shared/documents/document_viewer_launcher.dart';
import '../shared/favorite_feedback.dart';
import '../shared/game_comments.dart';
import '../shared/hover_horizontal_scrollbar.dart';
import 'content_primitives.dart';
import 'desktop_resolved_image.dart';
import 'desktop_responsive.dart';
import 'theme.dart';

class DesktopGameDetailPane extends ConsumerStatefulWidget {
  const DesktopGameDetailPane({
    super.key,
    required this.game,
    required this.backTooltip,
    required this.onBack,
    required this.onOpenRules,
    required this.onAskAi,
    required this.onToggleFavorite,
    required this.onOpenGame,
    this.coverKey,
    this.favoriteSaving = false,
    this.favoritePreview,
  });

  final GameInfo game;
  final String backTooltip;
  final VoidCallback onBack;
  final VoidCallback onOpenRules;
  final VoidCallback onAskAi;
  final ValueChanged<GameInfo> onToggleFavorite;
  final ValueChanged<GameInfo> onOpenGame;
  final Key? coverKey;
  final bool favoriteSaving;
  final bool? favoritePreview;

  @override
  ConsumerState<DesktopGameDetailPane> createState() =>
      _DesktopGameDetailPaneState();
}

class _DesktopGameDetailPaneState extends ConsumerState<DesktopGameDetailPane> {
  int _tab = 0;
  int get _galleryIndex => ref
      .read(gallerySelectionsProvider.notifier)
      .gameGalleryIndex(game, _galleryPaths());

  static const _tabs = ['游戏介绍', '规则摘要'];

  @override
  void didUpdateWidget(covariant DesktopGameDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game.id != widget.game.id) {
      _tab = 0;
    }
  }

  GameInfo get game => widget.game;
  bool get _isFavorite =>
      widget.favoritePreview ??
      ref.read(favoritesProvider.notifier).isFavorite(game);
  String value(String text) => desktopContentValue(text);

  void _selectGalleryImage(int index, int count) {
    if (count <= 0 || index < 0 || index >= count || index == _galleryIndex) {
      return;
    }
    _persistGalleryImage(_galleryPaths()[index]);
    setState(() {});
  }

  void _persistGalleryImage(String path) {
    unawaited(
      ref
          .read(gallerySelectionsProvider.notifier)
          .rememberGameGalleryImage(game, path)
          .catchError((Object _) {
            if (!mounted) return;
            final copy = ref.read(appSettingsProvider.notifier).copy;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  copy.localized('图片位置未保存', 'Image position was not saved'),
                ),
              ),
            );
          }),
    );
  }

  void _stepGallery(int delta, int count) {
    if (count <= 1) return;
    final next = (_galleryIndex + delta + count) % count;
    _selectGalleryImage(next, count);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(appPaletteProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(favoritesProvider);
    ref.watch(gallerySelectionsProvider);

    return Column(
      key: ValueKey<String>('desktop-game-detail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ContentEntrance(key: ValueKey(game.id), child: _hero()),
        _gallery(),
        Container(
          margin: EdgeInsets.fromLTRB(14, 14, 14, 0),
          decoration: BoxDecoration(
            color: desktopColors(context).card,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: desktopColors(context).line),
          ),
          child: Column(
            children: [
              LayoutBuilder(
                builder: (context, constraints) => constraints.maxWidth < 650
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(width: 650, child: _tabBar()),
                      )
                    : _tabBar(),
              ),
              _tabContent(),
            ],
          ),
        ),
        _relatedSection(),
        Container(
          key: ValueKey('desktop-game-comments-section'),
          margin: EdgeInsets.fromLTRB(14, 14, 14, 0),
          padding: EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: desktopColors(context).card,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: desktopColors(context).line),
          ),
          child: GameCommentsPanel(
            key: ValueKey('comments-${game.slug}'),
            gameSlug: game.slug,
            gameTitle: game.title,
          ),
        ),
        SizedBox(height: 16),
      ],
    );
  }

  Widget _hero() {
    final paths = _galleryPaths();
    final galleryIndex = paths.isEmpty
        ? 0
        : _galleryIndex.clamp(0, paths.length - 1).toInt();
    final heroPath = paths.isEmpty ? '' : paths[galleryIndex];
    return LayoutBuilder(
      builder: (context, constraints) {
        final metrics = DesktopMetricsScope.of(context);
        final condensed =
            constraints.maxWidth < DesktopResponsive.narrowBreakpoint;
        final showTags = constraints.maxWidth >= 1100;
        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final imageHeight = DesktopResponsive.detailHeroHeightFor(
          constraints.maxWidth,
        );
        final minimumHeight = metrics.px(condensed ? 360 : 440) * textScale;
        return Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && paths.length > 1) {
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                _stepGallery(-1, paths.length);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                _stepGallery(1, paths.length);
                return KeyEventResult.handled;
              }
            }
            return KeyEventResult.ignored;
          },
          child: SizedBox(
            key: widget.coverKey,
            height: imageHeight > minimumHeight ? imageHeight : minimumHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DesktopResolvedImage(
                  key: ValueKey<String>(
                    'desktop-detail-gallery-image-$galleryIndex',
                  ),

                  assetPath: heroPath,
                  palette: ref.read(appPaletteProvider),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Color(0xB319110D),
                        Color(0x6718100D),
                        Color(0x0018100D),
                      ],
                      stops: [0, .4, 1],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x1A000000),
                        Colors.transparent,
                        Color(0x99000000),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: metrics.insets(
                    condensed
                        ? EdgeInsets.fromLTRB(20, 16, 20, 16)
                        : EdgeInsets.fromLTRB(34, 24, 32, 24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _RoundIcon(
                            icon: Icons.arrow_back_rounded,
                            tooltip: widget.backTooltip,
                            onTap: widget.onBack,
                          ),
                          const Spacer(),
                          if (heroPath.isNotEmpty &&
                              AppPalette.of(context).scheme ==
                                  ColorSchemeOption.warmwoodStudy)
                            _RoundIcon(
                              icon: Icons.zoom_in_rounded,
                              tooltip: '查看大图',
                              showTooltip: false,
                              onTap: () => _openGalleryImage(heroPath),
                            ),
                        ],
                      ),
                      Spacer(),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: metrics.px(640)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              key: ValueKey('desktop-detail-title'),
                              value(game.title),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: metrics.font(condensed ? 34 : 42),
                                height: 1.15,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            if (game.subtitle.trim().isNotEmpty &&
                                game.subtitle.trim() != game.title.trim()) ...[
                              SizedBox(height: metrics.px(4)),
                              Text(
                                value(game.subtitle),
                                style: TextStyle(
                                  color: Color(0xFFF2E7DF),
                                  fontSize: metrics.font(condensed ? 16 : 19),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            if (game.heroTagline.trim().isNotEmpty &&
                                game.heroTagline.trim() !=
                                    game.summary.trim()) ...[
                              SizedBox(height: metrics.px(condensed ? 10 : 16)),
                              Text(
                                '“ ${value(game.heroTagline)} ”',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: metrics.font(condensed ? 14 : 16),
                                  height: 1.45,
                                ),
                              ),
                            ],
                            SizedBox(height: metrics.px(condensed ? 12 : 18)),
                            Row(
                              children: [
                                Icon(
                                  Icons.star_rounded,
                                  color: Color(0xFFFFD12D),
                                  size: metrics.px(condensed ? 24 : 28),
                                ),
                                SizedBox(width: metrics.px(7)),
                                Text(
                                  value(game.score),
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: metrics.font(condensed ? 22 : 26),
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                SizedBox(width: metrics.px(10)),
                                Flexible(
                                  child: Text(
                                    '(${value(game.scoreCountLabel)})',
                                    style: TextStyle(
                                      color: Color(0xFFD9CEC7),
                                      fontSize: metrics.font(
                                        condensed ? 11 : 13,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: metrics.px(condensed ? 12 : 20)),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: metrics.px(480),
                              ),
                              child: LayoutBuilder(
                                builder: (context, bounds) {
                                  final columns = textScale > 1.4 ? 2 : 3;
                                  final width = bounds.maxWidth / columns;
                                  final items = [
                                    (
                                      Icons.group_rounded,
                                      GameMetadataText.players(
                                        game.playerCount,
                                      ),
                                      '推荐人数',
                                    ),
                                    (
                                      Icons.schedule_rounded,
                                      GameMetadataText.playTime(game.playTime),
                                      '游戏时长',
                                    ),
                                    (
                                      Icons.bar_chart_rounded,
                                      value(game.complexity),
                                      '游戏难度',
                                    ),
                                  ];
                                  return Wrap(
                                    runSpacing: metrics.px(12),
                                    children: [
                                      for (var i = 0; i < items.length; i++)
                                        _HeroMetric(
                                          items[i].$1,
                                          items[i].$2,
                                          items[i].$3,
                                          key: ValueKey<String>(
                                            'desktop-detail-hero-metric-$i',
                                          ),
                                          width: width,
                                          compact: condensed,
                                          leadingPadding: i % columns > 0,
                                          showDivider:
                                              (i + 1) % columns != 0 &&
                                              i != items.length - 1,
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            if (showTags) ...[
                              SizedBox(height: 15),
                              Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: [
                                  for (final tag in _tags().take(6))
                                    _HeroTag(tag),
                                ],
                              ),
                            ],
                            SizedBox(height: metrics.px(18)),
                            Wrap(
                              spacing: metrics.px(14),
                              runSpacing: metrics.px(12),
                              children: [
                                _HeroButton(
                                  key: ValueKey<String>(
                                    'desktop-detail-favorite-button',
                                  ),
                                  label: _isFavorite ? '已喜欢' : '喜欢',
                                  icon: _isFavorite
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  onTap: widget.favoriteSaving
                                      ? null
                                      : () => widget.onToggleFavorite(game),
                                  busy: widget.favoriteSaving,
                                  pendingLabel: ref
                                      .read(appSettingsProvider.notifier)
                                      .copy
                                      .localized('保存中', 'Saving'),
                                  width: condensed ? 128 : 144,
                                  compact: condensed,
                                ),
                                _HeroButton(
                                  label: '询问 AI',
                                  icon: Icons.auto_awesome_rounded,
                                  onTap: widget.onAskAi,
                                  light: true,
                                  compact: condensed,
                                  width: condensed ? 120 : 134,
                                ),
                              ],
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
        );
      },
    );
  }

  List<String> _tags() {
    final tags = <String>{...game.keywords};
    if (game.categoryLine.trim().isNotEmpty) tags.add(game.categoryLine);
    if (tags.isEmpty) tags.add('-');
    return tags.toList();
  }

  List<String> _galleryPaths() {
    final paths = <String>{};
    if (game.bannerAssetPath.trim().isNotEmpty) {
      paths.add(game.bannerAssetPath);
    }
    paths.addAll(
      game.galleryAssetPaths.where((path) => path.trim().isNotEmpty),
    );
    if (game.coverAssetPath.trim().isNotEmpty) paths.add(game.coverAssetPath);
    return paths.toList();
  }

  Future<void> _openGalleryImage(String path) => showGeneralDialog<void>(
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

  Widget _gallery() {
    final paths = _galleryPaths();
    if (paths.isEmpty) {
      return SizedBox(
        height: 96,
        child: Center(
          child: Text(
            '暂无图片',
            style: TextStyle(color: desktopColors(context).secondaryText),
          ),
        ),
      );
    }
    return Container(
      height: 108,
      color: desktopTone(context, Color(0xFFFFF9F2), DesktopToneRole.soft),
      padding: EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: paths.length,
        separatorBuilder: (_, _) => SizedBox(width: 8),
        itemBuilder: (context, index) => Tooltip(
          message: '查看第 ${index + 1} 张图片',
          child: Semantics(
            button: true,
            selected: index == _galleryIndex,
            label: '第 ${index + 1} 张图片',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: InkWell(
                key: ValueKey<String>(
                  'desktop-detail-gallery-thumbnail-$index',
                ),
                onTap: () => _selectGalleryImage(index, paths.length),
                borderRadius: BorderRadius.circular(9),
                child: Container(
                  width: 146,
                  padding: EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: index == _galleryIndex
                          ? desktopColors(context).orange
                          : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: DesktopResolvedImage(
                      assetPath: paths[index],
                      palette: ref.read(appPaletteProvider),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabBar() =>
      AppPalette.of(context).scheme == ColorSchemeOption.warmwoodStudy
      ? _warmTabBar()
      : _originalTabBar();

  // Motion Prompt #057, MIT License (c) 2026 Shohei Ohtaki.
  // https://showheyohtaki.github.io/motion-prompt/#057
  Widget _tabContent() {
    final warm =
        AppPalette.of(context).scheme == ColorSchemeOption.warmwoodStudy;
    final current = _tab;
    final content = AnimatedSwitcher(
      key: const ValueKey('detail-tab-content'),
      duration: AppMotion.duration(
        context,
        warm ? const Duration(milliseconds: 300) : AppMotion.menu,
      ),
      switchInCurve: Curves.linear,
      switchOutCurve: Curves.linear,
      layoutBuilder: warm
          ? (currentChild, previousChildren) => Stack(
              alignment: Alignment.topCenter,
              children: [...previousChildren, ?currentChild],
            )
          : AnimatedSwitcher.defaultLayoutBuilder,
      transitionBuilder: warm
          ? (child, animation) {
              return AnimatedBuilder(
                animation: animation,
                child: child,
                builder: (context, content) {
                  final incoming = animation.status != AnimationStatus.reverse;
                  final opacity = const Interval(
                    1 / 3,
                    1,
                  ).transform(animation.value);
                  return IgnorePointer(
                    ignoring: !incoming,
                    child: ExcludeSemantics(
                      excluding: !incoming,
                      child: Opacity(
                        opacity: opacity,
                        child: Transform.translate(
                          offset: Offset(0, incoming ? 8 * (1 - opacity) : 0),
                          child: content,
                        ),
                      ),
                    ),
                  );
                },
              );
            }
          : AnimatedSwitcher.defaultTransitionBuilder,
      child: Padding(
        key: ValueKey<int>(current),
        padding: const EdgeInsets.all(16),
        child: _tabBody(),
      ),
    );
    if (!warm || AppMotion.reduced(context)) return content;
    return AnimatedSize(
      duration: AppMotion.duration(context, const Duration(milliseconds: 200)),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: content,
    );
  }

  Widget _warmTabBar() => LayoutBuilder(
    builder: (context, constraints) => Stack(
      children: [
        Positioned.fill(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Container(height: 1, color: desktopColors(context).line),
          ),
        ),
        Row(
          children: [
            for (var index = 0; index < _tabs.length; index++)
              Expanded(
                child: Semantics(
                  selected: index == _tab,
                  button: true,
                  child: InkWell(
                    key: ValueKey<String>('detail-tab-$index'),
                    onTap: () => setState(() => _tab = index),
                    child: SizedBox(
                      height: 57,
                      child: Center(
                        child: Text(
                          _tabs[index],
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: index == _tab
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: index == _tab
                                ? desktopColors(context).orange
                                : desktopColors(context).secondaryText,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: AnimatedAlign(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 250),
              ),
              curve: Curves.easeInOutCubic,
              alignment: _tab == 0
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: SizedBox(
                width: constraints.maxWidth / _tabs.length,
                child: Center(
                  child: Container(
                    key: const ValueKey('detail-tab-indicator'),
                    width: 48,
                    height: 2,
                    color: desktopColors(context).orange,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _originalTabBar() => Row(
    children: [
      for (var index = 0; index < _tabs.length; index++)
        Expanded(
          child: InkWell(
            key: ValueKey<String>('detail-tab-$index'),
            onTap: () => setState(() => _tab = index),
            child: AnimatedContainer(
              duration: AppMotion.duration(context, AppMotion.exit),
              height: 57,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: index == _tab
                        ? desktopColors(context).orange
                        : desktopColors(context).line,
                    width: index == _tab ? 2 : 1,
                  ),
                ),
              ),
              child: Text(
                _tabs[index],
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: index == _tab ? FontWeight.w800 : FontWeight.w500,
                  color: index == _tab
                      ? desktopColors(context).text
                      : desktopColors(context).secondaryText,
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _tabBody() => switch (_tab) {
    0 => _introduction(),
    1 => _rules(),
    _ => SizedBox.shrink(),
  };

  Widget _relatedSection() => Container(
    key: ValueKey<String>('desktop-related-games-section'),
    margin: EdgeInsets.fromLTRB(14, 14, 14, 0),
    padding: EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: desktopColors(context).card,
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: desktopColors(context).line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '相关游戏',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        SizedBox(height: 14),
        _relatedGames(),
      ],
    ),
  );

  Widget _relatedGames() {
    final results = RelatedGameRecommender().recommend(
      source: game,
      catalog: ref.read(catalogSnapshotProvider),
    );
    if (results.isEmpty) {
      return SizedBox(height: 120, child: Center(child: Text('暂无其他游戏')));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900
            ? 3
            : constraints.maxWidth >= 560
            ? 2
            : 1;
        final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
        return HoverHorizontalScrollbar(
          enabled: true,
          keyPrefix: 'desktop-detail-related',
          builder: (scrollController) => SingleChildScrollView(
            controller: scrollController,
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final result in results)
                  Padding(
                    padding: EdgeInsets.only(
                      right: result == results.last ? 0 : 12,
                    ),
                    child: SizedBox(
                      width: width,
                      child: InkWell(
                        key: ValueKey<String>('related-game-${result.game.id}'),
                        onTap: () => widget.onOpenGame(result.game),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: desktopTone(
                              context,
                              Color(0xFFFFFCF9),
                              DesktopToneRole.card,
                            ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: desktopColors(context).line,
                            ),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: SizedBox(
                                  width: 62,
                                  height: 82,
                                  child: DesktopResolvedImage(
                                    assetPath: result.game.coverAssetPath,
                                    palette: ref.read(appPaletteProvider),
                                  ),
                                ),
                              ),
                              SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      result.game.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    SizedBox(height: 5),
                                    Text(
                                      _relatedReason(result.reason),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: desktopColors(
                                          context,
                                        ).secondaryText,
                                      ),
                                    ),
                                    SizedBox(height: 5),
                                    Text(
                                      result.game.score,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: desktopColors(context).orange,
                                        fontWeight: FontWeight.w700,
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
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _relatedReason(String reason) => switch (reason) {
    'players' => '适合相近人数',
    'difficulty' => '难度相近',
    'rating' => '按评分推荐',
    _ => '共同特色：$reason',
  };

  Widget _introduction() => LayoutBuilder(
    builder: (context, constraints) {
      final description = value(
        game.summary.trim().isNotEmpty ? game.summary : game.mentorPitch,
      );
      final copy = _IntroCopy(
        title: game.title,
        description: description,
        game: game,
      );
      final highlights = _Highlights(game: game);
      if (constraints.maxWidth < 760) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [copy, SizedBox(height: 14), highlights],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: copy),
          SizedBox(width: 14),
          Expanded(flex: 2, child: highlights),
        ],
      );
    },
  );

  Widget _rules() {
    final Set<String> suppressedLegacyFaqs =
        GameResource.suppressedLegacyFaqIds(game.resources);
    final GameResource? structuredFaq = game.resources
        .where(
          (resource) =>
              resource.expansionId == null &&
              resource.enabled &&
              resource.isAvailable &&
              !resource.isInOthersDirectory &&
              resource.isStructuredFaq &&
              resource.path.trim().isNotEmpty,
        )
        .firstOrNull;
    final available = game.resources
        .where(
          (resource) =>
              resource.expansionId == null &&
              resource.enabled &&
              resource.isAvailable &&
              !resource.isInOthersDirectory &&
              resource.isRenderableDocument &&
              !resource.isStructuredFaq &&
              !(resource.documentType == 'faq' &&
                  suppressedLegacyFaqs.contains(resource.id)),
        )
        .toList();
    final labels = available.isEmpty
        ? <String>['暂无可用规则资料']
        : available.map((resource) => resource.fileName).toList();
    final Widget rulesColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '规则资料',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            if (available.isNotEmpty) ...[
              SizedBox(width: 10),
              Text(
                '${available.length} 份',
                style: TextStyle(color: desktopColors(context).secondaryText),
              ),
            ],
          ],
        ),
        SizedBox(height: 12),
        if (game.expansions.isNotEmpty) GameExpansionDetails(game),
        for (final label in labels.take(5))
          Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  size: 17,
                  color: desktopColors(context).orange,
                ),
                SizedBox(width: 7),
                Expanded(child: Text(label)),
              ],
            ),
          ),
        SizedBox(height: 8),
        FilledButton.icon(
          onPressed: widget.onOpenRules,
          icon: Icon(Icons.menu_book_rounded),
          label: Text('打开规则资料'),
        ),
      ],
    );
    if (structuredFaq == null) {
      return rulesColumn;
    }
    final Widget faqCard = _DesktopFaqEntryCard(
      key: ValueKey<String>('desktop-detail-faq-card-${game.id}'),
      game: game,
      resource: structuredFaq,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 680) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [rulesColumn, SizedBox(height: 14), faqCard],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 7, child: rulesColumn),
            SizedBox(width: 16),
            Expanded(flex: 5, child: faqCard),
          ],
        );
      },
    );
  }
}

class _DesktopFaqEntryCard extends ConsumerStatefulWidget {
  const _DesktopFaqEntryCard({
    super.key,
    required this.game,
    required this.resource,
  });

  final GameInfo game;
  final GameResource resource;

  @override
  ConsumerState<_DesktopFaqEntryCard> createState() =>
      _DesktopFaqEntryCardState();
}

class _DesktopFaqEntryCardState extends ConsumerState<_DesktopFaqEntryCard> {
  bool _hovered = false;

  Future<void> _openFaq() async {
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final String remotePath = widget.resource.assetPathFor(widget.game.slug);
    if (remotePath.isEmpty) return;
    await DocumentViewerLauncher.open(
      context,
      document: ResolvedDocument(
        remotePath: remotePath,
        renderType: DocumentRenderType.faqJson,
        label: copy.desktopFaq,
        sha256: widget.resource.sha256,
      ),
      title: '${widget.game.title} · ${copy.desktopFaq}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final palette = AppPalette.of(context);
    final bool warm = palette.scheme == ColorSchemeOption.warmwoodStudy;
    final String remotePath = widget.resource.assetPathFor(widget.game.slug);
    final AsyncValue<StructuredFaqDocument> faqAsync = ref.watch(
      structuredFaqProvider((
        remotePath: remotePath,
        sha256: widget.resource.sha256,
      )),
    );
    final StructuredFaqDocument? document = faqAsync.asData?.value;

    final Color titleColor = warm ? const Color(0xFF2E1C13) : palette.textPrimary;
    final Color subtitleColor = warm
        ? const Color(0xFF9E5434)
        : palette.primary;
    final Color bodyColor = warm
        ? const Color(0xFF5C463A)
        : palette.textSecondary;
    final Color borderColor = warm
        ? const Color(0x3DFF6846)
        : palette.primary.withValues(alpha: 0.34);
    final Color accentStart = warm ? const Color(0xFFFF5B45) : palette.primary;
    final Color accentEnd = warm
        ? const Color(0xFFFF8E4F)
        : (Color.lerp(palette.primary, Colors.amberAccent, 0.25) ??
              palette.primary);
    final Duration duration = AppMotion.duration(
      context,
      const Duration(milliseconds: 220),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Semantics(
        button: true,
        label: copy.localized('进入官方规则答疑 FAQ 页面', 'Open official rules FAQ'),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey<String>('desktop-detail-faq-entry'),
            onTap: () => unawaited(_openFaq()),
            borderRadius: BorderRadius.circular(12),
            child: AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(
                0,
                _hovered && !AppMotion.reduced(context) ? -2 : 0,
                0,
              ),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _hovered
                      ? accentStart.withValues(alpha: 0.55)
                      : borderColor,
                ),
                color: warm ? null : palette.surfaceContainer,
                gradient: warm
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[Color(0xFFFFFAF4), Color(0xFFFFF1E2)],
                      )
                    : null,
                boxShadow: _hovered
                    ? <BoxShadow>[
                        BoxShadow(
                          color: accentStart.withValues(alpha: 0.14),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text.rich(
                        TextSpan(
                          text: 'FAQ',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            height: 1,
                            letterSpacing: -0.6,
                            color: titleColor,
                          ),
                          children: <InlineSpan>[
                            TextSpan(
                              text: '.',
                              style: TextStyle(color: accentStart),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          copy.localized('官方规则答疑', 'Official FAQ'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: subtitleColor,
                          ),
                        ),
                      ),
                      if (document != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: accentStart.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            copy.localized(
                              '${document.itemCount} 条',
                              '${document.itemCount}',
                            ),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: warm ? const Color(0xFFC74725) : accentStart,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: 32,
                    height: 2.5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      gradient: LinearGradient(
                        colors: <Color>[accentStart, accentEnd],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (document != null)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        for (int i = 0; i < document.items.take(2).length; i++)
                          Padding(
                            padding: EdgeInsets.only(bottom: i == 0 ? 6 : 0),
                            child: Text(
                              '${i + 1}. ${document.items[i].question}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: bodyColor,
                              ),
                            ),
                          ),
                      ],
                    )
                  else
                    Text(
                      faqAsync.isLoading
                          ? copy.localized(
                              '正在加载官方常见判例…',
                              'Loading official rulings...',
                            )
                          : copy.localized(
                              '查看整理后的官方常见规则判例与原网页出处',
                              'View official rules FAQ and source links',
                            ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: bodyColor,
                      ),
                    ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.only(top: 10),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: warm
                              ? const Color(0x24A76D48)
                              : palette.outline,
                        ),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            copy.localized(
                              '进入纯 FAQ 浏览页',
                              'Open FAQ reader',
                            ),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: warm
                                  ? const Color(0xFFD84B28)
                                  : accentStart,
                            ),
                          ),
                        ),
                        AnimatedContainer(
                          duration: duration,
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _hovered
                                ? null
                                : (warm
                                      ? Colors.white
                                      : palette.surface),
                            gradient: _hovered
                                ? LinearGradient(
                                    colors: <Color>[accentStart, accentEnd],
                                  )
                                : null,
                          ),
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            size: 15,
                            color: _hovered ? Colors.white : accentStart,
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
      ),
    );
  }
}

class _IntroCopy extends ConsumerWidget {
  const _IntroCopy({
    required this.title,
    required this.description,
    required this.game,
  });
  final String title;
  final String description;
  final GameInfo game;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appPaletteProvider);
    return Container(
      padding: EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: desktopTone(context, Color(0xFFFFFCF9), DesktopToneRole.card),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: desktopColors(context).line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 112,
              height: 150,
              child: DesktopResolvedImage(
                assetPath: game.coverAssetPath,
                palette: ref.read(appPaletteProvider),
              ),
            ),
          ),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$title · 游戏介绍',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
                SizedBox(height: 10),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.75,
                    color: desktopTone(
                      context,
                      Color(0xFF625851),
                      DesktopToneRole.secondary,
                    ),
                  ),
                ),
                SizedBox(height: 12),
                Text(
                  '设计师：${game.designers.isEmpty ? '-' : game.designers.join('、')}',
                  style: TextStyle(
                    fontSize: 11,
                    color: desktopColors(context).secondaryText,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '发行：${game.publishers.isEmpty ? '-' : game.publishers.join('、')}',
                  style: TextStyle(
                    fontSize: 11,
                    color: desktopColors(context).secondaryText,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Highlights extends StatelessWidget {
  const _Highlights({required this.game});
  final GameInfo game;
  @override
  Widget build(BuildContext context) {
    final data = <(IconData, String, String)>[
      (
        Icons.casino_outlined,
        '回合流程',
        game.roundFlow.isEmpty ? '-' : game.roundFlow.first,
      ),
      (
        Icons.psychology_alt_outlined,
        '学习难度',
        desktopContentValue(game.learningDifficulty),
      ),
      (
        Icons.translate_rounded,
        '语言需求',
        desktopContentValue(game.languageRequirement),
      ),
      (
        Icons.workspace_premium_outlined,
        '版本',
        game.editionLabel?.trim().isNotEmpty == true ? game.editionLabel! : '-',
      ),
    ];
    return Container(
      padding: EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: desktopTone(context, Color(0xFFF9F5EF), DesktopToneRole.soft),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '游戏亮点',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          SizedBox(height: 10),
          GridView.count(
            shrinkWrap: true,
            physics: NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.25,
            children: [
              for (final item in data)
                Container(
                  padding: EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: desktopColors(context).line),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        item.$1,
                        size: 19,
                        color: desktopColors(context).orange,
                      ),
                      SizedBox(width: 7),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.$2,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              item.$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9,
                                color: desktopColors(context).secondaryText,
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
        ],
      ),
    );
  }
}

class _HeroMetric extends StatelessWidget {
  const _HeroMetric(
    this.icon,
    this.value,
    this.label, {
    super.key,
    required this.width,
    required this.compact,
    this.leadingPadding = false,
    this.showDivider = true,
  });
  final IconData icon;
  final String value;
  final String label;
  final double width;
  final bool compact;
  final bool leadingPadding;
  final bool showDivider;
  @override
  Widget build(BuildContext context) {
    final metrics = DesktopMetricsScope.of(context);
    return Container(
      width: width,
      padding: EdgeInsets.only(
        left: leadingPadding ? metrics.px(12) : 0,
        right: showDivider ? metrics.px(12) : 0,
      ),
      decoration: showDivider
          ? const BoxDecoration(
              border: Border(right: BorderSide(color: Color(0x55FFFFFF))),
            )
          : null,
      child: Row(
        children: [
          Icon(icon, size: metrics.px(compact ? 20 : 24), color: Colors.white),
          SizedBox(width: metrics.px(10)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  maxLines: 2,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: metrics.font(compact ? 14 : 16),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    color: Color(0xFFD7CBC3),
                    fontSize: metrics.font(compact ? 10 : 11),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroTag extends StatelessWidget {
  const _HeroTag(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: 13, vertical: 6),
    decoration: BoxDecoration(
      color: Color(0x553D2C24),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Color(0x66FFFFFF)),
    ),
    child: Text(label, style: TextStyle(color: Colors.white, fontSize: 10)),
  );
}

class _HeroButton extends StatefulWidget {
  const _HeroButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.light = false,
    this.width,
    this.busy = false,
    this.pendingLabel,
    this.compact = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool busy;
  final String? pendingLabel;
  final bool light;
  final double? width;
  final bool compact;
  @override
  State<_HeroButton> createState() => _HeroButtonState();
}

class _HeroButtonState extends State<_HeroButton> {
  bool hover = false;
  @override
  Widget build(BuildContext context) {
    final metrics = DesktopMetricsScope.of(context);
    final heart =
        widget.icon == Icons.favorite_rounded ||
        widget.icon == Icons.favorite_border_rounded;
    final color = widget.light ? Color(0xFF59463B) : Colors.white;
    return MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(11),
        child: AnimatedContainer(
          duration: AppMotion.duration(context),
          curve: AppMotion.curve,
          transform: Matrix4.translationValues(
            0,
            hover && !AppMotion.reduced(context) && !widget.busy ? -2 : 0,
            0,
          ),
          constraints: BoxConstraints(minWidth: metrics.px(widget.width ?? 0)),
          height: metrics.px(widget.compact ? 48 : 56),
          padding: EdgeInsets.symmetric(horizontal: metrics.px(20)),
          decoration: BoxDecoration(
            color: widget.light
                ? (Color(0xEFFCF7F3))
                : desktopColors(context).orange,
            borderRadius: BorderRadius.circular(metrics.radius(12)),
            boxShadow: hover
                ? [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 10,
                      offset: Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Opacity(
                    opacity: widget.busy && !heart ? 0 : 1,
                    child: heart
                        ? FavoriteFeedbackIcon(
                            selected: widget.icon == Icons.favorite_rounded,
                            color: color,
                            size: metrics.px(24),
                          )
                        : Icon(widget.icon, color: color, size: metrics.px(24)),
                  ),
                  if (widget.busy && !heart)
                    SizedBox(
                      width: metrics.px(24),
                      height: metrics.px(24),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    ),
                ],
              ),
              SizedBox(width: metrics.px(10)),
              Text(
                widget.busy && !heart
                    ? widget.pendingLabel ?? widget.label
                    : widget.label,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w800,
                  fontSize: metrics.font(widget.compact ? 14 : 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.showTooltip = true,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool showTooltip;
  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      onPressed: onTap,
      style: IconButton.styleFrom(
        backgroundColor: Color(0x9953443B),
        foregroundColor: Colors.white,
      ),
      icon: Icon(icon),
    );
    return showTooltip
        ? Tooltip(message: tooltip, child: button)
        : Semantics(label: tooltip, button: true, child: button);
  }
}
