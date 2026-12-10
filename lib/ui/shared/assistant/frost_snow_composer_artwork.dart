part of 'frost_snow_composer_surface.dart';

class _FrostSnowScene extends ChangeNotifier {
  static const double _colStep = 2.0;
  static const int _wideTargetFlakes = 58;
  static const int _compactTargetFlakes = 28;
  static const int _maxPuffs = 90;
  static const int _maxSparkles = 24;

  final math.Random _random = math.Random(23802026);
  final List<_SnowFlake> _flakes = <_SnowFlake>[];
  final List<_SnowPuff> _puffs = <_SnowPuff>[];
  final List<_RidgeSparkle> _sparkles = <_RidgeSparkle>[];
  final List<_RidgeGlint> _ridgeGlints = <_RidgeGlint>[];

  Float32List _ridge = Float32List(0);
  Size _cardSize = Size.zero;
  double _above = _SnowOverlayPainter.defaultAbove;
  double _side = _SnowOverlayPainter.wideSide;
  bool _compact = false;
  bool _capsule = false;
  double _time = 0;
  Offset? _pointer;
  double? _lastBrushX;
  _FrostTextures? _textures;

  double get _glassInset => _compact ? 3.5 : 4.5;
  double get _maxRidgeHeight => _compact ? (_capsule ? 5.2 : 5.8) : 8.0;
  double get _ridgeBaseY => _compact ? 3.5 : 5.0;
  double get _cardInset => _capsule ? 28.0 : 15.0;
  double get _cornerSpan => _capsule ? 24.0 : (_compact ? 20.0 : 24.0);
  int get _targetFlakes => _compact ? _compactTargetFlakes : _wideTargetFlakes;

  double get maxRidgeHeight {
    double best = 0;
    for (int i = 0; i < _ridge.length; i++) {
      if (_ridge[i] > best) best = _ridge[i];
    }
    return best;
  }

  double ridgeHeightAt(double cardLocalX) {
    if (_ridge.isEmpty) return 0;
    final int col = ((cardLocalX + _side) / _colStep).round().clamp(
      0,
      _ridge.length - 1,
    );
    return _ridge[col];
  }

  double get _overlayWidth => _cardSize.width + _side * 2;

  void layout(
    Size cardSize,
    double above, {
    required double side,
    required bool compact,
    required bool capsule,
  }) {
    final bool sizeChanged = cardSize != _cardSize;
    final bool aboveChanged = (above - _above).abs() > 0.5;
    final bool modeChanged =
        (side - _side).abs() > 0.1 ||
        compact != _compact ||
        capsule != _capsule;
    if (!sizeChanged && !aboveChanged && !modeChanged) return;

    final Float32List previousRidge = _ridge;
    final bool firstLayout = _flakes.isEmpty;
    _cardSize = cardSize;
    _above = above;
    _side = side;
    _compact = compact;
    _capsule = capsule;

    final int cols = (_overlayWidth / _colStep).ceil() + 1;
    final Float32List nextRidge = Float32List(cols);
    if (previousRidge.isNotEmpty) {
      for (int i = 0; i < cols; i++) {
        final int src = ((i / cols) * previousRidge.length).floor().clamp(
          0,
          previousRidge.length - 1,
        );
        final double env = _envelopeAtOverlayX(i * _colStep);
        nextRidge[i] = math.min(env, previousRidge[src]);
      }
    }
    _ridge = nextRidge;

    if (firstLayout) {
      _seedSnowRidge(0.88);
      _initFlakes();
    } else {
      _syncFlakeBudget();
    }
    _initRidgeGlints();
  }

  double _envelopeAtOverlayX(double ox) {
    final double leftStart = _side + _cardInset;
    final double rightEnd = _side + _cardSize.width - _cardInset;
    if (ox < leftStart || ox > rightEnd) return 0;

    double edgeFactor = 1.0;
    final double distLeft = ox - leftStart;
    final double distRight = rightEnd - ox;
    if (distLeft < _cornerSpan) {
      edgeFactor = math.sin((distLeft / _cornerSpan) * math.pi * 0.5);
    } else if (distRight < _cornerSpan) {
      edgeFactor = math.sin((distRight / _cornerSpan) * math.pi * 0.5);
    }

    final double organicWave =
        0.91 +
        0.05 * math.sin(ox * 0.017 + 0.8) +
        0.04 * math.cos(ox * 0.039 - 0.5);
    return _maxRidgeHeight * edgeFactor * organicWave;
  }

  void _seedSnowRidge(double fillRatio) {
    for (int i = 0; i < _ridge.length; i++) {
      _ridge[i] = _envelopeAtOverlayX(i * _colStep) * fillRatio;
    }
  }

