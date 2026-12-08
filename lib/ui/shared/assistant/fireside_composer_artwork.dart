part of 'fireside_composer_surface.dart';

class _FiresideScene extends ChangeNotifier {
  static const _wipeLifetime = 18.0;
  static const _maximumStamps = 160;
  static const _stampStep = 10.0;
  static const _stampMergeRadiusSquared = 100.0;
  static const _maximumBursts = 54;
  static const _glassInset = 4.5;
  final _random = math.Random(12252026);
  final _embers = <_Ember>[];
  final _bursts = <_Ember>[];
  final _stamps = <_WipeStamp>[];

  Size _size = Size.zero;
  double _time = 0;
  double energy = 0;
  double targetEnergy = 0;
  Offset? _pointer;
  Offset _pointerVelocity = Offset.zero;
  Offset? _lastWipe;
  int _introStamps = 0;

  void layout(Size size) {
    if (size == _size) return;
    if (_embers.isEmpty) {
      _size = size;
      for (var i = 0; i < 54; i++) {
        _embers.add(_newEmber(scatter: true));
      }
      return;
    }

    final delta = Offset(size.width - _size.width, size.height - _size.height);
    for (final spark in [..._embers, ..._bursts]) {
      spark.position += Offset(
        spark.position.dx >= _size.width / 2 ? delta.dx : 0,
        delta.dy,
      );
    }
    _size = size;
    _stamps.clear();
    clearPointer();
  }

  void warmUp(double target, {int burst = 0}) {
    targetEnergy = math.max(targetEnergy, math.min(target, 1));
    if (_size.isEmpty ||
        burst == 0 ||
        (burst == 2 && _random.nextDouble() >= .65)) {
      return;
    }
    for (var i = 0; i < burst; i++) {
      final left = _random.nextBool();
      final speed = .35 + _random.nextDouble() * .9;
      final x = left
          ? -10 + _random.nextDouble() * _size.width * .32
          : _size.width * .68 + _random.nextDouble() * (_size.width * .32 + 10);
      final radius = 1 + _random.nextDouble() * 1.6;
      _bursts.add(
        _Ember(
          position: Offset(x, _size.height + 2 + _random.nextDouble() * 10),
          velocity: Offset(
            (left ? -speed : speed) + (_random.nextDouble() - .5) * .6,
            -.85 - _random.nextDouble() * 1.45,
          ),
          radius: radius,
          life: 1 / (.01 + _random.nextDouble() * .012),
          core: _random.nextDouble() > .4
              ? const Color(0xFFF26636)
              : const Color(0xFFEC9E2E),
          halo: const Color(0xFFFFC05C),
          star: radius > 1.9,
        ),
      );
    }
    if (_bursts.length > _maximumBursts) {
      _bursts.removeRange(0, _bursts.length - _maximumBursts);
    }
  }

  void movePointer(Offset point) {
    if (!_FiresidePainter.particleBounds(_size).contains(point)) {
      clearPointer();
      return;
    }
    final previous = _pointer ?? point;
    _pointerVelocity = Offset(
      (point.dx - previous.dx).clamp(-24.0, 24.0),
      (point.dy - previous.dy).clamp(-24.0, 24.0),
    );
    _pointer = point;
    if ((Offset.zero & _size).deflate(_glassInset).contains(point)) {
      _introStamps = 16;
      _wipe(point, 36);
    } else {
      _lastWipe = null;
    }
  }

  void clearPointer() {
    _pointer = null;
    _pointerVelocity = Offset.zero;
    _lastWipe = null;
  }

  void clearMotion() {
    clearPointer();
    _stamps.clear();
    _bursts.clear();
    energy = 0;
    targetEnergy = 0;
    _introStamps = 16;
  }

