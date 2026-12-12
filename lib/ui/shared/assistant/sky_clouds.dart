part of 'sky_scene.dart';

class _Puff {
  _Puff(this.base, this.radius);
  final Offset base;
  final double radius;
  Offset drift = Offset.zero, velocity = Offset.zero;
}

class _Cloud {
  _Cloud(this.layer, math.Random rng, int index, int countInLayer) {
    final r = rng.nextDouble;
    scale = const [.65, .95, 1.30][layer] + r() * (layer == 0 ? .35 : .45);
    speed = const [.14, .28, .46][layer] + r() * const [.10, .16, .22][layer];
    band = const [.06, .14, .64][layer] + r() * const [.26, .44, .28][layer];
    alpha = const [.52, .78, .88][layer];
    position = (index + .18 + .64 * r()) / countInLayer;
    final count = 6 + rng.nextInt(4);
    for (var i = 0; i < count; i++) {
      final t = i / (count - 1) * 2 - 1;
      final arch = math.cos(t * math.pi / 2);
      puffs.add(
        _Puff(
          Offset(t * 88 + (r() - .5) * 24, -arch * 26 + (r() - .5) * 14) *
              scale,
          (38 + arch * 34 + r() * 18) * scale,
        ),
      );
    }
  }
  final int layer;
  late final double scale, speed, band, alpha;
  late double position;
  final puffs = <_Puff>[];
  Offset center(Size size) => Offset(
    position * (size.width + 480 * scale) - 240 * scale,
    size.height * band,
  );
}

class _Trail {
  _Trail(this.point, double scale, math.Random rng)
    : radius = 1.8 * scale,
      growth = (.042 + rng.nextDouble() * .025) * scale,
      drift = Offset(
        .12 + rng.nextDouble() * .14,
        (rng.nextDouble() - .5) * .12,
      ),
      decay = .0022 + rng.nextDouble() * .0008;
  Offset point;
  double radius, life = 1;
  final double growth, decay;
  final Offset drift;
}

class _Plane {
  _Plane(this.point, this.angle, this.speed, this.scale, this.turn);
  Offset point;
  double angle;
  final double speed, scale, turn;
  bool flying = true;
  final trail = <_Trail>[];
}