  void _initRidgeGlints() {
    _ridgeGlints.clear();
    final double usableWidth = math.max(
      20,
      _cardSize.width - (_cardInset * 2 + 18),
    );
    final int count = (_overlayWidth / 26).floor().clamp(6, 40);
    for (int i = 0; i < count; i++) {
      final double ox =
          _side + _cardInset + 9 + _random.nextDouble() * usableWidth;
      _ridgeGlints.add(
        _RidgeGlint(
          overlayX: ox,
          phase: _random.nextDouble() * math.pi * 2,
          speed: 0.025 + _random.nextDouble() * 0.035,
          offsetY: 0.25 + _random.nextDouble() * 0.5,
        ),
      );
    }
  }

  void _initFlakes() {
    _flakes.clear();
    for (int i = 0; i < _targetFlakes; i++) {
      _flakes.add(_newFlake(scatterY: true));
    }
  }

  void _syncFlakeBudget() {
    if (_flakes.length > _targetFlakes) {
      _flakes.removeRange(_targetFlakes, _flakes.length);
    }
    while (_flakes.length < _targetFlakes) {
      _flakes.add(_newFlake(scatterY: true));
    }
    for (final _SnowFlake f in _flakes) {
      if (f.overlayX > _overlayWidth + 6) {
        f.overlayX = _random.nextDouble() * _overlayWidth;
      }
      if (f.y < -_above - 20) {
        f.y =
            -_above +
            _random.nextDouble() * math.max(16, _above + _ridgeBaseY - 8);
      }
    }
  }

  _SnowFlake _newFlake({bool scatterY = false}) {
    final double depth = _random.nextDouble();
    final double y = scatterY
        ? -_above +
              _random.nextDouble() * math.max(20, _above + _ridgeBaseY - 8)
        : -_above - 4 - _random.nextDouble() * 16;
    return _SnowFlake(
      overlayX: _random.nextDouble() * _overlayWidth,
      y: y,
      radius: (_compact ? 0.6 : 0.65) + depth * (_compact ? 1.25 : 1.45),
      vy: (_compact ? 0.22 : 0.24) + depth * (_compact ? 0.44 : 0.52),
      swayAmp: 0.14 + (1 - depth) * 0.22,
      swayFreq: 0.008 + _random.nextDouble() * 0.012,
      phase: _random.nextDouble() * math.pi * 2,
      alpha: 0.26 + depth * (_compact ? 0.60 : 0.66),
      depth: depth,
      tint: _random.nextDouble() > 0.72
          ? const Color(0xFFD7ECFF)
          : const Color(0xFFF6FAFF),
    );
  }

  void handlePointer(
    Offset cardLocalPoint, {
    required bool isTap,
    bool allowRidge = true,
  }) {
    if (_cardSize.isEmpty) return;
    final Rect glassRect = (Offset.zero & _cardSize).deflate(_glassInset);
    _pointer = glassRect.contains(cardLocalPoint) ? cardLocalPoint : null;

    if (!allowRidge) {
      _lastBrushX = null;
      return;
    }

    // Top snow ridge interactive strip (matches HTML's 20px ridge band,
    // slightly taller upward tolerance for mobile thumb swipes).
    final bool onRidge =
        cardLocalPoint.dx >= _cardInset &&
        cardLocalPoint.dx <= _cardSize.width - _cardInset &&
        cardLocalPoint.dy >= -16 &&
        cardLocalPoint.dy <= 14;
    if (onRidge) {
      final double ox = cardLocalPoint.dx + _side;
      final double vx = isTap || _lastBrushX == null ? 0.0 : ox - _lastBrushX!;
      _lastBrushX = ox;
      _brushRidge(
        ox,
        vx: vx,
        radius: isTap ? (_compact ? 28.0 : 36.0) : (_compact ? 22.0 : 26.0),
        power: isTap ? 1.5 : 0.9,
      );
    } else {
      _lastBrushX = null;
    }
  }

  void clearPointer() {
    _pointer = null;
    _lastBrushX = null;
  }

  void scatterOnSend() {
    if (_cardSize.isEmpty || _ridge.isEmpty) return;
    final double margin = _cardInset + (_compact ? 14 : 22);
    final double startX = _side + margin;
    final double endX = _side + _cardSize.width - margin;
    final double step = _compact ? 56.0 : 84.0;
    for (double ox = startX; ox < endX; ox += step) {
      _brushRidge(
        ox,
        vx: (_random.nextDouble() - 0.5) * 6,
        radius: _compact ? 16 : 20,
        power: 0.45,
      );
    }
  }

