import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/community_media_service.dart';
import 'community_photo_lightbox.dart';

typedef CommunityThumbBuilder =
    Widget Function(BuildContext context, CommentMedia media);

/// Adaptive 1–9 photo grid for comments, nested replies, and future chat rooms.
/// Feed thumbnails always load the 480px WebP `thumbUrl`; tapping opens the
/// full-resolution lightbox on demand.
class CommunityMediaGrid extends StatelessWidget {
  const CommunityMediaGrid({
    super.key,
    required this.media,
    required this.mediaService,
    this.compact = false,
    this.accessToken,
    this.thumbBuilder,
    this.lightboxImageBuilder,
    this.onTapPhoto,
  });

  final List<CommentMedia> media;
  final CommunityMediaService mediaService;
  final bool compact;
  final String? accessToken;
  final CommunityThumbBuilder? thumbBuilder;
  final CommunityLightboxImageBuilder? lightboxImageBuilder;
  final void Function(int index)? onTapPhoto;

  void _open(BuildContext context, int index) {
    if (onTapPhoto != null) {
      onTapPhoto!(index);
      return;
    }
    showCommunityPhotoLightbox(
      context,
      media: media,
      mediaService: mediaService,
      initialIndex: index,
      accessToken: accessToken,
      imageBuilder: lightboxImageBuilder,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (media.isEmpty) return const SizedBox.shrink();
    final radius = compact ? 8.0 : 12.0;

    if (media.length == 1) {
      final item = media.first;
      final ratio = (item.width / item.height).clamp(0.7, 1.75);
      final maxW = compact ? 156.0 : 248.0;
      final maxH = compact ? 116.0 : 176.0;
      final width = ratio >= 1 ? maxW : (maxH * ratio).clamp(88.0, maxW);
      final height = ratio >= 1 ? (maxW / ratio).clamp(88.0, maxH) : maxH;
      return SizedBox(
        key: const ValueKey('community-media-grid-single'),
        width: width,
        height: height,
        child: _tile(context, item, 0, radius),
      );
    }

    // 2 or 4 photos -> 2 columns; 3 or 5..9 photos -> 3x3 grid.
    final columns = (media.length == 2 || media.length == 4) ? 2 : 3;
    final maxWidth = compact
        ? (columns == 2 ? 184.0 : 256.0)
        : (columns == 2 ? 252.0 : 354.0);

    return ConstrainedBox(
      key: ValueKey('community-media-grid-$columns-col'),
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: media.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          childAspectRatio: 1,
        ),
        itemBuilder: (context, index) =>
            _tile(context, media[index], index, radius),
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    CommentMedia item,
    int index,
    double radius,
  ) {
    final palette = AppPalette.of(context);
    final reduced = AppMotion.reduced(context);
    return Semantics(
      button: true,
      label: '第 ${index + 1} 张图片，共 ${media.length} 张，点击查看大图',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('community-media-tile-${item.id}'),
          onTap: () => _open(context, index),
          child: Container(
            decoration: BoxDecoration(
              color: palette.surfaceContainer,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: palette.outline.withValues(alpha: 0.4)),
            ),
            clipBehavior: Clip.antiAlias,
            child:
                thumbBuilder?.call(context, item) ??
                Image.network(
                  mediaService.resolveMediaUri(item.thumbUrl).toString(),
                  headers: mediaService.imageHeaders(accessToken: accessToken),
                  fit: BoxFit.cover,
                  frameBuilder: (context, child, frame, wasSync) {
                    if (wasSync || reduced) return child;
                    return AnimatedOpacity(
                      opacity: frame == null ? 0 : 1,
                      duration: AppMotion.content,
                      curve: AppMotion.curve,
                      child: child,
                    );
                  },
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      size: compact ? 18 : 24,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
  }
}
