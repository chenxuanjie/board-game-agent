import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../features/community/models/game_comment.dart';
import 'comment_action_feedback.dart';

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
                key: const ValueKey('comment-refresh-button'),
                tooltip: loading ? '正在刷新评论' : '刷新评论',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: loading ? null : onRefresh,
                icon: CommentRotatingRefreshIcon(
                  loading: loading,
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
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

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
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? palette.primary : palette.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