  void _brushRidge(
    double overlayX, {
    required double vx,
    required double radius,
    required double power,
  }) {
    if (_ridge.isEmpty) return;
    final int startCol = ((overlayX - radius) / _colStep).floor().clamp(
      0,
      _ridge.length - 1,
    );
    final int endCol = ((overlayX + radius) / _colStep).ceil().clamp(
      0,
      _ridge.length - 1,
    );
    double displaced = 0;
    for (int c = startCol; c <= endCol; c++) {
      final double dist = (c * _colStep - overlayX).abs();
      if (dist < radius) {
        final double falloff = math.cos((dist / radius) * math.pi * 0.5);
        final double carve = falloff * falloff * 1.9 * power;
        final double removed = math.min(_ridge[c], carve);
        _ridge[c] = math.max(0.0, _ridge[c] - removed);
        displaced += removed;
      }
    }

    if (displaced > 0.25) {
      final int puffCount = (displaced * 1.15).floor().clamp(3, 14);
      final int baseCol = (overlayX / _colStep).round().clamp(
        0,
        _ridge.length - 1,
      );
      final double surfaceY = _ridgeBaseY - _ridge[baseCol];
      for (int i = 0; i < puffCount; i++) {
        _puffs.add(
          _SnowPuff(
            overlayX: overlayX + (_random.nextDouble() - 0.5) * 18,
            y: surfaceY - _random.nextDouble() * 3,
            vx:
                (vx * 0.16).clamp(-3.2, 3.2) +
                (_random.nextDouble() - 0.5) * 1.5,
            vy: -(0.7 + _random.nextDouble() * 1.85),
            radius: 0.7 + _random.nextDouble() * 1.35,
            decay: 0.016 + _random.nextDouble() * 0.018,
          ),
        );
      }
      if (_puffs.length > _maxPuffs) {
        _puffs.removeRange(0, _puffs.length - _maxPuffs);
      }
    }
  }

  void advance(double seconds) {
    if (_cardSize.isEmpty) return;
    final double frames = math.min(seconds * 60, 3.0);
    _time += seconds;

    final double windBase = math.sin(_time * 0.35) * 0.12;
    for (int i = 0; i < _flakes.length; i++) {
      final _SnowFlake f = _flakes[i];
      f.phase += f.swayFreq * frames;
      f.overlayX += (windBase + math.sin(f.phase) * f.swayAmp) * frames;
      f.y += f.vy * frames;

      if (f.overlayX < -8) f.overlayX = _overlayWidth + 6;
      if (f.overlayX > _overlayWidth + 8) f.overlayX = -6;

      final int col = (f.overlayX / _colStep).round();
      final double env = _envelopeAtOverlayX(f.overlayX);
      final double currentH = col >= 0 && col < _ridge.length
          ? _ridge[col]
          : 0.0;
      final double landingY = _ridgeBaseY - currentH;

      if (env > 0.3 && f.y >= landingY && f.y <= _ridgeBaseY + 6) {
        final double deposit = 0.14 + f.depth * 0.24;
        for (int offset = -3; offset <= 3; offset++) {
          final int tc = col + offset;
          if (tc >= 0 && tc < _ridge.length) {
            final double weight = 1 - offset.abs() / 4.0;
            final double targetEnv = _envelopeAtOverlayX(tc * _colStep);
            _ridge[tc] = math.min(targetEnv, _ridge[tc] + deposit * weight);
          }
        }
        if (f.depth > 0.55 && _sparkles.length < _maxSparkles) {
          _sparkles.add(_RidgeSparkle(overlayX: f.overlayX, y: landingY));
        }
        _flakes[i] = _newFlake();
        continue;
      }

      if (f.y > _ridgeBaseY + 14) {
        _flakes[i] = _newFlake();
      }
    }

    // Neighborhood smoothing relaxation for soft snowdrift curves.
    final double relax = 1 - math.pow(0.86, frames).toDouble();
    for (int i = 1; i < _ridge.length - 1; i++) {
      final double avg = (_ridge[i - 1] + _ridge[i] * 2 + _ridge[i + 1]) * 0.25;
      final double env = _envelopeAtOverlayX(i * _colStep);
      _ridge[i] = math.min(env, _ridge[i] * (1 - relax) + avg * relax);
    }

    final double puffDrag = math.pow(0.96, frames).toDouble();
    for (int i = _puffs.length - 1; i >= 0; i--) {
      final _SnowPuff p = _puffs[i];
      p.overlayX += p.vx * frames;
      p.y += p.vy * frames;
      p.vx *= puffDrag;
      p.vy += 0.045 * frames;
      p.life -= p.decay * frames;
      if (p.life <= 0) {
        _puffs.removeAt(i);
      }
    }

    for (int i = _sparkles.length - 1; i >= 0; i--) {
      _sparkles[i].life -= 0.05 * frames;
      if (_sparkles[i].life <= 0) {
        _sparkles.removeAt(i);
      }
    }

    for (final _RidgeGlint g in _ridgeGlints) {
      g.phase += g.speed * frames;
    }

    notifyListeners();
  }

  _FrostTextures textures(
    Size glassSize,
    double ratio, {
    required bool compact,
  }) {
    final _FrostTextures? cached = _textures;
    if (cached != null &&
        cached.size == glassSize &&
        cached.pixelRatio == ratio &&
        cached.compact == compact) {
      return cached;
    }
    cached?.dispose();
    return _textures = _FrostTextures(glassSize, ratio, compact: compact);
  }

  @override
  void dispose() {
    _textures?.dispose();
    super.dispose();
  }
}

