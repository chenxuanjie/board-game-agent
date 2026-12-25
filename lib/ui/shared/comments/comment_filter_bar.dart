import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../features/community/models/game_comment.dart';

/// TapTap style soft-filled filter & sort pills aligned 1:1 with the v3 HTML preview
/// (no harsh heavy outlines).
class CommentFilterBar extends StatelessWidget {
  const CommentFilterBar({
    super.key,
    required this.query,
    required this.totalCount,
    required this.loading,
    required this.onQueryChanged,
    required this.onRefresh,
  });

  final CommentQuery query;
  final int totalCount;
  final bool loading;
  final ValueChanged<CommentQuery> onQueryChanged;
  final VoidCallback onRefresh;

  bool _isHotSelected() =>
      query.sort == CommentSort.hot &&
      query.filter == CommentFilter.all &&
      !query.hasRatingBucket;

  bool _isLatestSelected() =>
      query.sort == CommentSort.latest &&
      query.filter == CommentFilter.all &&
      !query.hasRatingBucket;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: palette.outline.withValues(alpha: 0.32)),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              _FilterPill(
                key: const ValueKey('comment-filter-hot'),
                label: '热门',
                selected: _isHotSelected(),
                onTap: () => onQueryChanged(
                  const CommentQuery(
                    sort: CommentSort.hot,
                    filter: CommentFilter.all,
                  ),
                ),
              ),
              _FilterPill(
                key: const ValueKey('comment-filter-latest'),
                label: '最新',
                selected: _isLatestSelected(),
                onTap: () => onQueryChanged(
                  const CommentQuery(
                    sort: CommentSort.latest,
                    filter: CommentFilter.all,
                  ),
                ),
              ),
              _FilterPill(
                key: const ValueKey('comment-filter-photos'),
                label: '只看带图',
                icon: Icons.photo_library_outlined,
                selected: query.filter == CommentFilter.photos,
                onTap: () => onQueryChanged(
                  query.filter == CommentFilter.photos
                      ? query.copyWith(filter: CommentFilter.all)
                      : query.copyWith(
                          filter: CommentFilter.photos,
                          clearRatingBucket: true,
                        ),
                ),
              ),
              _FilterPill(
                key: const ValueKey('comment-filter-high'),
                label: '高分 8+',
                selected: query.filter == CommentFilter.high,
                onTap: () => onQueryChanged(
                  query.filter == CommentFilter.high
                      ? query.copyWith(filter: CommentFilter.all)
                      : query.copyWith(
                          filter: CommentFilter.high,
                          clearRatingBucket: true,
                        ),
                ),
              ),
              _FilterPill(
                key: const ValueKey('comment-filter-low'),
                label: '冷静吐槽',
                selected: query.filter == CommentFilter.low,
                onTap: () => onQueryChanged(
                  query.filter == CommentFilter.low
                      ? query.copyWith(filter: CommentFilter.all)
                      : query.copyWith(
                          filter: CommentFilter.low,
                          clearRatingBucket: true,
                        ),
                ),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '评论 $totalCount',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                tooltip: loading ? '正在刷新评论' : '刷新评论',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: loading ? null : onRefresh,
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 17.5,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? palette.primaryContainer : palette.surfaceContainer,
        shape: const StadiumBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          hoverColor: palette.secondary.withValues(alpha: 0.08),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      size: 13.5,
                      color: selected ? palette.primary : palette.textSecondary,
                    ),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? palette.primary : palette.textSecondary,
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
