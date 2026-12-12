part of 'amalfi_composer_surface.dart';

class _Particle {
  _Particle(this.x, this.phase, this.speed, {this.depth = 0, this.radius = 0});
  double x, phase, depth;
  final double speed, radius;
}

class _Drop {
  _Drop(
    this.x,
    this.y,
    this.vx,
    this.vy,
    this.radius, {
    required this.fromMouse,
  });
  final bool fromMouse;
  double x, y, vy;
  final double vx, radius;
  double life = 1;
}

class _Surge {
  _Surge(this.start);
  final Duration start;
  double progress = -.14;
  int next = 0;
}

class _WaterMotion extends ChangeNotifier {
  static const last = 107;
  final _height = Float32List(last + 1);
  final _velocity = Float32List(last + 1);
  final _left = Float32List(last + 1);
  final _right = Float32List(last + 1);
  final front = Float32List(last + 1);
  final back = Float32List(last + 1);
  final slope = Float32List(last + 1);
  final _random = math.Random();
  late final glints = List.generate(
    12,
    (i) => _Particle(
      .06 + i / 11 * .88 + (_random.nextDouble() - .5) * .035,
      _random.nextDouble() * 2 * math.pi,
      .028 + _random.nextDouble() * .032,
    ),
  );
  late final bubbles = List.generate(
    16,
    (_) => _Particle(
      .04 + _random.nextDouble() * .92,
      _random.nextDouble() * 2 * math.pi,
      .0045 + _random.nextDouble() * .0055,
      depth: .22 + _random.nextDouble() * .68,
      radius: .85 + _random.nextDouble() * 1.4,
    ),
  );
  final drops = <_Drop>[];
  final _waves = <_Surge>[];
  double time = 0, energy = 0, _target = 0;
  Size _size = Size.zero;
  Duration _now = Duration.zero;
  Duration _lastSplash = Duration.zero;
  bool _intro = true;
  double? _lastX;
  double? _mouseOrigin;
  Duration _mouseStart = Duration.zero;
  double _mouseX = 0;
  void leave() {
    _lastX = null;
    _mouseOrigin = null;
  }

  void energize(double level) => _target = math.max(_target, level);

  void type() {
    _target = math.min(.85, _target + .16);
    if (_random.nextDouble() < .45) {
      _splash(64 + _random.nextDouble() * math.max(60, _size.width - 128), 1.4);
    }
  }

  void send() {
    _waves.add(_Surge(_now));
    _target = .85;
  }

  void point(Offset p, Size size, bool down, {required bool mouse}) {
    if (mouse) {
      _mouseMove(p, size, down);
      return;
    }
    final speed = (p.dx - (_lastX ?? p.dx)).abs();
    _lastX = p.dx;
    if (!down &&
        p.dy > size.height - 36 &&
        speed > 2.5 &&
        (_now - _lastSplash).inMilliseconds > 65) {
      _lastSplash = _now;
      _splash(p.dx, math.min(3.4, 1 + speed * .075), spray: speed > 14);
      energize(.35);
    }
  }

  // Measure travel over a short window, not individual browser events.
  // A high polling rate can otherwise keep every move below the threshold.
  void _mouseMove(Offset p, Size size, bool down) {
    if (p.dy < size.height - 36 ||
        p.dy > size.height ||
        p.dx < 0 ||
        p.dx > size.width) {
      leave();
      return;
    }
    _mouseX = p.dx;
    if (down || _mouseOrigin == null) {
      _mouseOrigin = p.dx;
      _mouseStart = _now;
    }
  }

  // Sample from the frame clock so a short flick still produces a crest
  // when the last event arrived before the end of the sampling window.
  void _advanceMouse() {
    final origin = _mouseOrigin;
    if (origin == null) return;
    final elapsed = (_now - _mouseStart).inMicroseconds / 1000000;
    if (elapsed < .045) return;
    final dx = _mouseX - origin;
    if (dx.abs() < 3) {
      if (dx == 0) _mouseStart = _now;
      return;
    }
    final speed = dx.abs() / elapsed;
    final strength = (speed / 850).clamp(0.0, 1.0);
    _mouseOrigin = _mouseX;
    _mouseStart = _now;
    _splash(
      _mouseX,
      2.8 + strength * 3.8,
      spray: speed > 320,
      mouseDirection: dx.sign,
    );
    energize(.40 + .30 * strength);
  }