class _SnowFlake {
  _SnowFlake({
    required this.overlayX,
    required this.y,
    required this.radius,
    required this.vy,
    required this.swayAmp,
    required this.swayFreq,
    required this.phase,
    required this.alpha,
    required this.depth,
    required this.tint,
  });

  double overlayX;
  double y;
  double phase;
  final double radius;
  final double vy;
  final double swayAmp;
  final double swayFreq;
  final double alpha;
  final double depth;
  final Color tint;
}

class _SnowPuff {
  _SnowPuff({
    required this.overlayX,
    required this.y,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.decay,
  });

  double overlayX;
  double y;
  double vx;
  double vy;
  double life = 1.0;
  final double radius;
  final double decay;
}

class _RidgeSparkle {
  _RidgeSparkle({required this.overlayX, required this.y});

  final double overlayX;
  final double y;
  double life = 1.0;
}

class _RidgeGlint {
  _RidgeGlint({
    required this.overlayX,
    required this.phase,
    required this.speed,
    required this.offsetY,
  });

  final double overlayX;
  double phase;
  final double speed;
  final double offsetY;
}

/// Paints the dark obsidian outer frame, inner frosted glass card, pre-baked
/// dendritic frost ferns, snow-dust stippling, twinkling ice shimmers, frost
/// rim sheen, and cool pointer glint behind the input controls.
class _FrostCardPainter extends CustomPainter {
  _FrostCardPainter(
    this.scene, {
    required this.focused,
    required this.highContrast,
    required this.pixelRatio,
    required this.animate,
    required this.compact,
    required this.capsule,
  }) : super(repaint: scene);

  static const double wideShadowMargin = 20.0;
  static const double wideShadowBottom = 26.0;
  static const double compactShadowMargin = 14.0;
  static const double compactShadowBottom = 16.0;

  final _FrostSnowScene scene;
  final bool focused;
  final bool highContrast;
  final double pixelRatio;
  final bool animate;
  final bool compact;
  final bool capsule;

  @override
  void paint(Canvas canvas, Size size) {
    final double shadowMargin = compact
        ? compactShadowMargin
        : wideShadowMargin;
    final double shadowBottom = compact
        ? compactShadowBottom
        : wideShadowBottom;
    final Rect card = Rect.fromLTWH(
      0,
      0,
      size.width - shadowMargin * 2,
      size.height - shadowMargin - shadowBottom,
    );
    if (card.width < 28 || card.height < 28) return;

    canvas.save();
    canvas.translate(shadowMargin, shadowMargin);

    final double outerRadius = capsule ? 28.0 : (compact ? 24.0 : 26.0);
    final double glassInset = compact ? 3.5 : 4.5;
    final double innerRadius = capsule ? 24.5 : (compact ? 20.5 : 21.0);

    final RRect outer = RRect.fromRectAndRadius(
      card,
      Radius.circular(outerRadius),
    );
    if (!highContrast) {
      canvas.drawRRect(
        outer.shift(Offset(0, compact ? 6 : 10)).deflate(3),
        Paint()
          ..color = const Color(0x9E000000)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, compact ? 12 : 18),
      );
      if (focused) {
        canvas.drawRRect(
          outer.inflate(1.5),
          Paint()
            ..color = const Color(0x14B9DAFF)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, compact ? 9 : 12),
        );
      }
    }

    // Double-layered dark outer frame.
    canvas.drawRRect(
      outer,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xF016171B), Color(0xFA0B0C0E)],
        ).createShader(card),
    );
    canvas.drawRRect(
      outer.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = highContrast && focused ? 2.0 : 1.0
        ..color = highContrast
            ? const Color(0xFFD7E6F8)
            : Colors.white.withValues(alpha: 0.08),
    );

    // Inner obsidian glass card.
    final Rect glass = card.deflate(glassInset);
    final RRect window = RRect.fromRectAndRadius(
      glass,
      Radius.circular(innerRadius),
    );
    canvas.drawRRect(
      window,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF16171B), Color(0xFF111215)],
        ).createShader(glass),
    );

    if (!highContrast) {
      _drawFrostOverlay(canvas, window);
    }

    // Inner frosted border + cool specular rim sheen.
    canvas.drawRRect(
      window.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = highContrast
            ? const Color(0xFFB8D4F4)
            : focused
            ? const Color(0x47DCECFF)
            : const Color(0x29D7E6F8),
    );

    if (!highContrast) {
      _drawFrostRimSheen(canvas, window);
    }

    canvas.restore();
  }

  void _drawFrostOverlay(Canvas canvas, RRect window) {
    final Rect glass = window.outerRect;
    final _FrostTextures textures = scene.textures(
      glass.size,
      pixelRatio,
      compact: compact,
    );
    canvas.save();
    canvas.clipRRect(window);
    textures.draw(canvas, glass);

    final Offset? pointer = animate ? scene._pointer : null;
    if (animate) {
      final Paint shimmerPaint = Paint();
      for (final _FrostShimmer s in textures.shimmers) {
        final Offset pos = glass.topLeft + s.offset;
        final double beat = math.max(
          0.0,
          math.sin(s.phase + s.speed * scene._time * 60),
        );
        double twinkle = math.pow(beat, 5).toDouble() * 0.75;
        if (pointer != null) {
          final double dist = (pointer - pos).distance;
          if (dist < 95) {
            twinkle += (1 - dist / 95) * 0.45;
          }
        }
        if (twinkle > 0.12) {
          shimmerPaint.color = const Color(
            0xFFF8FCFF,
          ).withValues(alpha: math.min(0.95, twinkle));
          canvas.drawRect(
            Rect.fromLTWH(pos.dx, pos.dy, s.size, s.size),
            shimmerPaint,
          );
        }
      }
      if (pointer != null && glass.contains(pointer)) {
        final double glowRadius = compact ? 160.0 : 260.0;
        canvas.drawCircle(
          pointer,
          glowRadius,
          Paint()
            ..shader = ui.Gradient.radial(
              pointer,
              glowRadius,
              const <Color>[Color(0x13DAECFF), Color(0x00DAECFF)],
              const <double>[0.0, 0.62],
            ),
        );
      }
    }
    canvas.restore();
  }

  void _drawFrostRimSheen(Canvas canvas, RRect window) {
    final Rect rect = window.outerRect;
    // Right & top-right icy edge sheen + subtle bottom-left highlight.
    canvas.save();
    canvas.clipRRect(window);
    canvas.drawRRect(
      window.deflate(1.0),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..shader = const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: <Color>[
            Color(0x6BEBF5FF),
            Color(0x28DCECFD),
            Color(0x14DCECFD),
            Color(0x3CDCECFD),
          ],
          stops: <double>[0.0, 0.32, 0.72, 1.0],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FrostCardPainter oldDelegate) =>
      focused != oldDelegate.focused ||
      highContrast != oldDelegate.highContrast ||
      pixelRatio != oldDelegate.pixelRatio ||
      animate != oldDelegate.animate ||
      compact != oldDelegate.compact ||
      capsule != oldDelegate.capsule;
}