  void _wipe(Offset point, double radius) {
    final previous = _lastWipe;
    if (previous == null) {
      _addStamp(point, radius);
    } else {
      final distance = (point - previous).distance;
      final steps = (distance / _stampStep).ceil().clamp(1, 18);
      for (var i = 1; i <= steps; i++) {
        _addStamp(Offset.lerp(previous, point, i / steps)!, radius);
      }
    }
    _lastWipe = point;
  }

  void _addStamp(Offset point, double radius) {
    for (var i = _stamps.length - 1; i >= 0; i--) {
      final existing = _stamps[i];
      if ((existing.center - point).distanceSquared <=
          _stampMergeRadiusSquared) {
        _stamps.removeAt(i);
        _stamps.add(
          _WipeStamp(existing.center, math.max(existing.radius, radius), _time),
        );
        return;
      }
    }
    _stamps.add(_WipeStamp(point, radius, _time));
    if (_stamps.length > _maximumStamps) {
      _stamps.removeRange(0, _stamps.length - _maximumStamps);
    }
  }

  void advance(double seconds) {
    if (_size.isEmpty) return;

    // Reference parameters use 60 Hz steps. Scale their rates by elapsed time.
    final frames = math.min(seconds * 60, 3.0);
    _time += seconds;
    targetEnergy = math.max(0, targetEnergy - .0085 * frames);
    energy += (targetEnergy - energy) * (1 - math.pow(.9, frames));
    _pointerVelocity *= math.pow(.86, frames).toDouble();
    _stamps.removeWhere((stamp) => _time - stamp.time >= _wipeLifetime);

    if (_introStamps < 16 && _time >= .42 + _introStamps * .024) {
      final progress = ++_introStamps / 16;
      _wipe(
        Offset(
          _size.width - 24 - progress * 110,
          20 + math.sin(progress * math.pi) * 18,
        ),
        32,
      );
      if (_introStamps == 16) _lastWipe = null;
    }

    final drag = math.pow(.95, frames).toDouble();
    for (var i = 0; i < _embers.length; i++) {
      final ember = _embers[i];
      ember.age += frames;
      ember.swayPhase += ember.swayRate * frames;
      ember.twinklePhase += ember.twinkleRate * frames;
      _applyVortex(ember, frames);
      final naturalY = -(.34 + (ember.radius - .9) * .34) * (1 + energy * .85);
      final sway = math.sin(ember.swayPhase) * ember.swayAmplitude;
      ember.velocity =
          ember.velocity * drag +
          Offset(sway * .08 * frames, naturalY * (1 - drag));
      ember.position += (ember.velocity + Offset(sway * .35, 0)) * frames;
      if (ember.age >= ember.life ||
          ember.position.dy < -_FiresidePainter.above + 14 ||
          ember.position.dx < -_FiresidePainter.side - 20 ||
          ember.position.dx > _size.width + _FiresidePainter.side + 20) {
        _embers[i] = _newEmber();
      }
    }
    final burstDrag = math.pow(.97, frames).toDouble();
    for (final ember in _bursts) {
      ember.age += frames;
      _applyVortex(ember, frames);
      ember.velocity = ember.velocity * burstDrag + Offset(0, -.018 * frames);
      ember.position += ember.velocity * frames;
    }
    _bursts.removeWhere((spark) => spark.age >= spark.life);
    notifyListeners();
  }

  void _applyVortex(_Ember ember, double frames) {
    final pointer = _pointer;
    if (pointer == null) return;
    const radius = 115.0;
    final offset = ember.position - pointer;
    final distanceSquared = offset.distanceSquared;
    if (distanceSquared <= 4 || distanceSquared >= radius * radius) return;
    final distance = math.sqrt(distanceSquared);
    final edge = 1 - distance / radius;
    final falloff = edge * edge;
    final direction = _pointerVelocity.dx >= 0 ? 1 : -1;
    final curl =
        (.08 + math.min(.32, _pointerVelocity.distance * .018)) *
        falloff *
        direction;
    final drag = Offset(_pointerVelocity.dx * .026, _pointerVelocity.dy * .022);
    final tangent = Offset(-offset.dy, offset.dx * .7) * (curl / distance);
    ember.velocity += (drag * falloff + tangent) * frames;
  }

