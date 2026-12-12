import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/theme/app_motion.dart';

part 'amalfi_ocean.dart';

/// A glass vessel with water along its lower rim and reflected light below.
/// The painter never participates in hit testing or rebuilds the editor.
class AmalfiComposerSurface extends StatefulWidget {
  const AmalfiComposerSurface({
    super.key,
    required this.textController,
    required this.focused,
    required this.sendPulse,
    required this.child,
    this.compact = false,
    this.keyboardOpen = false,
  });

  static const pillFill = Color(0xDEFFFFFF);
  static const pillEdge = Color(0x89C4D6E6);
  static const actionShadows = [
    BoxShadow(
      color: Color(0x6BE85630),
      offset: Offset(0, 6),
      blurRadius: 16,
      spreadRadius: -4,
    ),
  ];
  static const textColor = Color(0xFF102438);
  static const hintColor = Color(0xFF516F85);
  static const toolColor = Color(0xFF284A68);
  static const cursorColor = Color(0xFF096AC4);
  static const actionForeground = Colors.white;
  static const actionBackground = Color(0xFFF77442);
  static const actionGradient = LinearGradient(
    stops: [0, .48, 1],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFC854), Color(0xFFF77442), Color(0xFFE24830)],
  );

  final TextEditingController textController;
  final bool focused;
  final int sendPulse;
  final Widget child;
  final bool compact;
  final bool keyboardOpen;

  @override
  State<AmalfiComposerSurface> createState() => _AmalfiComposerSurfaceState();
}

class _AmalfiComposerSurfaceState extends State<AmalfiComposerSurface>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _water = _WaterMotion();
  late final Ticker _ticker;
  late String _lastText;

  bool _canAnimate = false;
  bool _foreground = true;
  bool _highContrast = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _lastText = widget.textController.text;
    widget.textController.addListener(_onTextChanged);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _highContrast = MediaQuery.highContrastOf(context);
    _canAnimate =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled &&
        !AppMotion.reduced(context) &&
        !_highContrast;
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant AmalfiComposerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.textController != widget.textController) {
      oldWidget.textController.removeListener(_onTextChanged);
      _lastText = widget.textController.text;
      widget.textController.addListener(_onTextChanged);
    }
    _syncTicker();
    if (_ticker.isActive && widget.focused && !oldWidget.focused) {
      _water.energize(.22);
    }
    if (_ticker.isActive && widget.sendPulse != oldWidget.sendPulse) {
      _water.send();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncTicker();
  }

  void _syncTicker() {
    final active = _canAnimate && _foreground;
    if (_ticker.isActive == active) return;
    if (active) {
      _ticker.start();
    } else {
      _ticker.stop();
      _water.rest();
    }
  }

  void _tick(Duration elapsed) {
    _water.advance(elapsed);
  }

  void _onTextChanged() {
    final text = widget.textController.text;
    if (text == _lastText) return;
    _lastText = text;
    if (_ticker.isActive && widget.focused) {
      _water.type();
    }
  }

  void _pointAt(
    Offset point, {
    bool down = false,
    required ui.PointerDeviceKind kind,
  }) {
    if (!_ticker.isActive) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.width <= 0) return;
    _water.point(
      point,
      box.size,
      down,
      mouse: kind == ui.PointerDeviceKind.mouse,
    );
  }

  @override
  void dispose() {
    widget.textController.removeListener(_onTextChanged);
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _water.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget layer(bool desk) => IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _AmalfiPainter(
            water: _water,
            desk: desk,
            focused: widget.focused,
            highContrast: _highContrast,
          ),
        ),
      ),
    );
    return MouseRegion(
      onEnter: (e) => _pointAt(e.localPosition, kind: e.kind, down: true),
      onExit: (_) => _water.leave(),
      child: Listener(
        // Include the unoccupied strip below the toolbar without consuming taps.
        behavior: HitTestBehavior.translucent,
        onPointerHover: (e) => _pointAt(e.localPosition, kind: e.kind),
        onPointerMove: (e) => _pointAt(e.localPosition, kind: e.kind),
        onPointerDown: (e) =>
            _pointAt(e.localPosition, kind: e.kind, down: true),
        onPointerUp: (e) {
          if (e.kind != ui.PointerDeviceKind.mouse) _water.leave();
        },
        onPointerCancel: (_) => _water.leave(),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (!_highContrast) ...[
              Positioned(
                top: -36,
                left: -36,
                right: -36,
                bottom: -58,
                child: layer(true),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(26),
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ],
            Positioned.fill(child: layer(false)),
            widget.child,
          ],
        ),
      ),
    );
  }
}

