import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../favorite_feedback.dart';

/// Size-locked inline rotating spinner for comment micro-actions so buttons
/// transition cleanly between idle, loading, and success without layout jump.
class CommentInlineSpinner extends StatelessWidget {
  const CommentInlineSpinner({
    super.key,
    required this.size,
    required this.color,
    this.strokeWidth = 1.8,
  });

  final double size;
  final Color color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        strokeWidth: strokeWidth,
        strokeCap: StrokeCap.round,
        value: reduced ? 0.72 : null,
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }
}

/// Keeps [FavoriteFeedbackIcon] mounted across in-flight vote requests so that
/// when the spinner clears and [selected] flips to true/false on confirmation,
/// the celebratory burst / spring bounce animation plays reliably in place.
class CommentVoteIconSlot extends StatelessWidget {
  const CommentVoteIconSlot({
    super.key,
    required this.loading,
    required this.selected,
    required this.selectedIcon,
    required this.unselectedIcon,
    required this.color,
    required this.spinnerColor,
    this.size = 14.5,
    this.motion166 = false,
  });

  final bool loading;
  final bool selected;
  final IconData selectedIcon;
  final IconData unselectedIcon;
  final Color color;
  final Color spinnerColor;
  final double size;
  final bool motion166;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Opacity(
            opacity: loading ? 0 : 1,
            child: FavoriteFeedbackIcon(
              selected: selected,
              color: color,
              size: size,
              motion166: motion166,
              selectedIcon: selectedIcon,
              unselectedIcon: unselectedIcon,
            ),
          ),
          if (loading)
            CommentInlineSpinner(
              size: size,
              color: spinnerColor,
              strokeWidth: 1.75,
            ),
        ],
      ),
    );
  }
}

/// Smoothly rotates the refresh icon itself in-place while manually refreshing
/// or switching sort, replacing the layout-shifting horizontal progress bar.
class CommentRotatingRefreshIcon extends StatefulWidget {
  const CommentRotatingRefreshIcon({
    super.key,
    required this.loading,
    required this.color,
    this.size = 17.5,
  });

  final bool loading;
  final Color color;
  final double size;

  @override
  State<CommentRotatingRefreshIcon> createState() =>
      _CommentRotatingRefreshIconState();
}

class _CommentRotatingRefreshIconState extends State<CommentRotatingRefreshIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  void _syncAnimation() {
    final reduced = AppMotion.reduced(context);
    if (widget.loading && !reduced) {
      if (!_turns.isAnimating) _turns.repeat();
    } else {
      if (_turns.isAnimating) _turns.stop();
      _turns.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant CommentRotatingRefreshIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading != widget.loading) {
      _syncAnimation();
    }
  }

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _turns,
      child: Icon(Icons.refresh_rounded, size: widget.size, color: widget.color),
    );
  }
}

/// Unified button interior for submit actions (发布 / 发送 / 保存修改):
/// idle label -> in-place spinner -> brief checkmark pop on confirmation.
class CommentSubmitButtonContent extends StatelessWidget {
  const CommentSubmitButtonContent({
    super.key,
    required this.label,
    required this.loading,
    this.succeeded = false,
    this.fontSize = 13.5,
    this.spinnerSize = 14.5,
    this.color = Colors.white,
  });

  final String label;
  final bool loading;
  final bool succeeded;
  final double fontSize;
  final double spinnerSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.duration(context, AppMotion.feedback);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.78, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      child: succeeded
          ? Icon(
              Icons.check_rounded,
              key: const ValueKey('comment-submit-success'),
              size: spinnerSize + 2.5,
              color: color,
            )
          : loading
          ? CommentInlineSpinner(
              key: const ValueKey('comment-submit-loading'),
              size: spinnerSize,
              color: color,
              strokeWidth: 2,
            )
          : Text(
              label,
              key: ValueKey('comment-submit-label-$label'),
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
    );
  }
}

/// Middle-finger (`🖕`) dislike button slot:
/// - Unselected: muted grayscale `🖕` (and zero tofu `☒` while Web font loads).
/// - In-flight: size-locked in-place rotating spinner while keeping state mounted.
/// - Confirmed selected: full-color `🖕` Q-pop bounce + diagonal crit floating
///   `FUCK!` text + warm orange sparks (suppressed on cancel or reduced motion).
class CommentDislikeBirdSlot extends StatefulWidget {
  const CommentDislikeBirdSlot({
    super.key,
    required this.loading,
    required this.selected,
    required this.spinnerColor,
    this.size = 16.5,
  });

  final bool loading;
  final bool selected;
  final Color spinnerColor;
  final double size;

  @override
  State<CommentDislikeBirdSlot> createState() => _CommentDislikeBirdSlotState();
}

