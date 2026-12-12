part of 'sky_scene.dart';

/// The pool is a background only. Pointer observation never enters the gesture
/// arena, so dragging the history or selecting text still works normally.
class SunlitPoolScene extends StatefulWidget {
  const SunlitPoolScene({super.key, required this.child, this.dark = false});
  final Widget child;
  final bool dark;

  static const asset = 'shaders/sunlit_pool.frag';

  @override
  State<SunlitPoolScene> createState() => _SunlitPoolState();
}

class _Ripple {
  _Ripple(this.center, this.strength, this.wake);
  final Offset center;
  final double strength;
  final bool wake;
  double age = 0;

  double get priority => strength * math.exp(-age * 1.15) * (wake ? .5 : 1.2);

  double get amplitude {
    final t = (age / .055).clamp(0.0, 1.0);
    return strength * t * t * (3 - 2 * t) * math.exp(-age * 1.12);
  }
}

class _SunlitPoolState extends _EffectState<SunlitPoolScene> {
  final _random = math.Random();
  final _waves = <_Ripple>[];
  ui.FragmentShader? _shader;
  int _frame = 0;
  int _lastWake = -11;
  Offset? _lastPoint;
  double _flow = 0, _energy = 0, _target = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(SunlitPoolScene.asset);
      if (!mounted) return;
      _shader = program.fragmentShader();
      repaint.value++;
    } catch (error) {
      // Keep the canvas version usable if a device cannot compile the effect.
      debugPrint('Sunlit pool shader unavailable: $error');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  void _drop(Offset uv, double strength, {bool wake = false}) {
    // Keep strong taps when the pointer fills all 16 shader slots with wakes.
    if (_waves.length == 16) {
      final weakest = _waves.reduce((a, b) => a.priority < b.priority ? a : b);
      if (wake && weakest.priority > strength * .65) return;
      _waves.remove(weakest);
    }
    _waves.add(_Ripple(uv, strength, wake));
  }

  void _interact(PointerEvent event) {
    if (!moving) return;
    final size = context.size;
    if (size == null || size.isEmpty) return;
    final point = event.localPosition;
    if (!size.contains(point)) return;
    final wake = event is! PointerDownEvent;
    if (wake) {
      if (_frame - _lastWake < 11 ||
          (_lastPoint != null && (point - _lastPoint!).distance <= 28)) {
        return;
      }
      _lastPoint = point;
      _lastWake = _frame;
    } else {
      _target = math.min(1, _target + .45);
    }
    _drop(
      Offset(point.dx / size.width, point.dy / size.height),
      wake ? .42 : 1.32,
      wake: wake,
    );
  }

  @override
  void step() {
    _frame++;
    _target = math.max(0, _target - .008);
    _energy += (_target - _energy) * .085;
    _flow += (.95 + _energy * .55) / 60;
    for (final wave in _waves) {
      wave.age += 1 / 60;
    }
    _waves.removeWhere((wave) => wave.age >= 3.8);
    if (_frame == 26) _drop(const Offset(.28, .26), 1);
    if (_frame == 48) _drop(const Offset(.74, .68), 1.1);
    if (_frame % 330 == 0) {
      _drop(
        Offset(.1 + _random.nextDouble() * .8, .1 + _random.nextDouble() * .8),
        .55,
      );
    }
  }

  @override
  void resetEffects() {
    _waves.clear();
    _lastPoint = null;
    _lastWake = -11;
    _target = _energy = 0;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _interact,
    onPointerHover: _interact,
    onPointerMove: _interact,
    child: Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(painter: _PoolPainter(this, widget.dark)),
            ),
          ),
        ),
        widget.child,
      ],
    ),
  );
}

class _PoolPainter extends CustomPainter {
  _PoolPainter(this.state, this.dark) : super(repaint: state.repaint);
  final _SunlitPoolState state;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final shader = state._shader;
    if (shader == null) {
      _fallback(canvas, size);
    } else {
      shader
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, state._flow)
        ..setFloat(3, state._waves.length.toDouble());
      var i = 4;
      for (final wave in state._waves) {
        shader
          ..setFloat(i++, wave.center.dx)
          ..setFloat(i++, 1 - wave.center.dy)
          ..setFloat(i++, wave.age)
          ..setFloat(i++, wave.amplitude);
      }
      canvas.drawRect(rect, Paint()..shader = shader);
    }
    // The dark theme uses light foreground text, including unboxed AI replies.
    if (dark) canvas.drawRect(rect, Paint()..color = const Color(0xb0092638));
  }

  void _fallback(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xffa5e4ff), Color(0xff7cd4fa)],
        ).createShader(rect),
    );
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x59ffffff);
    for (double x = 0; x < size.width; x += 64) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (double y = 0; y < size.height; y += 64) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
    p.strokeWidth = 2.4;
    for (final wave in state._waves) {
      if (wave.age >= 3.4) continue;
      p.color = Colors.white.withValues(
        alpha: (1 - wave.age / 3.4) * .48 * wave.strength,
      );
      canvas.drawCircle(
        wave.center.scale(size.width, size.height),
        wave.age * 210,
        p,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PoolPainter old) =>
      old.state != state || old.dark != dark;
}
