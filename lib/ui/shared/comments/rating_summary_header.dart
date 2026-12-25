import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/community/models/game_comment.dart';

/// Apple App Store style rating overview with interactive 5-bucket percentage distribution bars,
/// aligned 1:1 with the v3 HTML preview.
class RatingSummaryHeader extends StatelessWidget {
  const RatingSummaryHeader({
    super.key,
    required this.ratings,
    this.selectedMin,
    this.selectedMax,
    this.onSelectBucket,
    this.onClearBucket,
  });

  final CommentRatingSummary ratings;
  final int? selectedMin;
  final int? selectedMax;
  final void Function(int minScore, int maxScore)? onSelectBucket;
  final VoidCallback? onClearBucket;

  static const _buckets = <(int, int, String)>[
    (9, 10, '9–10 分'),
    (7, 8, '7–8 分'),
    (5, 6, '5–6 分'),
    (3, 4, '3–4 分'),
    (1, 2, '1–2 分'),
  ];

  bool _isSelected(int minScore, int maxScore) =>
      selectedMin == minScore && selectedMax == maxScore;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final avg = ratings.average;
    final hasBucket = selectedMin != null || selectedMax != null;

    Widget scoreSummary(bool stacked) {
      final scoreText = avg == null ? '—' : avg.toStringAsFixed(1);
      final filledStars = avg == null ? 0 : (avg / 2).round().clamp(0, 5);
      final stars = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 5; i++)
            Icon(
              i < filledStars ? Icons.star_rounded : Icons.star_outline_rounded,
              size: 16,
              color: avg == null ? palette.outline : palette.primary,
            ),
        ],
      );
      if (stacked) {
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 12,
          runSpacing: 8,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '桌友综合评分',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        scoreText,
                        key: const ValueKey('rating-summary-average'),
                        style: TextStyle(
                          fontSize: 40,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                          color: palette.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '/ 10',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                stars,
                const SizedBox(height: 4),
                Text(
                  ratings.count == 0 ? '暂无评分' : '${ratings.count} 位桌友评分',
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              ],
            ),
          ],
        );
      }
      return SizedBox(
        width: 148,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '桌友综合评分',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    scoreText,
                    key: const ValueKey('rating-summary-average'),
                    style: TextStyle(
                      fontSize: 38,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      color: palette.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '/ 10',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            stars,
            const SizedBox(height: 3),
            Text(
              ratings.count == 0 ? '暂无评分' : '${ratings.count} 位桌友评分',
              style: TextStyle(fontSize: 11.5, color: palette.textSecondary),
            ),
          ],
        ),
      );
    }

    Widget bars() {
      return Column(
        children: [
          for (final (minScore, maxScore, label) in _buckets)
            _RatingBarRow(
              label: label,
              count: ratings.bucketCount(minScore, maxScore),
              total: ratings.count,
              selected: _isSelected(minScore, maxScore),
              onTap: onSelectBucket == null
                  ? null
                  : () => onSelectBucket!(minScore, maxScore),
            ),
        ],
      );
    }

    return Container(
      key: const ValueKey('rating-summary-header'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: palette.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked =
              constraints.maxWidth < 460 ||
              MediaQuery.textScalerOf(context).scale(14) > 20;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (stacked) ...[
                scoreSummary(true),
                const SizedBox(height: 12),
                bars(),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    scoreSummary(false),
                    const SizedBox(width: 20),
                    Expanded(child: bars()),
                  ],
                ),
              if (hasBucket) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Divider(
                    height: 1,
                    color: palette.outline.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      '当前仅看评分在 ${selectedMin ?? 1}–${selectedMax ?? 10} 分的评价',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: palette.primary,
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('rating-bucket-clear'),
                      onPressed: onClearBucket,
                      style: TextButton.styleFrom(
                        foregroundColor: palette.textSecondary,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(48, 30),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '清除分数段筛选',
                        style: TextStyle(
                          fontSize: 12,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _RatingBarRow extends StatelessWidget {
  const _RatingBarRow({
    required this.label,
    required this.count,
    required this.total,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final int total;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final rawFraction = total > 0 ? (count / total).clamp(0.0, 1.0) : 0.0;
    final visualFraction = count > 0 ? rawFraction.clamp(0.025, 1.0) : 0.0;
    final pct = total > 0 ? (rawFraction * 100).round() : 0;
    final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final labelWidth = (54 * textScale).clamp(54.0, 108.0);
    final pctWidth = (38 * textScale).clamp(38.0, 68.0);

    return Semantics(
      button: onTap != null,
      selected: selected,
      label: '$label，$count 位桌友评分，占比 $pct%',
      child: Tooltip(
        message: '$label：$count 人（$pct%）',
        child: InkWell(
          key: ValueKey('rating-bar-$label'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
            decoration: BoxDecoration(
              color: selected ? palette.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: selected
                  ? Border.all(color: palette.primary.withValues(alpha: 0.45))
                  : null,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: labelWidth,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? palette.primary : palette.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      height: 7,
                      color: palette.outline.withValues(alpha: 0.26),
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: AppMotion.duration(
                          context,
                          AppMotion.content,
                        ),
                        curve: AppMotion.curve,
                        widthFactor: visualFraction,
                        child: Container(
                          decoration: BoxDecoration(
                            color: selected
                                ? palette.primary
                                : palette.primary.withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: pctWidth,
                  child: Text(
                    '$pct%',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? palette.primary : palette.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