class _CommentDislikeBirdSlotState extends State<CommentDislikeBirdSlot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 880),
    value: 1,
  );
  bool _playingCrit = false;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && _playingCrit && mounted) {
        setState(() => _playingCrit = false);
      }
    });
  }

  @override
  void didUpdateWidget(covariant CommentDislikeBirdSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.selected && widget.selected) {
      if (AppMotion.reduced(context)) {
        _playingCrit = false;
        _controller.value = 1;
      } else {
        _playingCrit = true;
        _controller.forward(from: 0);
      }
    } else if (oldWidget.selected && !widget.selected) {
      _playingCrit = false;
      _controller.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _playingCrit = false;
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildMiddleFingerGlyph(BuildContext context) {
    final palette = AppPalette.of(context);
    return CommentMiddleFingerIcon(
      filled: widget.selected,
      size: widget.size,
      color: widget.selected ? palette.primary : palette.textSecondary,
      detailColor: palette.surface,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SizedBox.square(
      dimension: widget.size + 1,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Opacity(
            opacity: widget.loading ? 0 : 1,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value;
                final showCrit = _playingCrit && _controller.isAnimating;

                // Hand Q-pop bounce during first 48% (~420ms).
                var handScale = 1.0;
                var handDy = 0.0;
                var handAngleDeg = 0.0;
                if (showCrit) {
                  final p = (t / 0.48).clamp(0.0, 1.0);
                  if (p < 0.45) {
                    final u = Curves.easeOutCubic.transform(p / 0.45);
                    handScale = 0.7 + 0.68 * u;
                    handDy = 3.0 - 6.0 * u;
                    handAngleDeg = -10.0 * u;
                  } else if (p < 0.75) {
                    final u = (p - 0.45) / 0.30;
                    handScale = 1.38 - 0.43 * u;
                    handDy = -3.0 + 3.0 * u;
                    handAngleDeg = -10.0 + 15.0 * u;
                  } else {
                    final u = (p - 0.75) / 0.25;
                    handScale = 0.95 + 0.05 * u;
                    handAngleDeg = 5.0 * (1.0 - u);
                  }
                }

                // Crit floating word `FUCK!` over full 880ms.
                var wordOpacity = 0.0;
                var wordDy = -6.0;
                var wordScale = 0.45;
                var wordAngleDeg = -14.0;
                if (showCrit) {
                  if (t < 0.22) {
                    final u = Curves.easeOutCubic.transform(t / 0.22);
                    wordOpacity = u;
                    wordDy = -6.0 - 22.0 * u;
                    wordScale = 0.45 + 0.77 * u;
                    wordAngleDeg = -14.0 + 8.0 * u;
                  } else if (t < 0.55) {
                    final u = (t - 0.22) / 0.33;
                    wordOpacity = 1.0;
                    wordDy = -28.0 - 10.0 * u;
                    wordScale = 1.22 - 0.22 * u;
                    wordAngleDeg = -6.0 + 3.0 * u;
                  } else {
                    final u = Curves.easeIn.transform((t - 0.55) / 0.45);
                    wordOpacity = (1.0 - u).clamp(0.0, 1.0);
                    wordDy = -38.0 - 16.0 * u;
                    wordScale = 1.0 - 0.08 * u;
                    wordAngleDeg = -3.0 * (1.0 - u);
                  }
                }

                return Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    if (showCrit)
                      IgnorePointer(
                        child: OverflowBox(
                          minWidth: 0,
                          minHeight: 0,
                          maxWidth: widget.size + 120,
                          maxHeight: widget.size + 130,
                          child: SizedBox(
                            width: widget.size + 120,
                            height: widget.size + 130,
                            child: CustomPaint(
                              painter: _CritSparksPainter(
                                progress: (t / 0.64).clamp(0.0, 1.0),
                                active: t < 0.64,
                                primary: palette.primary,
                              ),
                              child: Center(
                                child: Opacity(
                                  opacity: wordOpacity,
                                  child: Transform.translate(
                                    offset: Offset(0, wordDy),
                                    child: Transform.rotate(
                                      angle: wordAngleDeg * math.pi / 180,
                                      child: Transform.scale(
                                        scale: wordScale,
                                        child: _CritWordBadge(
                                          key: const ValueKey(
                                            'comment-dislike-crit-fx',
                                          ),
                                          fill: palette.primary,
                                          outline: palette.surface,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Transform.translate(
                      offset: Offset(0, handDy),
                      child: Transform.rotate(
                        angle: handAngleDeg * math.pi / 180,
                        child: Transform.scale(
                          scale: handScale,
                          child: _buildMiddleFingerGlyph(context),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (widget.loading)
            CommentInlineSpinner(
              size: widget.size - 1.5,
              color: widget.spinnerColor,
              strokeWidth: 1.75,
            ),
        ],
      ),
    );
  }
}

/// Minimalist 1.65px hollow/solid vector middle-finger icon matching the comment
/// action bar's outline thumb-up and reply icons.
class CommentMiddleFingerIcon extends StatelessWidget {
  const CommentMiddleFingerIcon({
    super.key,
    required this.filled,
    required this.color,
    required this.detailColor,
    this.size = 16.5,
  });

  final bool filled;
  final Color color;
  final Color detailColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _MiddleFingerIconPainter(
        filled: filled,
        color: color,
        detailColor: detailColor,
      ),
    );
  }
}

class _MiddleFingerIconPainter extends CustomPainter {
  const _MiddleFingerIconPainter({
    required this.filled,
    required this.color,
    required this.detailColor,
  });

  final bool filled;
  final Color color;
  final Color detailColor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);

    final hand = Path()
      ..moveTo(10.3, 10.6)
      ..lineTo(10.3, 4.2)
      ..cubicTo(10.3, 3.25, 11.05, 2.5, 12.0, 2.5)
      ..cubicTo(12.95, 2.5, 13.7, 3.25, 13.7, 4.2)
      ..lineTo(13.7, 10.6)
      ..cubicTo(13.7, 9.85, 14.3, 9.25, 15.05, 9.25)
      ..cubicTo(15.8, 9.25, 16.4, 9.85, 16.4, 10.6)
      ..lineTo(16.4, 11.4)
      ..cubicTo(16.4, 10.75, 16.95, 10.2, 17.65, 10.2)
      ..cubicTo(18.35, 10.2, 18.9, 10.75, 18.9, 11.45)
      ..lineTo(18.9, 15.3)
      ..cubicTo(18.9, 18.7, 16.35, 21.2, 12.6, 21.2)
      ..cubicTo(9.25, 21.2, 6.8, 19.15, 5.95, 16.15)
      ..lineTo(4.85, 12.7)
      ..cubicTo(4.55, 11.8, 5.05, 10.85, 5.95, 10.55)
      ..cubicTo(6.8, 10.28, 7.65, 10.72, 7.95, 11.55)
      ..lineTo(8.2, 12.2)
      ..lineTo(8.2, 10.4)
      ..cubicTo(8.2, 9.65, 8.8, 9.05, 9.55, 9.05)
      ..cubicTo(10.05, 9.05, 10.3, 9.45, 10.3, 10.6)
      ..close();

    if (filled) {
      canvas.drawPath(
        hand,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(hand, stroke);

    final creases = Paint()
      ..color = filled ? detailColor : color
      ..style = PaintingStyle.stroke
      ..strokeWidth = filled ? 1.35 : 1.5
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawLine(
      Offset(10.3, filled ? 10.8 : 10.6),
      const Offset(10.3, 12.6),
      creases,
    );
    canvas.drawLine(
      Offset(13.7, filled ? 10.8 : 10.6),
      const Offset(13.7, 12.6),
      creases,
    );
    canvas.drawLine(
      Offset(16.3, filled ? 11.6 : 11.4),
      const Offset(16.3, 13.1),
      creases,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MiddleFingerIconPainter old) =>
      old.filled != filled ||
      old.color != color ||
      old.detailColor != detailColor;
}

class _CritWordBadge extends StatelessWidget {
  const _CritWordBadge({super.key, required this.fill, required this.outline});

  final Color fill;
  final Color outline;

  @override
  Widget build(BuildContext context) {
    const baseStyle = TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.6,
      height: 1.0,
    );
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          'FUCK!',
          style: baseStyle.copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.2
              ..strokeJoin = StrokeJoin.round
              ..color = outline,
          ),
        ),
        Text(
          'FUCK!',
          style: baseStyle.copyWith(
            color: fill,
            shadows: [
              Shadow(
                color: fill.withValues(alpha: 0.35),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CritSparksPainter extends CustomPainter {
  const _CritSparksPainter({
    required this.progress,
    required this.active,
    required this.primary,
  });

  final double progress;
  final bool active;
  final Color primary;

  @override
  void paint(Canvas canvas, Size size) {
    if (!active || progress <= 0 || progress >= 1) return;
    final eased = Curves.easeOutCubic.transform(progress);
    final alpha = (1.0 - progress).clamp(0.0, 1.0);
    final center = size.center(Offset.zero);
    final colors = [primary, const Color(0xFFF5A623), const Color(0xFFFF8A4A)];
    const anglesDeg = [-148.0, -120.0, -90.0, -60.0, -32.0];
    const radii = [25.0, 29.0, 27.0, 29.0, 25.0];
    for (var i = 0; i < anglesDeg.length; i++) {
      final rad = anglesDeg[i] * math.pi / 180;
      final dist = radii[i] * eased;
      final pos =
          center + Offset(math.cos(rad) * dist, math.sin(rad) * dist - 8 * eased);
      canvas.drawCircle(
        pos,
        2.6 * (1.0 - 0.65 * progress),
        Paint()..color = colors[i % colors.length].withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CritSparksPainter old) =>
      old.progress != progress || old.active != active || old.primary != primary;
}