/// Paints the localized snowfall curtain, top 1D height-field snow ridge,
/// brushed snow-dust puffs, and landing sparkles above the composer frame.
class _SnowOverlayPainter extends CustomPainter {
  _SnowOverlayPainter(
    this.scene, {
    required this.above,
    required this.side,
    required this.compact,
    required this.capsule,
    required this.animate,
  }) : super(repaint: scene);

  static const double wideSide = 18.0;
  static const double compactSide = 10.0;
  static const double defaultAbove = 116.0;
  static const double compactAbove = 64.0;
  static const double below = 12.0;

  final _FrostSnowScene scene;
  final double above;
  final double side;
  final bool compact;
  final bool capsule;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final Size cardSize = Size(
      size.width - side * 2,
      size.height - above - below,
    );
    if (cardSize.width < 28 || cardSize.height < 28) return;
    scene.layout(
      cardSize,
      above,
      side: side,
      compact: compact,
      capsule: capsule,
    );

    canvas.save();
    // Translate Y to card top (y = 0); keep X in overlay space [0..overlayWidth]
    // so height-field buckets and flakes map directly without repeated offsets.
    canvas.translate(0, above);

    final Paint paint = Paint();
    if (animate) {
      final double overlayWidth = size.width;
      final double topFadeSpan = compact ? 28.0 : 46.0;
      final double sideFadeSpan = compact ? 16.0 : 26.0;
      for (final _SnowFlake f in scene._flakes) {
        final double env = scene._envelopeAtOverlayX(f.overlayX);
        final double topFade = ((f.y + above + 4) / topFadeSpan).clamp(
          0.0,
          1.0,
        );
        final double sideDist = math.min(f.overlayX, overlayWidth - f.overlayX);
        final double sideFade = (sideDist / sideFadeSpan).clamp(0.0, 1.0);
        final double bottomFade = env > 0.3
            ? 1.0
            : (1 - ((f.y - (scene._ridgeBaseY - 12)) / 24)).clamp(0.0, 1.0);
        final double alpha = f.alpha * topFade * sideFade * bottomFade;
        if (alpha <= 0.01) continue;

        final Offset center = Offset(f.overlayX, f.y);
        paint.color = f.tint.withValues(alpha: alpha);
        canvas.drawCircle(center, f.radius, paint);

        if (f.depth > 0.72) {
          paint.color = f.tint.withValues(alpha: alpha * 0.16);
          canvas.drawCircle(center, f.radius * 2.2, paint);
        }
      }
    }

    _drawSnowRidge(canvas, size.width);