  _Ember _newEmber({bool scatter = false}) {
    final zone = _random.nextDouble();
    final double x;
    final double y;
    if (zone < .43) {
      x = -16 + (_random.nextDouble() - .2) * 84;
      y = _size.height - 4 + (_random.nextDouble() - .3) * 26;
    } else if (zone < .86) {
      x = _size.width + 16 - (_random.nextDouble() - .2) * 84;
      y = _size.height - 4 + (_random.nextDouble() - .3) * 26;
    } else {
      x = 40 + _random.nextDouble() * math.max(40, _size.width - 80);
      y = _size.height + 4 + _random.nextDouble() * 14;
    }
    final depth = _random.nextDouble();
    final life = 150 + _random.nextDouble() * 160;
    final age = scatter ? _random.nextDouble() * life : 0.0;
    final (core, halo) = switch (_random.nextDouble()) {
      < .32 => (const Color(0xFFF05C34), const Color(0xFFFF9256)),
      > .78 => (const Color(0xFFD8862A), const Color(0xFFFFD484)),
      _ => (const Color(0xFFEB9A30), const Color(0xFFFFC462)),
    };
    return _Ember(
      position: Offset(x, y - age * (.45 + depth * .55)),
      velocity: Offset((_random.nextDouble() - .5) * .22, -(.34 + depth * .58)),
      radius: .9 + depth * 1.65,
      age: age,
      life: life,
      core: core,
      halo: halo,
      star: depth > .72 && _random.nextDouble() > .45,
      swayPhase: _random.nextDouble() * 2 * math.pi,
      swayRate: .015 + _random.nextDouble() * .022,
      swayAmplitude: .16 + (1 - depth) * .24,
      twinklePhase: _random.nextDouble() * 2 * math.pi,
      twinkleRate: .05 + _random.nextDouble() * .08,
    );
  }

  _GlassTextures? _textures;

  _GlassTextures textures(Size size, double ratio) {
    final cached = _textures;
    if (cached != null && cached.size == size && cached.pixelRatio == ratio) {
      return cached;
    }
    cached?.dispose();
    return _textures = _GlassTextures(size, ratio);
  }

  @override
  void dispose() {
    _textures?.dispose();
    super.dispose();
  }
}

class _Ember {
  _Ember({
    required this.position,
    required this.velocity,
    required this.radius,
    required this.life,
    required this.core,
    required this.halo,
    required this.star,
    this.age = 0,
    this.swayPhase = 0,
    this.swayRate = 0,
    this.swayAmplitude = 0,
    this.twinklePhase = 0,
    this.twinkleRate = 0,
  });

  Offset position;
  Offset velocity;
  double age;
  double swayPhase;
  double twinklePhase;
  final double swayRate;
  final double swayAmplitude;
  final double twinkleRate;
  final double radius;
  final double life;
  final Color core;
  final Color halo;
  final bool star;
}

class _WipeStamp {
  const _WipeStamp(this.center, this.radius, this.time);

  final Offset center;
  final double radius;
  final double time;
}

class _FiresidePainter extends CustomPainter {
  _FiresidePainter(
    this.scene, {
    required this.focused,
    required this.highContrast,
    required this.pixelRatio,
    required this.animate,
  }) : super(repaint: scene);

  static const side = 110.0;
  static const above = 195.0;
  static const below = 85.0;
  final _FiresideScene scene;
  final bool focused;
  final bool highContrast;
  final double pixelRatio;
  final bool animate;

  static Rect particleBounds(Size size) =>
      Rect.fromLTRB(-side, -above, size.width + side, size.height + below);