  void _splash(
    double x,
    double power, {
    bool spray = false,
    double mouseDirection = 0,
  }) {
    if (_size.isEmpty) return;
    final i = (x / _size.width * last).round().clamp(0, last);
    final mouse = mouseDirection != 0;
    final radius = mouse ? (_size.width < 480 ? 8 : 6) : 3;
    for (var k = -radius; k <= radius; k++) {
      if (i + k < 0 || i + k > last) continue;
      final weight = math.cos(k * math.pi / (2 * (radius + 1)));
      final impulse = power * weight * weight;
      _velocity[i + k] += impulse;
      if (mouse) {
        // Lift the surface immediately, then let the springs carry the wake.
        _height[i + k] += impulse * .8;
      }
    }
    if (spray && drops.length < 18) {
      final count = (power * .65).round().clamp(1, 3);
      for (var j = 0; j < count; j++) {
        drops.add(
          _Drop(
            x + (_random.nextDouble() - .5) * 14,
            front[i] - (mouse ? 5 : 1),
            (_random.nextDouble() - .5) * 1.3 + mouseDirection * .6,
            -((mouse ? 1.25 : .85) + _random.nextDouble() * 1.15),
            1 + _random.nextDouble() * 1.15,
            fromMouse: mouse,
          ),
        );
      }
    }
  }

  // Match requestAnimationFrame for physics and wall time for the four
  // delayed splashes. No timers survive a route change or disposal.
  void advance(Duration elapsed) {
    _now = elapsed;
    _advanceMouse();
    if (_intro && elapsed.inMilliseconds >= 450) {
      _intro = false;
      send();
    }
    for (final wave in _waves) {
      while (wave.next < 4 &&
          (_now - wave.start).inMilliseconds >= wave.next * 90) {
        final k = wave.next++;
        _splash(_size.width * (.16 + k * .22), 2.6, spray: k.isOdd);
      }
      wave.progress += .020;
    }
    _waves.removeWhere((w) => w.progress > 1.25 && w.next == 4);
    _target = math.max(0, _target - .009);
    energy += (_target - energy) * .1;
    time += .022 + energy * .016;
    _stepSprings();
    for (final d in drops) {
      d.x += d.vx;
      d.y += d.vy;
      d.vy += .09;
      d.life -= .032;
    }
    drops.removeWhere((d) => d.life <= 0 || d.y > _size.height);
    for (final b in bubbles) {
      b.depth -= b.speed;
      b.phase += .04;
      if (b.depth < .12) {
        b.depth = .88;
        b.x = .04 + _random.nextDouble() * .92;
      }
    }
    for (final g in glints) {
      g.phase += g.speed;
    }
    _profile();
    notifyListeners();
  }

  void _stepSprings() {
    for (var i = 0; i <= last; i++) {
      _velocity[i] = (_velocity[i] - .032 * _height[i]) * .945;
      _height[i] += _velocity[i];
    }
    // Preserve the order of the Float32 updates in stepSpringPhysics.
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i <= last; i++) {
        if (i > 0) {
          _left[i] = .20 * (_height[i] - _height[i - 1]);
          _velocity[i - 1] += _left[i];
        }
        if (i < last) {
          _right[i] = .20 * (_height[i] - _height[i + 1]);
          _velocity[i + 1] += _right[i];
        }
      }
      for (var i = 0; i <= last; i++) {
        if (i > 0) {
          _height[i - 1] += _left[i];
        }
        if (i < last) {
          _height[i + 1] += _right[i];
        }
      }
    }
  }

  void resize(Size size) {
    if (_size == size) return;
    _size = size;
    leave();
    _profile();
  }

  void _profile() {
    final height = _size.height;
    final t = time;
    for (var i = 0; i <= last; i++) {
      final x = i / last;
      final wing = math.pow((x - .5).abs() * 2, 1.85).toDouble();
      var surge = 0.0;
      for (final wave in _waves) {
        if (wave.progress > 1.25) continue;
        final d = (x - wave.progress) / (x > wave.progress ? .075 : .16);
        surge += 8.5 * math.exp(-d * d / 2);
      }
      final spring = (_height[i] * .55).clamp(-6.0, 8.0);
      final a =
          8.5 +
          wing * 10.5 +
          energy * 3.2 +
          math.sin(x * 7.2 - t * 1.15) * 2.1 +
          math.cos(x * 13.4 + t * .78) * 1.05 +
          math.sin(x * 3.4 - t * .55) * 1.4;
      final b =
          11.5 +
          wing * 12 +
          energy * 3.8 +
          math.sin(x * 6 + t * .92 + 1.6) * 2.3 +
          math.cos(x * 11.2 - t * .65) * 1.1;
      front[i] =
          height - math.min(height * .34, math.max(4.0, a + spring + surge));
      back[i] =
          height -
          math.min(height * .38, math.max(6.0, b + spring * .6 + surge * .72));
    }
    for (var i = 0; i <= last; i++) {
      slope[i] =
          (front[math.min(i + 1, last)] - front[math.max(i - 1, 0)]) * .5;
    }
  }

  void rest() {
    time = energy = _target = 0;
    _now = _lastSplash = Duration.zero;
    leave();
    _waves.clear();
    drops.clear();
    _height.fillRange(0, last + 1, 0);
    _velocity.fillRange(0, last + 1, 0);
    _profile();
    notifyListeners();
  }
}