// The prototype applies saturation to canvas colors only, before alpha blending.
Color _sea(int rgb, double opacity) {
  final r = rgb >> 16, g = (rgb >> 8) & 255, b = rgb & 255;
  final mean = (r + g + b) / 3;
  int channel(int v) => (mean + (v - mean) * .95).round();
  return Color.fromARGB(
    255,
    channel(r),
    channel(g),
    channel(b),
  ).withValues(alpha: opacity);
}

class _AmalfiPainter extends CustomPainter {
  _AmalfiPainter({
    required this.water,
    required this.desk,
    required this.focused,
    required this.highContrast,
  }) : super(repaint: water);
  final _WaterMotion water;
  final bool desk, focused, highContrast;
  static const last = _WaterMotion.last;

  @override
  void paint(Canvas c, Size size) {
    final rect = desk
        ? Rect.fromLTWH(36, 36, size.width - 72, size.height - 94)
        : Offset.zero & size;
    if (rect.width <= 2.5 || rect.height <= 2.5) return;
    final shell = RRect.fromRectAndRadius(rect, const Radius.circular(26));
    final p = Paint();
    if (highContrast) {
      c.drawRRect(shell, p..color = Colors.white);
      c.drawRRect(
        shell.deflate(1),
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = focused ? 2 : 1
          ..color = focused
              ? AmalfiComposerSurface.cursorColor
              : AmalfiComposerSurface.toolColor,
      );
      return;
    }
    final inner = shell.deflate(1.25);
    water.resize(inner.outerRect.size);
    if (desk) {
      _caustics(c, rect);
      _shadow(c, shell);
      return;
    }

    // CSS 125deg gradient projected onto the actual aspect ratio.
    final axis = Offset.fromDirection(35 * math.pi / 180);
    final extent = axis * ((axis.dx * rect.width + axis.dy * rect.height) / 2);
    c.drawDRRect(
      shell,
      inner,
      p
        ..shader = ui.Gradient.linear(
          rect.center - extent,
          rect.center + extent,
          const [
            Color(0x6B26C6DA),
            Color(0xEBE8F0F8),
            Color(0x7AFAD680),
            Color(0x6BF88660),
            Color(0x751C8AE0),
          ],
          const [0, .30, .60, .82, 1],
        ),
    );
    c.save();
    c.clipRRect(inner);
    c.translate(1.25, 1.25);
    final card = Offset.zero & inner.outerRect.size;
    final w = card.width, h = card.height;
    c.drawRect(
      card,
      p
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          const [Color(0xF7FFFFFF), Color(0xF2FEFFFF), Color(0xEBFCF8F4)],
          const [0, .72, 1],
        ),
    );
    c.save();
    c.translate(.92 * w, .1 * h);
    c.scale(.52 * w, .60 * h);
    c.drawRect(
      const Rect.fromLTWH(-1, -1, 2, 2),
      p
        ..shader = ui.Gradient.radial(Offset.zero, .64, const [
          Color(0x42FFE8A2),
          Color(0x00FFE8A2),
        ]),
    );
    c.restore();
    final rim = inner.shift(const Offset(-1.25, -1.25));
    c.drawRRect(
      rim,
      p
        ..shader = null
        ..color = const Color(0xF5FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    c.drawRRect(
      rim.shift(const Offset(0, -1)),
      p
        ..color = const Color(0x29F0C07C)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );
    final mist = math.min(44.0, h * .42);
    c.drawRect(
      Rect.fromLTWH(0, h - mist, w, mist),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, h - mist),
          Offset(0, h),
          [_sea(0x1caee0, 0), _sea(0x1caee0, .045), _sea(0xfa7e54, .095)],
          const [0, .6, 1],
        ),
    );
    _wave(c, w, h, water.back, false);
    _wave(c, w, h, water.front, true);
    _sparkles(c, w);
    c.restore();
  }

  void _shadow(Canvas c, RRect shell) {
    void shadow(double offset, double blur, double spread, Color color) {
      c.drawRRect(
        shell.inflate(spread).shift(Offset(0, offset)),
        Paint()
          ..color = color
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur / 2),
      );
    }

    c.save();
    c.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(shell.outerRect.inflate(64))
        ..addRRect(shell),
    );
    shadow(
      focused ? 20 : 16,
      focused ? 42 : 36,
      focused ? -16 : -18,
      const Color(
        0xff127ace,
      ).withValues(alpha: (focused ? .20 : .16) + water.energy * .1),
    );
    shadow(
      8,
      focused ? 22 : 20,
      focused ? -10 : -12,
      const Color(
        0xfff28856,
      ).withValues(alpha: focused ? .15 : .12 + water.energy * .08),
    );
    if (focused) {
      c.drawRRect(shell.inflate(3), Paint()..color = const Color(0x29F69E5C));
    } else {
      shadow(1, 2, 0, const Color(0x0A0F2438));
    }
    c.restore();
  }

  void _wave(Canvas c, double w, double h, List<double> ys, bool near) {
    final path = Path()..moveTo(0, ys.first);
    for (var i = 1; i <= last; i++) {
      path.lineTo(w * i / last, ys[i]);
    }
    final body = Path.from(path)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    final p = Paint();
    if (!near) {
      c.drawPath(
        body,
        p
          ..shader = ui.Gradient.linear(
            Offset(0, h - 24),
            Offset(w, h),
            [
              _sea(0x22d0c6, .24),
              _sea(0x1caee0, .22),
              _sea(0xfcbe6c, .25),
              _sea(0xfa7e54, .28),
            ],
            const [0, .46, .8, 1],
          ),
      );
      c.drawPath(
        path,
        p
          ..shader = null
          ..style = PaintingStyle.stroke
          ..color = const Color(0x70FFFFFF)
          ..strokeWidth = 1,
      );
      return;
    }
    c.save();
    c.clipPath(body);
    c.drawRect(
      Rect.fromLTWH(0, h - 42, w, 42),
      p
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          [
            _sea(0x18bcda, .34),
            _sea(0x1286e0, .38),
            _sea(0xfcbe6c, .32),
            _sea(0xfa7e54, .42),
          ],
          const [0, .38, .72, 1],
        ),
    );
    c.drawRect(
      Rect.fromLTWH(0, h - 26, w, 26),
      p
        ..shader = ui.Gradient.linear(
          Offset(0, h - 26),
          Offset(0, h),
          [_sea(0x1066c4, 0), _sea(0x1066c4, .14), _sea(0x1066c4, .36)],
          const [0, .62, 1],
        ),
    );
    for (var b = 0; b < 3; b++) {
      final x = w * (.20 + b * .28) + math.sin(water.time * .55 + b * 2.1) * 18;
      final beam = Path()
        ..moveTo(x - 6, h - 26)
        ..lineTo(x + 16, h - 26)
        ..lineTo(x - 2, h)
        ..lineTo(x - 22, h)
        ..close();
      c.drawPath(
        beam,
        p
          ..shader = ui.Gradient.linear(
            Offset(x + 12, h - 26),
            Offset(x - 10, h),
            [_sea(0xfff2ac, .24), _sea(0xffb67a, 0)],
          ),
      );
    }
    p
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7
      ..color = const Color(0x6BFFFFFF);
    for (final b in water.bubbles) {
      final top = ys[(b.x * last).round()];
      if (h - top < 7) continue;
      c.drawCircle(
        Offset(b.x * w + math.sin(b.phase) * 2.2, top + (h - top) * b.depth),
        b.radius,
        p,
      );
    }
    c.restore();
    c.drawPath(
      path,
      p
        ..color = const Color(0x57FFFFFF)
        ..strokeWidth = 2.6,
    );
    c.drawPath(
      path,
      p
        ..color = const Color(0xDEFFFFFF)
        ..strokeWidth = 1.05,
    );
  }

  void _sparkles(Canvas c, double w) {
    final p = Paint();
    for (final g in water.glints) {
      final spark = math.pow(math.max(0, math.sin(g.phase)), 7).toDouble();
      if (spark <= .24) continue;
      final x = g.x * w, y = water.front[(g.x * last).round()] + .5;
      final r = 1.6 + spark * 2.5;
      c.drawCircle(
        Offset(x, y),
        r * 1.9,
        p..color = _sea(0xffc05c, spark * .28),
      );
      final star = Path()
        ..moveTo(x, y - r)
        ..quadraticBezierTo(x, y, x + r * 1.15, y)
        ..quadraticBezierTo(x, y, x, y + r)
        ..quadraticBezierTo(x, y, x - r * 1.15, y)
        ..quadraticBezierTo(x, y, x, y - r);
      c.drawPath(star, p..color = _sea(0xfffce0, spark * .82));
    }
    for (final d in water.drops) {
      if (d.fromMouse) {
        // Give spray a blue rim so it remains visible above the white crest.
        c.drawCircle(
          Offset(d.x, d.y),
          d.radius + .65,
          p..color = _sea(0x1598cb, d.life * .68),
        );
      }
      c.drawCircle(
        Offset(d.x, d.y),
        d.radius,
        p..color = Colors.white.withValues(alpha: d.life * .72),
      );
    }
  }

  void _caustics(Canvas c, Rect rect) {
    final w = rect.width - 2.5, cw = w + 72;
    const strength = .85;
    final boost = 1 + water.energy * .42;
    c.save();
    c.translate(0, rect.bottom - 30);
    c.scale((rect.width + 72) / cw, 1);
    final box = Rect.fromLTWH(0, 0, cw, 88);
    c.clipRect(box);
    c.saveLayer(box, Paint()..color = Colors.white.withValues(alpha: strength));
    final p = Paint();
    for (final left in [true, false]) {
      final x = cw * (left ? .30 : .72);
      final color = left ? 0x1ab0e0 : 0xf8a45c;
      c.drawRect(
        box,
        p
          ..shader = ui.Gradient.radial(
            Offset(x, 26),
            cw * (left ? .34 : .32),
            [
              _sea(color, (left ? .14 : .13) * strength * boost),
              _sea(color, (left ? .05 : .045) * strength),
              _sea(color, 0),
            ],
            const [0, .58, 1],
            TileMode.clamp,
            null,
            Offset(x, 18),
            6,
          ),
      );
    }
    for (final first in [true, false]) {
      final path = Path();
      for (var i = 0; i <= last; i++) {
        final x = i / last;
        final y =
            (first ? 26 : 36) +
            math.sin(x * 10.5 - water.time * 1.1 + (first ? 0 : 2.1)) *
                (first ? 5.5 : 4.5) +
            water.slope[i] * 2.8;
        if (i == 0) {
          path.moveTo(36, y);
        } else {
          path.lineTo(36 + x * w, y);
        }
      }
      final color = first ? 0x18c6e0 : 0xf8bc60;
      final alpha = (first ? .24 : .20) * strength * boost;
      c.drawPath(
        path,
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = first ? 1.4 : 1.1
          ..shader = ui.Gradient.linear(
            const Offset(36, 0),
            Offset(36 + w, 0),
            [
              _sea(color, 0),
              _sea(color, alpha),
              _sea(0x188ae2, alpha * .9),
              _sea(0xf8bc60, alpha),
              _sea(0xf8bc60, 0),
            ],
            const [0, .18, .55, .84, 1],
          ),
      );
    }
    p.style = PaintingStyle.fill;
    for (var i = 6; i < last - 5; i += 9) {
      final x = i / last;
      final focus = math.min(1.0, water.slope[i].abs() * .55 + .16);
      final alpha = focus * math.sin(x * math.pi) * .18 * strength * boost;
      if (alpha < .015) continue;
      final center = Offset(
        36 + x * w + water.slope[i] * 4,
        24 + (i * 7) % 16 + math.sin(water.time + i) * 3,
      );
      final radius = 8 + focus * 10;
      final color = x > .58 ? 0xf8bc60 : 0x18c6e0;
      c.drawCircle(
        center,
        radius,
        p
          ..shader = ui.Gradient.radial(
            center,
            radius,
            [_sea(color, alpha), _sea(color, 0)],
            [1 / radius, 1],
          ),
      );
    }
    c.restore();
    c.restore();
  }

  @override
  bool shouldRepaint(_AmalfiPainter old) =>
      old.water != water ||
      old.desk != desk ||
      old.focused != focused ||
      old.highContrast != highContrast;
}

class AmalfiGlassTool extends StatelessWidget {
  const AmalfiGlassTool({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipOval(
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AmalfiComposerSurface.pillFill,
          border: Border.all(color: AmalfiComposerSurface.pillEdge),
        ),
        child: child,
      ),
    ),
  );
}