  @override
  void paint(Canvas canvas, Size size) {
    final card = Rect.fromLTWH(
      0,
      0,
      size.width - 2 * side,
      size.height - above - below,
    );
    if (card.width < 28 || card.height < 28) return;
    scene.layout(card.size);
    canvas.save();
    canvas.translate(side, above);
    final energy = animate ? scene.energy : 0.0;
    if (!highContrast) _drawHearth(canvas, card, energy);
    _drawShell(canvas, card, energy);
    final glass = card.deflate(_FiresideScene._glassInset);
    final window = RRect.fromRectAndRadius(glass, const Radius.circular(24));
    canvas.drawRRect(
      window,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFFDF9), Color(0xFFFFF8EF), Color(0xFFFDF2E4)],
          stops: [0, .62, 1],
        ).createShader(glass),
    );
    if (!highContrast) _drawGlass(canvas, window);
    canvas.drawRRect(
      window.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x9EEBCAAA),
    );
    if (!highContrast) _drawRim(canvas, card, energy);
    canvas.restore();
  }

  void _drawHearth(Canvas canvas, Rect card, double energy) {
    final time = animate ? scene._time * 1000 : 0.0;
    final breath = .86 + .14 * math.sin(time * (.002 + energy * .003));
    final center = Offset(card.center.dx, card.bottom + 10);
    final width = card.width;
    final lobes = [
      (
        math.sin(time * .0009) * width * .22,
        width * (.36 + energy * .06),
        32 + energy * 16,
        const Color(0xFFF25C30),
        math.min(.45, (.20 + energy * .22) * breath),
        const Color(0xFFFFA248),
        math.min(.32, (.12 + energy * .14) * breath),
      ),
      (
        math.cos(time * .0012 + 1.4) * width * .28,
        width * (.30 + energy * .05),
        28 + energy * 13,
        const Color(0xFFFF983A),
        math.min(.42, (.18 + energy * .20) * breath),
        const Color(0xFFFFCC72),
        math.min(.28, (.10 + energy * .12) * breath),
      ),
      (
        math.sin(time * .0016 + 3.1) * width * .15,
        width * .24,
        22 + energy * 12,
        const Color(0xFFF6743E),
        math.min(.38, (.16 + energy * .18) * breath),
        const Color(0xFFFFBA62),
        math.min(.26, (.08 + energy * .10) * breath),
      ),
    ];
    for (final (x, rx, ry, inner, innerAlpha, mid, midAlpha) in lobes) {
      _ellipseGlow(
        canvas,
        center + Offset(x, 0),
        rx,
        ry,
        [
          inner.withValues(alpha: innerAlpha),
          mid.withValues(alpha: midAlpha),
          const Color(0x00FFE0B4),
        ],
        const [0, .52, 1],
      );
    }
    // The underlying CSS glow is broader than the three moving lobes.
    _ellipseGlow(
      canvas,
      Offset(card.center.dx, card.bottom - 8),
      width * .55,
      53 + energy * 10,
      [
        const Color(0xFFF46234).withValues(alpha: .28 + energy * .26),
        const Color(0xFFFFA64A).withValues(alpha: .22 + energy * .22),
        const Color(0x00FFD48A),
      ],
      const [0, .42, 1],
    );

    if (!animate) return;
    final insideCard = Rect.fromLTRB(12, 8, card.right - 12, card.bottom - 6);
    final paint = Paint();
    for (final ember in scene._embers) {
      final progress = ember.age / ember.life;
      final topFade = ((ember.position.dy + above - 12) / 56).clamp(0.0, 1.0);
      final fadeIn = math.min(1.0, progress / .14);
      final fadeOut = 1 - math.max(0.0, (progress - .58) / .42);
      final twinkle = .68 + .32 * math.sin(ember.twinklePhase);
      final alpha = fadeIn * fadeOut * topFade * twinkle * 1.05;
      if (alpha > .015 && !insideCard.contains(ember.position)) {
        _drawSpark(canvas, paint, ember, ember.radius, alpha);
      }
    }
    for (final ember in scene._bursts) {
      final remaining = 1 - ember.age / ember.life;
      _drawSpark(
        canvas,
        paint,
        ember,
        ember.radius * (.55 + remaining * .55),
        remaining * .95,
      );
    }
  }

  void _drawShell(Canvas canvas, Rect card, double energy) {
    final shell = RRect.fromRectAndRadius(card, const Radius.circular(28));
    if (!highContrast) {
      canvas.drawRRect(
        shell.shift(Offset(0, focused ? 13 : 10)).deflate(5),
        Paint()
          ..color = const Color(
            0xFFB05628,
          ).withValues(alpha: .19 + energy * .14)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, focused ? 19 : 15),
      );
      if (focused) {
        canvas.drawRRect(
          shell.inflate(2),
          Paint()..color = const Color(0x29FFA262),
        );
      }
    }
    canvas.drawRRect(
      shell,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFF9F2), Color(0xFFF8E5CF), Color(0xFFF6B27E)],
          stops: [0, .65, 1],
        ).createShader(card),
    );
    canvas.drawRRect(
      shell.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = highContrast && focused ? 2 : 1
        ..color = highContrast
            ? const Color(0xFF805138)
            : focused
            ? const Color(0x8FF07242)
            : const Color(0x85E4B890),
    );
    canvas.drawRRect(
      shell.deflate(1.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white.withValues(alpha: .9), const Color(0x00FFFFFF)],
          stops: const [0, .55],
        ).createShader(card),
    );
  }

  void _drawGlass(Canvas canvas, RRect window) {
    final glass = window.outerRect;
    final textures = scene.textures(glass.size, pixelRatio);
    canvas.save();
    canvas.clipRRect(window);
    textures.draw(canvas, textures.filigree, glass);
    final pointer = animate ? scene._pointer : null;
    if (animate) {
      for (final star in textures.stars) {
        final center = glass.topLeft + star.center;
        final beat = math.max(
          0.0,
          math.sin(star.phase + star.rate * scene._time * 60),
        );
        var glow = math.pow(beat, 4).toDouble() * .65;
        if (pointer != null) {
          glow += math.max(0.0, 1 - (pointer - center).distance / 85) * .65;
        }
        if (glow > .18) {
          _radial(canvas, center, 9, [
            const Color(0xFFFFE894).withValues(alpha: math.min(.95, glow)),
            const Color(0x00FFC65C),
          ]);
        }
      }
    }
    if (!animate || scene._stamps.isEmpty) {
      textures.draw(canvas, textures.fog, glass);
    } else {
      // Isolate the mask so dstOut only clears fog, even on a shared canvas.
      canvas.saveLayer(glass, Paint());
      textures.draw(canvas, textures.fog, glass);
      for (final stamp in scene._stamps) {
        final age = scene._time - stamp.time;
        final tail = ((_FiresideScene._wipeLifetime - age) / 2).clamp(0.0, 1.0);
        final alpha = math.exp(-age / 4.52) * tail;
        if (alpha < .01) continue;
        _radial(
          canvas,
          stamp.center,
          stamp.radius,
          [
            Colors.white.withValues(alpha: .96 * alpha),
            Colors.white.withValues(alpha: .96 * alpha),
            Colors.white.withValues(alpha: .62 * alpha),
            const Color(0x00FFFFFF),
          ],
          stops: const [0, .18, .55, 1],
          blend: BlendMode.dstOut,
        );
      }
      canvas.restore();
    }
    if (pointer != null && glass.contains(pointer)) {
      _radial(
        canvas,
        pointer,
        180,
        const [Color(0x33FFC66C), Color(0x0FFF9452), Color(0x00FF9452)],
        stops: const [0, .45, .72],
      );
    }
    canvas.restore();
  }

  void _drawRim(Canvas canvas, Rect card, double energy) {
    final bounds = Rect.fromLTWH(
      card.width * .14,
      card.bottom - 1.5,
      card.width * .72,
      2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds, const Radius.circular(1)),
      Paint()
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, .4)
        ..shader = LinearGradient(
          colors: [
            const Color(0x00FFB05C),
            const Color(0xFFFFA84C).withValues(alpha: .55 + energy * .4),
            const Color(0xFFF25830).withValues(alpha: .72 + energy * .28),
            const Color(0xFFFFA84C).withValues(alpha: .55 + energy * .4),
            const Color(0x00FFB05C),
          ],
          stops: const [0, .28, .5, .72, 1],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(covariant _FiresidePainter oldDelegate) =>
      focused != oldDelegate.focused ||
      highContrast != oldDelegate.highContrast ||
      pixelRatio != oldDelegate.pixelRatio ||
      animate != oldDelegate.animate;
}

