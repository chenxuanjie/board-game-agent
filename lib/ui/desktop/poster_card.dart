import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../core/theme/app_motion.dart';

import '../../features/games/models/game_info.dart';
import '../../features/games/models/game_metadata_text.dart';
import '../../app/state/app_controller.dart';
import '../../core/theme/app_palette.dart';
import 'desktop_resolved_image.dart';

class DesktopLibraryPosterCard extends StatefulWidget {
  const DesktopLibraryPosterCard({
    super.key,
    required this.controller,
    required this.game,
    required this.onTap,
  });

  final AppController controller;
  final GameInfo game;
  final VoidCallback onTap;

  @override
  State<DesktopLibraryPosterCard> createState() => _DesktopPosterCardState();
}

class _DesktopPosterCardState extends State<DesktopLibraryPosterCard> {
  static const double _previewWidth = 290;
  static const double _previewGap = 14;
  static const double _previewViewportMargin = 16;

  final GlobalKey _posterKey = GlobalKey();
  OverlayEntry? _previewEntry;
  ScrollPosition? _scrollPosition;
  bool _hovered = false;
  bool _focused = false;
  bool _previewOnLeft = false;

  bool get _highlighted => _hovered || _focused;

  @override
  void dispose() {
    _removePreview();
    super.dispose();
  }