    if (animate) {
      for (final _SnowPuff p in scene._puffs) {
        final double opacity = (p.life * 0.85).clamp(0.0, 1.0);
        paint.color = const Color(0xFFECF6FF).withValues(alpha: opacity);
        canvas.drawCircle(
          Offset(p.overlayX, p.y),
          p.radius * (0.6 + p.life * 0.5),
          paint,
        );
      }
      for (final _RidgeSparkle s in scene._sparkles) {
        final double opacity = (s.life * 0.75).clamp(0.0, 1.0);
        paint.color = Colors.white.withValues(alpha: opacity);
        canvas.drawCircle(Offset(s.overlayX, s.y), 1.4, paint);
      }
    }

    canvas.restore();
  }

  void _drawSnowRidge(Canvas canvas, double overlayWidth) {
    final Float32List ridge = scene._ridge;
    if (ridge.isEmpty) return;
    final int leftCol = ((side + scene._cardInset) / 2.0).floor().clamp(
      0,
      ridge.length - 1,
    );
    final int rightCol = ((overlayWidth - side - scene._cardInset) / 2.0)
        .ceil()
        .clamp(0, ridge.length - 1);
    if (rightCol <= leftCol) return;

    double maxH = 0;
    for (int i = leftCol; i <= rightCol; i++) {
      if (ridge[i] > maxH) maxH = ridge[i];
    }
    if (maxH < 0.25) return;

    final double baseY = scene._ridgeBaseY + (compact ? 1.0 : 1.5);
    final Path fillPath = Path()..moveTo(leftCol * 2.0, baseY);
    final Path topLine = Path();
    for (int i = leftCol; i <= rightCol; i++) {
      final double x = i * 2.0;
      final double y = baseY - ridge[i];
      fillPath.lineTo(x, y);
      if (i == leftCol) {
        topLine.moveTo(x, y);
      } else {
        topLine.lineTo(x, y);
      }
    }
    fillPath
      ..lineTo(rightCol * 2.0, baseY)
      ..close();

    // Soft icy bloom beneath/above the snow cap.
    canvas.drawPath(
      fillPath.shift(const Offset(0, -1.5)),
      Paint()
        ..color = const Color(0x3DB9DCFF)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, compact ? 6 : 8),
    );

    // Plump snow ridge gradient: crisp pure snow top -> icy cool blue base.
    final Rect gradRect = Rect.fromLTRB(
      leftCol * 2.0,
      baseY - math.max(5.0, maxH),
      rightCol * 2.0,
      baseY + 1,
    );
    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xFCFAFDFF),
            Color(0xFAE8F3FD),
            Color(0xF2BAD4EC),
          ],
          stops: <double>[0.0, 0.55, 1.0],
        ).createShader(gradRect),
    );

    // Crisp bright white top ridge rim.
    canvas.drawPath(
      topLine,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0xEBFFFFFF),
    );

    if (animate) {
      final Paint glintPaint = Paint();
      for (final _RidgeGlint g in scene._ridgeGlints) {
        final int col = (g.overlayX / 2.0).round();
        if (col < 0 || col >= ridge.length) continue;
        final double h = ridge[col];
        if (h < 2.2) continue;
        final double sparkle = math
            .pow(math.max(0.0, math.sin(g.phase)), 6)
            .toDouble();
        if (sparkle > 0.15) {
          glintPaint.color = Colors.white.withValues(alpha: sparkle * 0.85);
          canvas.drawRect(
            Rect.fromLTWH(g.overlayX, baseY - h * g.offsetY, 1.3, 1.3),
            glintPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SnowOverlayPainter oldDelegate) =>
      above != oldDelegate.above ||
      side != oldDelegate.side ||
      compact != oldDelegate.compact ||
      capsule != oldDelegate.capsule ||
      animate != oldDelegate.animate;
}

class _FrostShimmer {
  const _FrostShimmer(this.offset, this.phase, this.speed, this.size);

  final Offset offset;
  final double phase;
  final double speed;
  final double size;
}

/// Offscreen-baked dendritic frost ferns + snow-dust stippling texture.
/// Baked once per card size so live frames render 1 image + 42 tiny shimmers.
class _FrostTextures {
  _FrostTextures(this.size, this.pixelRatio, {required this.compact}) {
    frost = _bake(_paintFrost);
  }

  final Size size;
  final double pixelRatio;
  final bool compact;
  final List<_FrostShimmer> shimmers = <_FrostShimmer>[];
  late final ui.Image frost;

  ui.Image _bake(void Function(Canvas) draw) {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder)..scale(pixelRatio);
    draw(canvas);
    final ui.Picture picture = recorder.endRecording();
    try {
      return picture.toImageSync(
        math.max(1, (size.width * pixelRatio).ceil()),
        math.max(1, (size.height * pixelRatio).ceil()),
      );
    } finally {
      picture.dispose();
    }
  }

  void draw(Canvas canvas, Rect bounds) {
    canvas.drawImageRect(
      frost,
      Rect.fromLTWH(0, 0, frost.width.toDouble(), frost.height.toDouble()),
      bounds,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  void dispose() {
    frost.dispose();
  }

  void _paintFrost(Canvas canvas) {
    final double w = size.width;
    final double h = size.height;
    final math.Random rand = math.Random(23802026);
    final double hScale = compact ? (h / 88.0).clamp(0.62, 1.0) : 1.0;

    // 1. Soft frosty mist glows (strongest at top-right/right, softer at bottom-left).
    _drawMist(
      canvas,
      Offset(w * 0.94, h * 0.36),
      compact ? math.min(126, w * 0.27) : math.min(250, w * 0.34),
      const <Color>[Color(0x38DAEAFB), Color(0x14BAD4EE), Color(0x00B4D2F0)],
      const <double>[0.0, 0.45, 1.0],
    );
    _drawMist(
      canvas,
      Offset(w * 0.94, h * 0.88),
      compact ? math.min(92, w * 0.19) : math.min(180, w * 0.24),
      const <Color>[Color(0x29D7E8F8), Color(0x00B4D2F0)],
      const <double>[0.0, 1.0],
    );
    _drawMist(
      canvas,
      Offset(w * 0.05, h * 0.90),
      compact ? math.min(82, w * 0.17) : math.min(155, w * 0.22),
      const <Color>[Color(0x2BD4E4F6), Color(0x0FB9D0EA), Color(0x00B4D2F0)],
      const <double>[0.0, 0.5, 1.0],
    );

    // 2. Recursive dendritic frost fern crystals along right, top-right, bottom-left.
    final int topRightSeeds = compact ? 7 : 11;
    final double topRightSpan = compact
        ? math.min(78, w * 0.21)
        : math.min(150, w * 0.21);
    for (int i = 0; i < topRightSeeds; i++) {
      final double sx =
          w - (compact ? 6 : 8) - rand.nextDouble() * topRightSpan;
      final double sy = 1 + rand.nextDouble() * 5;
      final double angle = math.pi * 0.52 + (rand.nextDouble() - 0.35) * 0.72;
      final double len =
          ((compact ? 9 : 14) + rand.nextDouble() * (compact ? 13 : 24)) *
          hScale;
      _drawFrostBranch(
        canvas,
        sx,
        sy,
        angle,
        len,
        3,
        rand,
        compact ? 0.82 : 0.9,
      );
    }

    final int rightEdgeSeeds = compact ? 8 : 12;
    for (int i = 0; i < rightEdgeSeeds; i++) {
      final double sx = w - 1;
      final double sy =
          6 + (i / rightEdgeSeeds) * (h - 12) + (rand.nextDouble() - 0.5) * 6;
      final double angle = math.pi + (rand.nextDouble() - 0.5) * 0.78;
      final double len =
          ((compact ? 10 : 15) + rand.nextDouble() * (compact ? 14 : 26)) *
          hScale;
      _drawFrostBranch(
        canvas,
        sx,
        sy,
        angle,
        len,
        3,
        rand,
        compact ? 0.78 : 0.85,
      );
    }

    final int bottomLeftSeeds = compact ? 5 : 8;
    final int fromLeftCutoff = compact ? 2 : 4;
    final double bottomLeftSpan = compact
        ? math.min(48, w * 0.13)
        : math.min(95, w * 0.13);
    for (int i = 0; i < bottomLeftSeeds; i++) {
      final bool fromLeft = i < fromLeftCutoff;
      final double sx = fromLeft
          ? 1.0
          : (compact ? 5 : 6) + rand.nextDouble() * bottomLeftSpan;
      final double sy = fromLeft
          ? h - 6 - rand.nextDouble() * (h * 0.62)
          : h - 1;
      final double angle = fromLeft
          ? (rand.nextDouble() - 0.5) * 0.65
          : -math.pi * 0.45 + (rand.nextDouble() - 0.5) * 0.65;
      final double len =
          ((compact ? 7 : 10) + rand.nextDouble() * (compact ? 10 : 17)) *
          hScale;
      _drawFrostBranch(
        canvas,
        sx,
        sy,
        angle,
        len,
        2,
        rand,
        compact ? 0.72 : 0.78,
      );
    }

    // 3. Snow dust stippling (exponential fade inward from right & bottom-left).
    final Paint dustPaint = Paint();
    final double dustAlphaScale = compact ? 0.86 : 1.0;
    final int rightDustCount = compact
        ? math.min(560, (w * 1.15).floor())
        : math.min(1350, (w * 1.65).floor());
    final double rightDustSpan = compact
        ? math.min(96, w * 0.25)
        : math.min(230, w * 0.3);
    for (int i = 0; i < rightDustCount; i++) {
      final double edgeBias = math.pow(rand.nextDouble(), 2.35).toDouble();
      final double x = w - edgeBias * rightDustSpan;
      final double y = rand.nextDouble() * h;
      final double verticalWeight = 0.72 + 0.28 * (1 - y / h);
      final double r = 0.32 + rand.nextDouble() * 0.82;
      final double alpha =
          (0.1 + rand.nextDouble() * 0.52) *
          (1 - edgeBias * 0.75) *
          verticalWeight *
          dustAlphaScale;
      dustPaint.color =
          (rand.nextDouble() > 0.35
                  ? const Color(0xFFF0F7FF)
                  : const Color(0xFFC6E0F8))
              .withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawRect(Rect.fromLTWH(x, y, r * 1.35, r * 1.35), dustPaint);
    }

    final int leftDustCount = compact
        ? math.min(210, (w * 0.45).floor())
        : math.min(520, (w * 0.68).floor());
    final double leftDustSpan = compact
        ? math.min(58, w * 0.16)
        : math.min(145, w * 0.19);
    for (int i = 0; i < leftDustCount; i++) {
      final double biasX = math.pow(rand.nextDouble(), 2.35).toDouble();
      final double biasY = math.pow(rand.nextDouble(), 1.65).toDouble();
      final double x = biasX * leftDustSpan;
      final double y = h - biasY * (h * 0.92);
      final double r = 0.32 + rand.nextDouble() * 0.76;
      final double alpha =
          (0.09 + rand.nextDouble() * 0.46) *
          (1 - biasX * 0.7) *
          (1 - biasY * 0.4) *
          dustAlphaScale;
      dustPaint.color = const Color(
        0xFFE8F3FF,
      ).withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawRect(Rect.fromLTWH(x, y, r * 1.3, r * 1.3), dustPaint);
    }

    // 4. Shimmer anchor coordinates concentrated in frosted zones.
    final int shimmerCount = compact ? 24 : 42;
    final int rightShimmerCutoff = compact ? 17 : 31;
    final double rightShimmerSpan = compact
        ? math.min(88, w * 0.22)
        : math.min(180, w * 0.24);
    final double leftShimmerSpan = compact
        ? math.min(52, w * 0.14)
        : math.min(105, w * 0.14);
    for (int i = 0; i < shimmerCount; i++) {
      final bool isRight = i < rightShimmerCutoff;
      final double x = isRight
          ? w - math.pow(rand.nextDouble(), 1.9).toDouble() * rightShimmerSpan
          : math.pow(rand.nextDouble(), 2.0).toDouble() * leftShimmerSpan;
      final double y = isRight
          ? rand.nextDouble() * h
          : h - math.pow(rand.nextDouble(), 1.5).toDouble() * (h * 0.78);
      shimmers.add(
        _FrostShimmer(
          Offset(x, y),
          rand.nextDouble() * math.pi * 2,
          0.018 + rand.nextDouble() * 0.032,
          0.8 + rand.nextDouble() * 1.1,
        ),
      );
    }
  }

  void _drawMist(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    List<double> stops,
  ) {
    if (radius <= 0) return;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = ui.Gradient.radial(center, radius, colors, stops),
    );
  }

  void _drawFrostBranch(
    Canvas canvas,
    double x,
    double y,
    double angle,
    double length,
    int depth,
    math.Random rand,
    double alphaScale,
  ) {
    if (depth <= 0 || length < 2.2) return;
    final double x2 = x + math.cos(angle) * length;
    final double y2 = y + math.sin(angle) * length;
    final Offset p1 = Offset(x, y);
    final Offset p2 = Offset(x2, y2);

    canvas.drawLine(
      p1,
      p2,
      Paint()
        ..strokeWidth = math.max(0.6, depth * 0.72)
        ..color = const Color(
          0xFFC4E0F8,
        ).withValues(alpha: (0.065 * depth * alphaScale).clamp(0.0, 1.0)),
    );
    canvas.drawLine(
      p1,
      p2,
      Paint()
        ..strokeWidth = math.max(0.32, depth * 0.24)
        ..color = const Color(0xFFEEF7FF).withValues(
          alpha: ((0.12 + depth * 0.065) * alphaScale).clamp(0.0, 1),
        ),
    );

    final int needleSteps = depth >= 3 ? 3 : 2;
    for (int s = 1; s <= needleSteps; s++) {
      final double t = s / (needleSteps + 0.6);
      final double nx = x + (x2 - x) * t;
      final double ny = y + (y2 - y) * t;
      final double needleLen =
          length * (0.42 - t * 0.14) * (0.75 + rand.nextDouble() * 0.5);
      final double spread = 0.68 + rand.nextDouble() * 0.32;
      _drawFrostBranch(
        canvas,
        nx,
        ny,
        angle + spread,
        needleLen,
        depth - 1,
        rand,
        alphaScale * 0.82,
      );
      _drawFrostBranch(
        canvas,
        nx,
        ny,
        angle - spread,
        needleLen,
        depth - 1,
        rand,
        alphaScale * 0.82,
      );
    }

    if (depth > 1 && rand.nextDouble() > 0.25) {
      final double bend = (rand.nextDouble() - 0.5) * 0.28;
      _drawFrostBranch(
        canvas,
        x2,
        y2,
        angle + bend,
        length * 0.62,
        depth - 1,
        rand,
        alphaScale * 0.78,
      );
    }
  }
}