class _SkyWorld {
  final rng = math.Random();
  late final clouds = [
    for (final (layer, count) in const [4, 5, 3].indexed)
      for (var i = 0; i < count; i++) _Cloud(layer, rng, i, count),
  ];
  final planes = <_Plane>[];
  Size size = Size.zero;
  Offset? pointer;
  Offset velocity = Offset.zero;
  int frame = 0;
  double breeze = 0, target = 0;
  bool recording = false;
  final bright = _texture(0xf5ffffff, 0x6bf4faff);
  final shadow = _texture(0x85c4e2fa, 0x24b0d6f8);
  final vapor = _texture(0xebffffff, 0x4debf7ff);
  static ui.Image _texture(int inner, int middle) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 128, 128),
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(64, 64),
          64,
          [Color(inner), Color(middle), const Color(0x00ffffff)],
          const [0, .52, 1],
          TileMode.clamp,
          null,
          const Offset(58.88, 53.76),
          4,
        ),
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(128, 128);
    picture.dispose();
    return image;
  }

  void dispose() {
    bright.dispose();
    shadow.dispose();
    vapor.dispose();
  }

  void move(Offset p) {
    velocity = pointer == null ? Offset.zero : p - pointer!;
    pointer = p;
  }

  void reset() {
    pointer = null;
    velocity = Offset.zero;
    planes.clear();
    breeze = target = 0;
    for (final cloud in clouds) {
      for (final puff in cloud.puffs) {
        puff.velocity = puff.drift = Offset.zero;
      }
    }
  }

  void launch(Size bounds, [Offset? button]) {
    final r = rng.nextDouble;
    final turn = (r() - .5) * .00055;
    if (button != null) {
      // At a right-aligned send button the original heading would leave a phone
      // in a few frames. Mirror the climb to give the trail room to disperse.
      final climb = (bounds.width < 520 ? .58 : .34) + r() * .14;
      final angle = bounds.width - button.dx < 180 ? math.pi + climb : -climb;
      planes.add(_Plane(button, angle, 4.6 + r() * .8, .92, turn));
      target = .92;
    } else {
      final left = r() > .25;
      planes.add(
        _Plane(
          Offset(
            left ? -40 : bounds.width + 40,
            bounds.height * (.28 + r() * .34),
          ),
          left ? -.22 - r() * .22 : math.pi + .18 + r() * .18,
          2.8 + r() * 1.1,
          .68 + r() * .24,
          turn,
        ),
      );
    }
  }

  Offset _push(Offset point, double radius, double force, double drag) {
    if (pointer == null) return Offset.zero;
    final delta = point - pointer!;
    final d = delta.distance;
    if (d <= 1 || d >= radius) return Offset.zero;
    return delta * (force * (1 - d / radius) / d) + velocity * drag;
  }

  void step() {
    if (size.isEmpty) return;
    frame++;
    if (frame == 42 || (frame % 1080 == 0 && planes.length < 2)) launch(size);
    target = math.max(recording ? .55 : 0.0, target - .008);
    breeze += (target - breeze) * .08;
    velocity *= .85;
    final wind = 1 + breeze * 1.35;
    for (final cloud in clouds) {
      cloud.position =
          (cloud.position +
              cloud.speed * wind / (size.width + 480 * cloud.scale)) %
          1;
      final base = cloud.center(size);
      for (final p in cloud.puffs) {
        p.velocity =
            (p.velocity +
                _push(
                  base + p.base + p.drift,
                  145 + p.radius * .5,
                  .405,
                  .015,
                ) -
                p.drift * .012) *
            .92;
        p.drift += p.velocity;
      }
    }
    for (final plane in planes) {
      if (plane.flying) {
        plane.angle += plane.turn;
        final dir = Offset.fromDirection(plane.angle);
        plane.point += dir * plane.speed;
        for (final side in [-1, 1]) {
          final engine =
              plane.point -
              dir * (6 * plane.scale) +
              Offset(-dir.dy, dir.dx) * (3.2 * plane.scale * side);
          plane.trail.add(_Trail(engine, plane.scale, rng));
        }
        plane.flying = (Offset.zero & size).inflate(120).contains(plane.point);
      }
      for (var i = 0; i < plane.trail.length; i++) {
        final p = plane.trail[i];
        p.point += Offset(
          p.drift.dx * wind,
          p.drift.dy + math.sin(frame * .016 * 1.4 + i * .1) * .05,
        );
        p.point += _push(p.point, 90, .85, .06);
        p.radius += p.growth;
        p.life -= p.decay;
      }
      plane.trail.removeWhere((p) => p.life <= 0);
    }
    planes.removeWhere((p) => !p.flying && p.trail.isEmpty);
  }
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.world, this.morning, Listenable repaint)
    : super(repaint: repaint);
  final _SkyWorld world;
  final bool morning;
  static const src = Rect.fromLTWH(0, 0, 128, 128);
  static final _airliner = Path()
    ..moveTo(13, 0)
    ..quadraticBezierTo(9, -1.6, 2, -1.5)
    ..lineTo(-4.5, -10.5)
    ..lineTo(-6.8, -10.2)
    ..lineTo(-3.2, -1.5)
    ..lineTo(-9.5, -1.1)
    ..lineTo(-12.2, -4.4)
    ..lineTo(-13.4, -4.2)
    ..lineTo(-11.4, 0)
    ..lineTo(-13.4, 4.2)
    ..lineTo(-12.2, 4.4)
    ..lineTo(-9.5, 1.1)
    ..lineTo(-3.2, 1.5)
    ..lineTo(-6.8, 10.2)
    ..lineTo(-4.5, 10.5)
    ..lineTo(2, 1.5)
    ..quadraticBezierTo(9, 1.6, 13, 0)
    ..close();

  @override
  void paint(Canvas c, Size size) {
    world.size = size;
    if (size.isEmpty) return;
    final box = Offset.zero & size;
    c.save();
    c.clipRect(box);
    c.drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, size.height),
          morning
              ? const [
                  Color(0xff7abdf6),
                  Color(0xffc2e2fd),
                  Color(0xffeff7ff),
                  Color(0xfffcfdfe),
                ]
              : const [
                  Color(0xff4da4f4),
                  Color(0xff9fd2fc),
                  Color(0xffe7f4ff),
                  Color(0xfff7fbff),
                ],
          const [0, .44, .78, 1],
        ),
    );
    final paint = Paint()..filterQuality = FilterQuality.low;
    for (final cloud in world.clouds) {
      if (cloud.layer != 2) _cloud(c, cloud, size, paint);
    }
    for (final plane in world.planes.reversed) {
      for (final p in plane.trail.reversed) {
        final radius = p.radius * (1.2 + (1 - p.life) * 2.1);
        final dst = Rect.fromCircle(center: p.point, radius: radius);
        if (!dst.overlaps(box)) continue;
        paint.color = Colors.white.withValues(
          alpha: math.pow(p.life, 1.35) * .56,
        );
        c.drawImageRect(world.vapor, src, dst, paint);
      }
      if (plane.flying) {
        c.save();
        c.translate(plane.point.dx, plane.point.dy);
        c.rotate(plane.angle);
        c.scale(plane.scale);
        c.drawPath(
          _airliner,
          Paint()
            ..color = const Color(0xd9ffffff)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
        c.drawPath(_airliner, Paint()..color = Colors.white);
        c.drawLine(
          const Offset(10, 0),
          const Offset(-11, 0),
          Paint()
            ..color = const Color(0xa67dc6fa)
            ..strokeWidth = .7,
        );
        c.restore();
      }
    }
    for (final cloud in world.clouds) {
      if (cloud.layer == 2) _cloud(c, cloud, size, paint);
    }
    c.drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(size.width * .86, size.height * .12),
          math.sqrt(
            math.pow(size.width * .86, 2) + math.pow(size.height * .88, 2),
          ),
          const [Color(0x94fffdf2), Color(0x2efffcee), Color(0x00fffcee)],
          const [0, .28, .56],
        ),
    );
    c.translate(size.width * .5, size.height);
    c.scale(size.width * .80, size.height * .42);
    c.drawRect(
      const Rect.fromLTWH(-1, -1, 2, 1),
      Paint()
        ..shader = ui.Gradient.radial(Offset.zero, .72, const [
          Color(0xa6ffffff),
          Color(0x00ffffff),
        ]),
    );
    c.restore();
  }

  void _cloud(Canvas c, _Cloud cl, Size size, Paint paint) {
    final center = cl.center(size);
    for (final shade in [true, false]) {
      paint.color = Colors.white.withValues(
        alpha: cl.alpha * (shade ? .65 : 1),
      );
      for (final p in cl.puffs) {
        final pos = center + p.base + p.drift;
        final radius = p.radius * (shade ? 1.05 : 1);
        final rect = Rect.fromLTWH(
          pos.dx - radius,
          pos.dy - radius + (shade ? 10 * cl.scale : 0),
          radius * 2,
          radius * 1.85,
        );
        if (rect.overlaps(Offset.zero & size)) {
          c.drawImageRect(
            shade ? world.shadow : world.bright,
            src,
            rect,
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_SkyPainter old) =>
      old.morning != morning || world != old.world;
}
