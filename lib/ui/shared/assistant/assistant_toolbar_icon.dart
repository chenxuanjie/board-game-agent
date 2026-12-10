import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Semantic vector glyphs shared across the assistant header, drawer, and
/// message actions so every icon keeps one stroke weight and optical rhythm.
enum AssistantVectorGlyph {
  menu,
  edit,
  more,
  find,
  delete,
  share,
  drawerClose,
  inspector,
  copy,
  speak,
  retry,
  spark,
}

class AssistantVectorIcon extends StatelessWidget {
  const AssistantVectorIcon({
    super.key,
    required this.glyph,
    required this.size,
    this.color,
    this.strokeWidth = 1.8,
  });

  final AssistantVectorGlyph glyph;
  final double size;
  final Color? color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final Color tint = color ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _AssistantGlyphPainter(
          glyph: glyph,
          color: tint,
          strokeWidth: strokeWidth,
        ),
      ),
    );
  }
}

/// Drop-in vector replacement for legacy assistant toolbar PNG assets.
class AssistantToolbarIcon extends StatelessWidget {
  const AssistantToolbarIcon({
    super.key,
    required this.asset,
    required this.size,
    this.color,
  });

  final String asset;
  final double size;
  final Color? color;

  static AssistantVectorGlyph? _glyphForAsset(String asset) {
    final String name = asset.split('/').last;
    return switch (name) {
      'menu.png' => AssistantVectorGlyph.menu,
      'edit.png' => AssistantVectorGlyph.edit,
      'more.png' => AssistantVectorGlyph.more,
      'share.png' => AssistantVectorGlyph.share,
      'find.png' => AssistantVectorGlyph.find,
      'delete.png' => AssistantVectorGlyph.delete,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final AssistantVectorGlyph? glyph = _glyphForAsset(asset);
    if (glyph != null) {
      return AssistantVectorIcon(glyph: glyph, size: size, color: color);
    }
    final Color tint = color ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox.square(
      dimension: size,
      child: Image.asset(
        asset,
        color: tint,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}

class _AssistantGlyphPainter extends CustomPainter {
  const _AssistantGlyphPainter({
    required this.glyph,
    required this.color,
    required this.strokeWidth,
  });

  final AssistantVectorGlyph glyph;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final double s = math.min(size.width, size.height) / 24.0;
    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final Paint fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    Offset p(double x, double y) => Offset(x * s, y * s);

    switch (glyph) {
      case AssistantVectorGlyph.menu:
        stroke.strokeWidth = (strokeWidth + 0.1) * s;
        canvas.drawLine(p(3.5, 8.4), p(20.5, 8.4), stroke);
        canvas.drawLine(p(3.5, 15.6), p(14.8, 15.6), stroke);

      case AssistantVectorGlyph.edit:
        // Optically balanced open rounded square + 45-degree diagonal pen.
        final Path box = Path()
          ..moveTo(12.0 * s, 4.8 * s)
          ..lineTo(7.2 * s, 4.8 * s)
          ..arcToPoint(
            p(4.8, 7.2),
            radius: Radius.circular(2.4 * s),
            clockwise: false,
          )
          ..lineTo(4.8 * s, 16.8 * s)
          ..arcToPoint(
            p(7.2, 19.2),
            radius: Radius.circular(2.4 * s),
            clockwise: false,
          )
          ..lineTo(16.8 * s, 19.2 * s)
          ..arcToPoint(
            p(19.2, 16.8),
            radius: Radius.circular(2.4 * s),
            clockwise: false,
          )
          ..lineTo(19.2 * s, 12.0 * s);
        canvas.drawPath(box, stroke);

        final Path pen = Path()
          ..moveTo(9.4 * s, 14.6 * s)
          ..lineTo(10.3 * s, 11.2 * s)
          ..lineTo(17.7 * s, 3.8 * s)
          ..arcToPoint(
            p(20.2, 6.3),
            radius: Radius.circular(1.77 * s),
            clockwise: true,
          )
          ..lineTo(12.8 * s, 13.7 * s)
          ..close();
        canvas.drawPath(pen, stroke);

      case AssistantVectorGlyph.more:
        final double r = 1.55 * s;
        canvas.drawCircle(p(5.5, 12.0), r, fill);
        canvas.drawCircle(p(12.0, 12.0), r, fill);
        canvas.drawCircle(p(18.5, 12.0), r, fill);

      case AssistantVectorGlyph.find:
        canvas.drawCircle(p(11.0, 11.0), 6.6 * s, stroke);
        canvas.drawLine(p(16.0, 16.0), p(20.0, 20.0), stroke);

      case AssistantVectorGlyph.delete:
        canvas.drawLine(p(4.5, 7.0), p(19.5, 7.0), stroke);
        final Path handle = Path()
          ..moveTo(9.4 * s, 7.0 * s)
          ..lineTo(9.4 * s, 5.1 * s)
          ..arcToPoint(
            p(10.5, 4.0),
            radius: Radius.circular(1.1 * s),
            clockwise: true,
          )
          ..lineTo(13.5 * s, 4.0 * s)
          ..arcToPoint(
            p(14.6, 5.1),
            radius: Radius.circular(1.1 * s),
            clockwise: true,
          )
          ..lineTo(14.6 * s, 7.0 * s);
        canvas.drawPath(handle, stroke);
        final Path body = Path()
          ..moveTo(6.5 * s, 7.0 * s)
          ..lineTo(7.4 * s, 18.1 * s)
          ..arcToPoint(
            p(9.1, 19.6),
            radius: Radius.circular(1.7 * s),
            clockwise: false,
          )
          ..lineTo(14.9 * s, 19.6 * s)
          ..arcToPoint(
            p(16.6, 18.1),
            radius: Radius.circular(1.7 * s),
            clockwise: false,
          )
          ..lineTo(17.5 * s, 7.0 * s);
        canvas.drawPath(body, stroke);
        canvas.drawLine(p(10.2, 10.8), p(10.2, 15.8), stroke);
        canvas.drawLine(p(13.8, 10.8), p(13.8, 15.8), stroke);

      case AssistantVectorGlyph.share:
        canvas.drawLine(p(12.0, 14.8), p(12.0, 3.8), stroke);
        final Path arrow = Path()
          ..moveTo(8.3 * s, 7.5 * s)
          ..lineTo(12.0 * s, 3.8 * s)
          ..lineTo(15.7 * s, 7.5 * s);
        canvas.drawPath(arrow, stroke);
        final Path tray = Path()
          ..moveTo(5.0 * s, 13.8 * s)
          ..lineTo(5.0 * s, 18.0 * s)
          ..arcToPoint(
            p(7.0, 20.0),
            radius: Radius.circular(2.0 * s),
            clockwise: false,
          )
          ..lineTo(17.0 * s, 20.0 * s)
          ..arcToPoint(
            p(19.0, 18.0),
            radius: Radius.circular(2.0 * s),
            clockwise: false,
          )
          ..lineTo(19.0 * s, 13.8 * s);
        canvas.drawPath(tray, stroke);

      case AssistantVectorGlyph.drawerClose:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(3.5 * s, 4.5 * s, 17.0 * s, 15.0 * s),
            Radius.circular(3.0 * s),
          ),
          stroke,
        );
        canvas.drawLine(p(9.5, 4.5), p(9.5, 19.5), stroke);
        final Path chev = Path()
          ..moveTo(15.2 * s, 9.5 * s)
          ..lineTo(12.7 * s, 12.0 * s)
          ..lineTo(15.2 * s, 14.5 * s);
        canvas.drawPath(chev, stroke);

      case AssistantVectorGlyph.inspector:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(3.5 * s, 4.5 * s, 17.0 * s, 15.0 * s),
            Radius.circular(3.0 * s),
          ),
          stroke,
        );
        canvas.drawLine(p(14.5, 4.5), p(14.5, 19.5), stroke);

      case AssistantVectorGlyph.copy:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(9.0 * s, 9.0 * s, 11.0 * s, 11.0 * s),
            Radius.circular(2.2 * s),
          ),
          stroke,
        );
        final Path back = Path()
          ..moveTo(5.8 * s, 15.0 * s)
          ..lineTo(5.0 * s, 15.0 * s)
          ..arcToPoint(
            p(3.5, 13.5),
            radius: Radius.circular(1.5 * s),
            clockwise: true,
          )
          ..lineTo(3.5 * s, 5.2 * s)
          ..arcToPoint(
            p(5.2, 3.5),
            radius: Radius.circular(1.7 * s),
            clockwise: true,
          )
          ..lineTo(13.5 * s, 3.5 * s)
          ..arcToPoint(
            p(15.0, 5.0),
            radius: Radius.circular(1.5 * s),
            clockwise: true,
          )
          ..lineTo(15.0 * s, 5.8 * s);
        canvas.drawPath(back, stroke);

      case AssistantVectorGlyph.speak:
        final Path cone = Path()
          ..moveTo(11.0 * s, 5.6 * s)
          ..lineTo(6.6 * s, 9.1 * s)
          ..lineTo(4.0 * s, 9.1 * s)
          ..arcToPoint(
            p(3.1, 10.0),
            radius: Radius.circular(0.9 * s),
            clockwise: false,
          )
          ..lineTo(3.1 * s, 14.0 * s)
          ..arcToPoint(
            p(4.0, 14.9),
            radius: Radius.circular(0.9 * s),
            clockwise: false,
          )
          ..lineTo(6.6 * s, 14.9 * s)
          ..lineTo(11.0 * s, 18.4 * s)
          ..close();
        canvas.drawPath(cone, stroke);
        canvas.drawArc(
          Rect.fromCircle(center: p(12.2, 12.0), radius: 3.7 * s),
          -math.pi / 4.2,
          math.pi / 2.1,
          false,
          stroke,
        );
        canvas.drawArc(
          Rect.fromCircle(center: p(12.2, 12.0), radius: 6.8 * s),
          -math.pi / 3.8,
          math.pi / 1.9,
          false,
          stroke,
        );

      case AssistantVectorGlyph.retry:
        canvas.drawArc(
          Rect.fromCircle(center: p(12.0, 12.0), radius: 7.2 * s),
          math.pi * 0.16,
          math.pi * 1.56,
          false,
          stroke,
        );
        final Path head = Path()
          ..moveTo(19.2 * s, 5.2 * s)
          ..lineTo(19.2 * s, 9.8 * s)
          ..lineTo(14.6 * s, 9.8 * s);
        canvas.drawPath(head, stroke);

      case AssistantVectorGlyph.spark:
        final Path star = Path()
          ..moveTo(12.0 * s, 3.0 * s)
          ..quadraticBezierTo(12.6 * s, 10.6 * s, 21.0 * s, 12.0 * s)
          ..quadraticBezierTo(12.6 * s, 13.4 * s, 12.0 * s, 21.0 * s)
          ..quadraticBezierTo(11.4 * s, 13.4 * s, 3.0 * s, 12.0 * s)
          ..quadraticBezierTo(11.4 * s, 10.6 * s, 12.0 * s, 3.0 * s)
          ..close();
        canvas.drawPath(star, fill);
    }
  }

  @override
  bool shouldRepaint(_AssistantGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}