void _drawSpark(
  Canvas canvas,
  Paint paint,
  _Ember ember,
  double radius,
  double alpha,
) {
  final center = ember.position;
  final opacity = alpha.clamp(0.0, 1.0);
  canvas.drawCircle(
    center,
    radius * 2.7,
    paint..color = ember.halo.withValues(alpha: opacity * .24),
  );
  paint.color = ember.core.withValues(alpha: opacity);
  if (ember.star) {
    final x = center.dx;
    final y = center.dy;
    final reach = radius * 1.45;
    canvas.drawPath(
      Path()
        ..moveTo(x, y - reach)
        ..quadraticBezierTo(x, y, x + reach, y)
        ..quadraticBezierTo(x, y, x, y + reach)
        ..quadraticBezierTo(x, y, x - reach, y)
        ..quadraticBezierTo(x, y, x, y - reach)
        ..close(),
      paint,
    );
  } else {
    canvas.drawCircle(center, radius, paint);
    canvas.drawCircle(
      center,
      radius * .42,
      paint..color = const Color(0xFFFFFAE8).withValues(alpha: opacity * .92),
    );
  }
}

void _radial(
  Canvas canvas,
  Offset center,
  double radius,
  List<Color> colors, {
  List<double>? stops,
  BlendMode blend = BlendMode.srcOver,
}) {
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..blendMode = blend
      ..shader = ui.Gradient.radial(center, radius, colors, stops),
  );
}

