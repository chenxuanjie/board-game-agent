import 'package:easy_image_viewer/easy_image_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_motion.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/community_media_service.dart';

typedef CommunityLightboxImageBuilder =
    Widget Function(BuildContext context, CommentMedia media);

/// Opens a full-screen zoomable multi-photo gallery powered by `easy_image_viewer`.
/// Full-resolution images are fetched on demand only when the lightbox opens.
Future<void> showCommunityPhotoLightbox(
  BuildContext context, {
  required List<CommentMedia> media,
  required CommunityMediaService mediaService,
  int initialIndex = 0,
  String? accessToken,
  CommunityLightboxImageBuilder? imageBuilder,
}) {
  if (media.isEmpty) return Future.value();
  final safeIndex = initialIndex.clamp(0, media.length - 1);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭大图预览',
    barrierColor: Colors.black.withValues(alpha: 0.92),
    transitionDuration: AppMotion.duration(context, AppMotion.content),
    pageBuilder: (dialogContext, _, _) => _CommunityPhotoLightboxDialog(
      media: media,
      mediaService: mediaService,
      initialIndex: safeIndex,
      accessToken: accessToken,
      imageBuilder: imageBuilder,
    ),
    transitionBuilder: (context, animation, _, child) {
      if (AppMotion.reduced(context)) return child;
      return FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(
            begin: 0.96,
            end: 1.0,
          ).animate(CurvedAnimation(parent: animation, curve: AppMotion.curve)),
          child: child,
        ),
      );
    },
  );
}

class _CommunityEasyImageProvider extends EasyImageProvider {
  _CommunityEasyImageProvider({
    required this.media,
    required this.mediaService,
    required this.initialIndex,
    this.accessToken,
    this.customWidgetBuilder,
  });

  final List<CommentMedia> media;
  final CommunityMediaService mediaService;
  @override
  final int initialIndex;
  final String? accessToken;
  final CommunityLightboxImageBuilder? customWidgetBuilder;

  @override
  int get imageCount => media.length;

  @override
  ImageProvider<Object> imageBuilder(BuildContext context, int index) {
    final item = media[index];
    return NetworkImage(
      mediaService.resolveMediaUri(item.fullUrl).toString(),
      headers: mediaService.imageHeaders(accessToken: accessToken),
    );
  }

  @override
  Widget imageWidgetBuilder(BuildContext context, int index) {
    final item = media[index];
    if (customWidgetBuilder != null) {
      return Center(child: customWidgetBuilder!(context, item));
    }
    return Center(
      child: Image.network(
        mediaService.resolveMediaUri(item.fullUrl).toString(),
        headers: mediaService.imageHeaders(accessToken: accessToken),
        fit: BoxFit.contain,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          final expected = progress.expectedTotalBytes;
          final value = expected != null && expected > 0
              ? progress.cumulativeBytesLoaded / expected
              : null;
          return Center(
            child: CircularProgressIndicator(
              value: value,
              color: Colors.white70,
            ),
          );
        },
        errorBuilder: (_, _, _) => const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.broken_image_outlined,
                color: Colors.white60,
                size: 40,
              ),
              SizedBox(height: 8),
              Text('原图加载失败', style: TextStyle(color: Colors.white70)),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommunityPhotoLightboxDialog extends StatefulWidget {
  const _CommunityPhotoLightboxDialog({
    required this.media,
    required this.mediaService,
    required this.initialIndex,
    this.accessToken,
    this.imageBuilder,
  });

  final List<CommentMedia> media;
  final CommunityMediaService mediaService;
  final int initialIndex;
  final String? accessToken;
  final CommunityLightboxImageBuilder? imageBuilder;

  @override
  State<_CommunityPhotoLightboxDialog> createState() =>
      _CommunityPhotoLightboxDialogState();
}

class _CommunityPhotoLightboxDialogState
    extends State<_CommunityPhotoLightboxDialog> {
  late final PageController _pageController = PageController(
    initialPage: widget.initialIndex,
  );
  late final _CommunityEasyImageProvider _provider =
      _CommunityEasyImageProvider(
        media: widget.media,
        mediaService: widget.mediaService,
        initialIndex: widget.initialIndex,
        accessToken: widget.accessToken,
        customWidgetBuilder: widget.imageBuilder,
      );
  late int _currentIndex = widget.initialIndex;
  double _currentScale = 1.0;

  @override
  void initState() {
    super.initState();
    _pageController.addListener(_handlePage);
  }

  void _handlePage() {
    final page = _pageController.page?.round();
    if (page != null && page != _currentIndex && mounted) {
      setState(() => _currentIndex = page.clamp(0, widget.media.length - 1));
    }
  }

  void _step(int delta) {
    final next = (_currentIndex + delta).clamp(0, widget.media.length - 1);
    if (next == _currentIndex) return;
    if (AppMotion.reduced(context)) {
      _pageController.jumpToPage(next);
    } else {
      _pageController.animateToPage(
        next,
        duration: AppMotion.content,
        curve: AppMotion.curve,
      );
    }
  }

  @override
  void dispose() {
    _pageController.removeListener(_handlePage);
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.media.length;
    final canPrev = _currentIndex > 0;
    final canNext = _currentIndex < count - 1;
    return Material(
      key: const ValueKey('community-photo-lightbox'),
      color: Colors.transparent,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _step(-1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _step(1);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: SafeArea(
          child: Dismissible(
            key: const ValueKey('community-lightbox-dismiss'),
            direction: _currentScale <= 1.01
                ? DismissDirection.down
                : DismissDirection.none,
            onDismissed: (_) => Navigator.of(context).pop(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                EasyImageViewPager(
                  easyImageProvider: _provider,
                  pageController: _pageController,
                  doubleTapZoomable: true,
                  onScaleChanged: (scale) {
                    if (mounted) setState(() => _currentScale = scale);
                  },
                ),
                Positioned(
                  top: 8,
                  left: 16,
                  right: 12,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${_currentIndex + 1} / $count',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        key: const ValueKey('community-lightbox-close'),
                        tooltip: '关闭大图',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black54,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                if (count > 1) ...[
                  Positioned(
                    left: 12,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IconButton(
                        tooltip: '上一张',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black45,
                          foregroundColor: Colors.white,
                          disabledForegroundColor: Colors.white24,
                        ),
                        onPressed: canPrev ? () => _step(-1) : null,
                        icon: const Icon(Icons.chevron_left_rounded, size: 28),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 12,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IconButton(
                        tooltip: '下一张',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black45,
                          foregroundColor: Colors.white,
                          disabledForegroundColor: Colors.white24,
                        ),
                        onPressed: canNext ? () => _step(1) : null,
                        icon: const Icon(Icons.chevron_right_rounded, size: 28),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