  void _handlePointerEnter() {
    if (!_hovered) setState(() => _hovered = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _hovered) _showPreview();
    });
  }

  void _handlePointerExit() {
    if (_hovered) setState(() => _hovered = false);
    _removePreview();
  }

  void _handleAncestorScroll() {
    if (_previewEntry != null) {
      if (_hovered && mounted) setState(() => _hovered = false);
      _removePreview();
    }
  }

  void _attachScrollListener() {
    final ScrollPosition? position = Scrollable.maybeOf(context)?.position;
    if (_scrollPosition == position) return;
    _detachScrollListener();
    _scrollPosition = position;
    _scrollPosition?.addListener(_handleAncestorScroll);
  }

  void _detachScrollListener() {
    _scrollPosition?.removeListener(_handleAncestorScroll);
    _scrollPosition = null;
  }

  void _showPreview() {
    if (_previewEntry != null) {
      _previewEntry!.markNeedsBuild();
      return;
    }

    final OverlayState overlay = Overlay.of(context);
    final RenderObject? overlayObject = overlay.context.findRenderObject();
    final RenderObject? posterObject =
        _posterKey.currentContext?.findRenderObject() ??
        context.findRenderObject();
    if (overlayObject is! RenderBox ||
        !overlayObject.hasSize ||
        posterObject is! RenderBox ||
        !posterObject.hasSize) {
      return;
    }

    final Offset posterOrigin = posterObject.localToGlobal(
      Offset.zero,
      ancestor: overlayObject,
    );
    final Rect posterRect = posterOrigin & posterObject.size;
    final Size overlaySize = overlayObject.size;

    _previewOnLeft =
        posterRect.right + _previewGap + _previewWidth >
        overlaySize.width - _previewViewportMargin;

    _attachScrollListener();
    _previewEntry = OverlayEntry(
      builder: (BuildContext overlayContext) {
        return Positioned.fill(
          child: IgnorePointer(
            child: CustomSingleChildLayout(
              delegate: _ViewportClampedPreviewDelegate(
                anchorRect: posterRect,
                width: _previewWidth,
                gap: _previewGap,
                margin: _previewViewportMargin,
                preferLeft: _previewOnLeft,
              ),
              child: Material(
                type: MaterialType.transparency,
                child: _DesktopGameHoverPreview(
                  controller: widget.controller,
                  game: widget.game,
                  enterFromRight: _previewOnLeft,
                ),
              ),
            ),
          ),
        );
      },
    );
    overlay.insert(_previewEntry!);
  }

  void _removePreview() {
    _detachScrollListener();
    _previewEntry?.remove();
    _previewEntry = null;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final GameInfo game = widget.game;
    final Color accent = Color(game.cardAccent);
    return Semantics(
      button: true,
      label:
          '${game.title}，${GameMetadataText.players(game.playerCount)}，${game.complexity}',
      child: InkWell(
        onTap: () {
          _removePreview();
          widget.onTap();
        },
        borderRadius: BorderRadius.circular(11),
        onFocusChange: (value) => setState(() => _focused = value),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            MouseRegion(
              key: _posterKey,
              cursor: SystemMouseCursors.click,
              onEnter: (_) => _handlePointerEnter(),
              onExit: (_) => _handlePointerExit(),
              child: AspectRatio(
                aspectRatio: 1 / 1.49,
                child: AnimatedContainer(
                  key: ValueKey<String>('desktop-poster-${game.id}'),
                  duration: AppMotion.duration(context),
                  curve: AppMotion.curve,
                  transformAlignment: Alignment.topCenter,
                  transform: Matrix4.translationValues(
                    0,
                    _hovered && !AppMotion.reduced(context) ? -2 : 0,
                    0,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[
                        accent.withValues(alpha: 0.9),
                        Color.lerp(accent, palette.pageBackground, 0.72) ??
                            palette.pageBackground,
                      ],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: _highlighted
                          ? palette.primary
                          : palette.outline.withValues(alpha: 0.7),
                      width: 1,
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: _hovered
                            ? palette.shadow.withValues(alpha: 0.2)
                            : palette.shadow.withValues(alpha: 0.12),
                        blurRadius: _hovered ? 14 : 8,
                        offset: Offset(0, _hovered ? 5 : 3),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        DesktopResolvedImage(
                          controller: widget.controller,
                          assetPath: game.coverAssetPath,
                          palette: palette,
                          fit: BoxFit.cover,
                          placeholderBuilder: (BuildContext context) =>
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: <Color>[
                                      accent.withValues(alpha: 0.9),
                                      Color.lerp(
                                            accent,
                                            palette.pageBackground,
                                            0.72,
                                          ) ??
                                          palette.pageBackground,
                                    ],
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                  ),
                                ),
                                child: Center(
                                  child: Icon(
                                    _posterIcon(game),
                                    size: 78,
                                    color: accent,
                                  ),
                                ),
                              ),
                        ),
                        const IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: <Color>[
                                  Color(0x0FFFFFFF),
                                  Colors.transparent,
                                  Color(0x10000000),
                                ],
                                stops: <double>[0, 0.72, 1.0],
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                game.title,
                key: ValueKey<String>('desktop-poster-title-${game.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _posterIcon(GameInfo game) {
    final String value = '${game.categoryLine} ${game.title}'.toLowerCase();
    if (value.contains('城市') || value.contains('建筑')) {
      return Icons.location_city_rounded;
    }
    if (value.contains('卡') || value.contains('牌')) {
      return Icons.style_rounded;
    }
    if (value.contains('骰')) return Icons.casino_rounded;
    return Icons.extension_rounded;
  }
}

class _ViewportClampedPreviewDelegate extends SingleChildLayoutDelegate {
  const _ViewportClampedPreviewDelegate({
    required this.anchorRect,
    required this.width,
    required this.gap,
    required this.margin,
    required this.preferLeft,
  });

  final Rect anchorRect;
  final double width;
  final double gap;
  final double margin;
  final bool preferLeft;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: math.max(0, constraints.maxHeight - margin * 2),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final double preferredLeft = preferLeft
        ? anchorRect.left - gap - childSize.width
        : anchorRect.right + gap;
    final double maxLeft = math.max(
      margin,
      size.width - childSize.width - margin,
    );
    final double left = preferredLeft.clamp(margin, maxLeft).toDouble();

    final double maxTop = math.max(
      margin,
      size.height - childSize.height - margin,
    );
    final double top = anchorRect.top.clamp(margin, maxTop).toDouble();
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _ViewportClampedPreviewDelegate oldDelegate) =>
      anchorRect != oldDelegate.anchorRect ||
      width != oldDelegate.width ||
      gap != oldDelegate.gap ||
      margin != oldDelegate.margin ||
      preferLeft != oldDelegate.preferLeft;
}

class _DesktopGameHoverPreview extends StatelessWidget {
  const _DesktopGameHoverPreview({
    required this.controller,
    required this.game,
    required this.enterFromRight,
  });

  final AppController controller;
  final GameInfo game;
  final bool enterFromRight;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final Color accent = Color(game.cardAccent);
    final bool isLight =
        ThemeData.estimateBrightnessForColor(palette.surface) ==
        Brightness.light;
    final Color surfaceTop = Color.lerp(
      palette.surface,
      accent,
      isLight ? 0.13 : 0.16,
    )!;
    final Color surfaceBottom = Color.lerp(
      palette.surface,
      accent,
      isLight ? 0.06 : 0.08,
    )!;
    final Color borderColor = Color.lerp(
      palette.outline,
      accent,
      isLight ? 0.24 : 0.20,
    )!.withValues(alpha: isLight ? 0.78 : 0.85);
    final Color dividerColor = Color.lerp(
      palette.outline,
      accent,
      0.22,
    )!.withValues(alpha: 0.42);
    final String bannerPath = game.bannerAssetPath.trim().isNotEmpty
        ? game.bannerAssetPath
        : game.coverAssetPath;
    final String title = _previewTitle(game);
    final String playTime = GameMetadataText.playTime(game.playTime);
    final String complexity = game.complexity.trim().isNotEmpty
        ? game.complexity
        : (game.learningDifficulty.trim().isNotEmpty
              ? game.learningDifficulty
              : '—');

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: AppMotion.duration(context, AppMotion.menu),
      curve: AppMotion.curve,
      builder: (BuildContext context, double value, Widget? child) {
        final double dx = (enterFromRight ? 6 : -6) * (1 - value);
        return Opacity(
          opacity: value,
          child: Transform.translate(offset: Offset(dx, 0), child: child),
        );
      },
      child: SizedBox(
        key: ValueKey<String>('desktop-game-hover-preview-${game.id}'),
        width: _DesktopPosterCardState._previewWidth,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[surfaceTop, surfaceTop, surfaceBottom],
              stops: const <double>[0.0, 0.50, 1.0],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.shadow.withValues(alpha: 0.18),
                blurRadius: 30,
                offset: const Offset(0, 14),
              ),
              BoxShadow(
                color: palette.shadow.withValues(alpha: 0.06),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Stack(
                children: <Widget>[
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 146,
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: <Color>[
                                accent.withValues(alpha: 0.72),
                                surfaceTop,
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                        ),
                        DesktopResolvedImage(
                          controller: controller,
                          assetPath: bannerPath,
                          palette: palette,
                          fit: BoxFit.cover,
                          alignment: const Alignment(0, -0.2),
                          placeholderBuilder: (_) => const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                  // Paint an opaque-ended multi-stop scrim extending past the
                  // image box so fractional display scales (e.g. 125% / 150% DPI)
                  // can never leak a 1px image edge like ShaderMask saveLayer.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 152,
                    child: DecoratedBox(
                      key: ValueKey<String>(
                        'desktop-game-hover-fade-${game.id}',
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[
                            surfaceTop.withValues(alpha: 0.0),
                            surfaceTop.withValues(alpha: 0.0),
                            surfaceTop.withValues(alpha: 0.16),
                            surfaceTop.withValues(alpha: 0.46),
                            surfaceTop.withValues(alpha: 0.76),
                            surfaceTop.withValues(alpha: 0.93),
                            surfaceTop.withValues(alpha: 0.99),
                            surfaceTop,
                            surfaceTop,
                          ],
                          stops: const <double>[
                            0.0,
                            0.23,
                            0.37,
                            0.50,
                            0.63,
                            0.75,
                            0.84,
                            0.90,
                            1.0,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 126, 18, 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Divider(height: 1, thickness: 0.8, color: dividerColor),
                        const SizedBox(height: 14),
                        Text(
                          '游玩时长',
                          style: TextStyle(
                            color: palette.textSecondary,
                            fontSize: 10.5,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          playTime,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: _DesktopGameHoverStat(
                                accent: accent,
                                label: '适合人数',
                                value: GameMetadataText.players(
                                  game.playerCount,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _DesktopGameHoverStat(
                                accent: accent,
                                label: '策略重度',
                                value: complexity,
                              ),
                            ),
                          ],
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

  static String _previewTitle(GameInfo game) {
    final String title = game.title.trim();
    final String edition = game.editionLabel?.trim() ?? '';
    if (edition.isEmpty || title.contains(edition)) return '《$title》';
    return '《$title：$edition》';
  }
}

class _DesktopGameHoverStat extends StatelessWidget {
  const _DesktopGameHoverStat({
    required this.accent,
    required this.label,
    required this.value,
  });

  final Color accent;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final bool isLight =
        ThemeData.estimateBrightnessForColor(palette.surface) ==
        Brightness.light;
    final Color tileColor = Color.lerp(
      palette.surfaceContainer,
      accent,
      isLight ? 0.12 : 0.14,
    )!.withValues(alpha: isLight ? 0.72 : 0.82);
    final Color tileBorder = Color.lerp(
      palette.outline,
      accent,
      0.24,
    )!.withValues(alpha: 0.42);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: tileColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tileBorder, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 10,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}