void _ellipseGlow(
  Canvas canvas,
  Offset center,
  double rx,
  double ry,
  List<Color> colors,
  List<double> stops,
) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.scale(1, ry / rx);
  _radial(canvas, Offset.zero, rx, colors, stops: stops);
  canvas.restore();
}

class _Glint {
  const _Glint(this.center, this.phase, this.rate);

  final Offset center;
  final double phase;
  final double rate;
}

class _GlassTextures {
  _GlassTextures(this.size, this.pixelRatio) {
    filigree = _bake(_paintFiligree);
    fog = _bake(_paintFog);
  }

  final Size size;
  final double pixelRatio;
  final stars = <_Glint>[];
  late final ui.Image filigree;
  late final ui.Image fog;

  ui.Image _bake(void Function(Canvas) draw) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);
    draw(canvas);
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(
        (size.width * pixelRatio).ceil(),
        (size.height * pixelRatio).ceil(),
      );
    } finally {
      picture.dispose();
    }
  }

  void draw(Canvas canvas, ui.Image texture, Rect bounds) {
    canvas.drawImageRect(
      texture,
      Rect.fromLTWH(0, 0, texture.width.toDouble(), texture.height.toDouble()),
      bounds,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  void dispose() {
    filigree.dispose();
    fog.dispose();
  }

  void _paintFiligree(Canvas canvas) {
    final width = size.width;
    final height = size.height;
    final random = math.Random(12252026);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9
      ..color = const Color(0x5CD69438);
    final rect = (Offset.zero & size).deflate(7);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(18)),
      stroke,
    );
    stroke
      ..strokeWidth = .8
      ..color = const Color(0x52DA983E);
    for (final (inset, y) in [(42.0, 13.0), (56.0, height - 13)]) {
      for (var x = inset; x + 2 < width - inset; x += 7) {
        canvas.drawLine(Offset(x, y), Offset(x + 2, y), stroke);
      }
    }
    _drawVine(canvas, const Offset(18, 18), const Offset(1, .72), 64, .52);
    _drawVine(canvas, Offset(width - 18, 18), const Offset(-1, .72), 68, .56);
    _drawVine(canvas, Offset(18, height - 18), const Offset(1, -.7), 56, .48);
    _drawVine(
      canvas,
      Offset(width - 18, height - 18),
      const Offset(-1, -.7),
      62,
      .54,
    );

    final motifs = [
      (width - 42, 28.0, 10.0, false),
      (width - 82, 20.0, 6.5, true),
      (width - 26, height * .52, 8.5, true),
      (width - 128, 26.0, 5.5, false),
      (width - 64, height - 26, 9.0, false),
      (46.0, 26.0, 8.5, false),
      (88.0, 22.0, 6.0, true),
      (30.0, height * .58, 7.5, false),
      (74.0, height - 24, 8.0, true),
      (width * .32, 20.0, 6.5, false),
      (width * .50, 18.0, 7.5, true),
      (width * .68, 22.0, 6.5, false),
      (width * .42, height - 20, 5.5, false),
      (width * .62, height - 19, 6.5, false),
    ];
    for (final (x, y, radius, hexagon) in motifs) {
      final center = Offset(x, y);
      canvas.save();
      canvas.translate(x, y);
      if (hexagon) {
        _drawHexagon(canvas, radius * 1.15);
      } else {
        canvas.rotate(random.nextDouble() * .3);
        _drawStar(canvas, radius);
      }
      canvas.restore();
      stars.add(
        _Glint(
          center,
          random.nextDouble() * math.pi * 2,
          .03 + random.nextDouble() * .03,
        ),
      );
    }
    final paint = Paint();
    final count = math.min(260, (width * .36).floor());
    for (var i = 0; i < count; i++) {
      final x = 10 + random.nextDouble() * (width - 20);
      final y = 8 + random.nextDouble() * (height - 16);
      final edge = math.min(
        math.min(x, width - x),
        math.min(y, height - y) * 1.8,
      );
      final radius = .5 + random.nextDouble() * 1.1;
      final alpha =
          (.18 + random.nextDouble() * .45) * math.max(.25, 1 - edge / 120);
      paint.color = random.nextDouble() > .22
          ? const Color(0xFFDA9632).withValues(alpha: alpha)
          : const Color(0xFFF06C3E).withValues(alpha: alpha * .85);
      canvas.drawCircle(Offset(x, y), radius, paint);
    }
  }

  void _drawStar(Canvas canvas, double radius) {
    final paint = Paint()
      ..strokeWidth = .9
      ..color = const Color(0xADD28C2C);
    canvas.drawLine(Offset(0, -radius), Offset(0, radius), paint);
    canvas.drawLine(Offset(-radius, 0), Offset(radius, 0), paint);
    final diagonal = radius * .56;
    paint
      ..strokeWidth = .65
      ..color = const Color(0x93E09E3E);
    canvas.drawLine(
      Offset(-diagonal, -diagonal),
      Offset(diagonal, diagonal),
      paint,
    );
    canvas.drawLine(
      Offset(diagonal, -diagonal),
      Offset(-diagonal, diagonal),
      paint,
    );
    final inner = radius * .34;
    canvas.drawPath(
      Path()
        ..moveTo(0, -inner)
        ..lineTo(inner * .72, 0)
        ..lineTo(0, inner)
        ..lineTo(-inner * .72, 0)
        ..close(),
      paint..color = const Color(0xA5E4A034),
    );
  }

  void _drawHexagon(Canvas canvas, double radius) {
    final points = List<Offset>.generate(
      6,
      (i) => Offset.fromDirection(i * math.pi / 3 - math.pi / 6, radius),
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .75
      ..color = const Color(0x75CE882E);
    canvas.drawPath(Path()..addPolygon(points, true), stroke);
    for (var i = 0; i < 3; i++) {
      final point = Offset.fromDirection(i * math.pi / 3, radius * .92);
      canvas.drawLine(point, -point, stroke);
    }
    final paint = Paint()..color = const Color(0x93E8A43A);
    for (final point in points) {
      canvas.drawCircle(point, 1.1, paint);
    }
  }

  void _drawVine(
    Canvas canvas,
    Offset root,
    Offset direction,
    double length,
    double alpha,
  ) {
    final end = root + direction * length;
    final control =
        root + Offset(direction.dx * length * .55, direction.dy * length * .15);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .85
      ..color = const Color(0xFFCA8630).withValues(alpha: alpha);
    canvas.drawPath(
      Path()
        ..moveTo(root.dx, root.dy)
        ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy),
      stroke,
    );
    for (var i = 1; i <= 4; i++) {
      final t = i / 5;
      final side = i.isEven ? 1 : -1;
      final center =
          root +
          Offset(
            direction.dx * length * t + side * 4,
            direction.dy * length * (t * t * .65 + t * .35) - 3 * direction.dy,
          );
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(side * .55);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 9, height: 3.6),
        stroke,
      );
      canvas.restore();
    }
    final paint = Paint()
      ..color = const Color(0xFFE86038).withValues(alpha: alpha * .85);
    for (final point in [
      root,
      root + Offset(3.8 * direction.dx, 1.8 * direction.dy),
      root + Offset(1.6 * direction.dx, 4.2 * direction.dy),
    ]) {
      canvas.drawCircle(point, 1.45, paint);
    }
  }

  void _paintFog(Canvas canvas) {
    final random = math.Random(998877);
    final width = size.width;
    final height = size.height;
    final center = size.center(Offset.zero);
    final radius = math.max(width * .58, 1.0);
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        center,
        radius,
        const [
          Color(0xB8FFFAF3),
          Color(0xB8FFFAF3),
          Color(0xE0FEF5EA),
          Color(0xF5FAECDC),
        ],
        [0, (math.min(width, height) * .12 / radius).clamp(0.0, .54), .55, 1],
      );
    canvas.drawRect(Offset.zero & size, paint);
    for (var i = 0; i < 48; i++) {
      final center = Offset(
        random.nextDouble() * width,
        random.nextDouble() * height,
      );
      final radius = 26 + random.nextDouble() * 58;
      _radial(canvas, center, radius, [
        const Color(
          0xFFFFFDF9,
        ).withValues(alpha: .14 + random.nextDouble() * .16),
        const Color(0x00FFFBF6),
      ]);
    }

    final shadow = Paint()..color = const Color(0x29C49E7E);
    final reflection = Paint()..color = const Color(0xB8FFFFFF);
    final count = math.min(240, (width * .32).floor());
    for (var i = 0; i < count; i++) {
      double randomEdge() => math.pow(random.nextDouble(), 2.2).toDouble();
      final center = switch (i % 4) {
        0 => Offset(random.nextDouble() * width, randomEdge() * 28),
        1 => Offset(random.nextDouble() * width, height - randomEdge() * 26),
        2 => Offset(randomEdge() * 65, random.nextDouble() * height),
        _ => Offset(width - randomEdge() * 75, random.nextDouble() * height),
      };
      final radius = .65 + random.nextDouble() * 1.45;
      canvas.drawCircle(center + const Offset(0, .5), radius, shadow);
      canvas.drawCircle(
        center - Offset(radius * .2, radius * .25),
        radius * .65,
        reflection,
      );
    }
  }
}
