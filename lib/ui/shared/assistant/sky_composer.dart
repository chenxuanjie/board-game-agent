part of 'sky_scene.dart';

class SkyComposerSurface extends StatefulWidget {
  const SkyComposerSurface({
    super.key,
    required this.controller,
    required this.focused,
    required this.sendPulse,
    required this.child,
    this.recording = false,
  });
  final TextEditingController controller;
  final bool focused, recording;
  final int sendPulse;
  final Widget child;
  static const ink = Color(0xff0f2e4d),
      tool = Color(0xff476e94),
      hint = Color(0xff537999),
      cursor = Color(0xff0284c7);
  static const action = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xff2596f3), Color(0xff38bdf8), Color(0xff7dd3fc)],
    stops: [0, .6, 1],
  );
  static const shadows = [
    BoxShadow(
      color: Color(0x7a2596f3),
      offset: Offset(0, 8),
      blurRadius: 20,
      spreadRadius: -4,
    ),
  ];
  @override
  State<SkyComposerSurface> createState() => _AirState();
}

class _Wisp {
  _Wisp(this.pos, this.velocity, this.radius, this.decay, this.spark);
  Offset pos, velocity;
  double radius, life = 1;
  final double decay;
  final bool spark;
}

class _AirState extends _EffectState<SkyComposerSurface> {
  final rng = math.Random();
  final wisps = <_Wisp>[];
  final gusts = <int>[];
  double energy = 0, target = 0, clock = 0;
  Offset? pointer;
  bool hovering = false;
  bool queued = false;
  late String text;
  _SkyWorld? world;
  @override
  void initState() {
    super.initState();
    text = widget.controller.text;
    widget.controller.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    world = SkyScene._of(context)?.world;
    world?.recording = widget.recording;
  }

  @override
  void didUpdateWidget(SkyComposerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.removeListener(_changed);
      text = widget.controller.text;
      widget.controller.addListener(_changed);
    }
    world?.recording = widget.recording;
    if (!moving) return;
    if (widget.focused && !oldWidget.focused) _boost(.25);
    if (widget.sendPulse != oldWidget.sendPulse) {
      gusts.add(0);
      _boost(.92);
    }
  }

  void _boost(double value) {
    target = math.max(target, value);
    if (world != null) world!.target = math.max(world!.target, value);
  }

  void _changed() {
    if (text == widget.controller.text) return;
    text = widget.controller.text;
    if (!moving || !widget.focused || text.isEmpty) return;
    _boost(math.min(1, target + .22));
    if (queued) return;
    queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      queued = false;
      if (!mounted || !moving || text.isEmpty || !widget.focused) return;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null ||
          !box.hasSize ||
          box.size.width < 32 ||
          box.size.height < 38) {
        return;
      }
      // Use the editable's actual laid-out caret, including IME, wrapping and scroll.
      RenderEditable? editable;
      void visit(RenderObject obj) {
        if (editable != null) return;
        if (obj is RenderEditable) {
          editable = obj;
          return;
        }
        obj.visitChildren(visit);
      }

      visit(box);
      final field = editable;
      final selection = widget.controller.selection;
      if (field == null || !field.hasSize || !selection.isValid) return;
      final rect = field.getLocalRectForCaret(selection.extent);
      final p = field.localToGlobal(rect.center, ancestor: box);
      if (!p.isFinite) return;
      final origin = Offset(
        p.dx.clamp(16.0, box.size.width - 16),
        p.dy.clamp(14.0, box.size.height - 24),
      );
      final r = rng.nextDouble;
      for (var i = 0; i < 4; i++) {
        wisps.add(
          _Wisp(
            origin + Offset((r() - .5) * 6, (r() - .5) * 6),
            Offset(.45 + r() * .95, -.22 - r() * .55),
            2.2 + r() * 3.8,
            .022 + r() * .015,
            i == 0,
          ),
        );
      }
    });
  }

  @override
  void step() {
    target = math.max(widget.recording ? .55 : 0.0, target - .008);
    energy += (target - energy) * .08;
    clock += .02 * (1 + energy * .7);
    for (final w in wisps) {
      w.pos += w.velocity;
      w.velocity = Offset(w.velocity.dx * .985, w.velocity.dy);
      w.radius += .14;
      w.life -= w.decay;
    }
    wisps.removeWhere((w) => w.life <= 0);
    for (var i = 0; i < gusts.length; i++) {
      gusts[i]++;
    }
    gusts.removeWhere((age) => age > 42);
  }

  @override
  void resetEffects() {
    wisps.clear();
    gusts.clear();
    energy = target = 0;
    pointer = null;
  }

  @override
  void dispose() {
    world?.recording = false;
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final contrast = MediaQuery.highContrastOf(context);
    final focus = widget.focused;
    final duration = AppMotion.reduced(context)
        ? Duration.zero
        : const Duration(milliseconds: 350);
    final outer = BorderRadius.circular(28);
    return MouseRegion(
      onEnter: (_) => setState(() => hovering = true),
      onExit: (_) => setState(() => hovering = false),
      onHover: (e) {
        if (moving) pointer = e.localPosition;
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (!contrast)
            Positioned(
              left: 0,
              right: 0,
              bottom: -20,
              height: 44,
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(painter: _CloudShadow(this)),
                ),
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: duration,
                decoration: BoxDecoration(
                  borderRadius: outer,
                  color: contrast ? Colors.white : null,
                  border: contrast
                      ? Border.all(
                          color: focus
                              ? SkyComposerSurface.cursor
                              : SkyComposerSurface.ink,
                          width: 2,
                        )
                      : null,
                  gradient: contrast
                      ? null
                      : LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: focus
                              ? const [
                                  Colors.white,
                                  Color(0xf2bae6fd),
                                  Color(0xcc38bdf8),
                                ]
                              : const [
                                  Color(0xf5ffffff),
                                  Color(0xdbe0f2fe),
                                  Color(0xb893cefc),
                                ],
                          stops: [0, focus ? .50 : .46, 1],
                        ),
                  boxShadow: contrast
                      ? null
                      : focus
                      ? const [
                          BoxShadow(
                            color: Color(0x3d0e74d0),
                            offset: Offset(0, 28),
                            blurRadius: 60,
                            spreadRadius: -16,
                          ),
                          BoxShadow(
                            color: Color(0x477dd3fc),
                            spreadRadius: 3.5,
                          ),
                        ]
                      : const [
                          BoxShadow(
                            color: Color(0x331866b2),
                            offset: Offset(0, 24),
                            blurRadius: 52,
                            spreadRadius: -18,
                          ),
                          BoxShadow(
                            color: Color(0x1f38a5f5),
                            offset: Offset(0, 6),
                            blurRadius: 18,
                            spreadRadius: -6,
                          ),
                        ],
                ),
              ),
            ),
          ),
          if (!contrast)
            Positioned.fill(
              left: 2,
              right: 2,
              top: 2,
              bottom: 2,
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: AnimatedContainer(
                      duration: duration,
                      color: Colors.white.withValues(
                        alpha: hovering ? .87 : .78,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (!contrast)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _AirPainter(
                      this,
                      hovering || focus,
                      widget.recording,
                    ),
                  ),
                ),
              ),
            ),
          widget.child,
        ],
      ),
    );
  }
}

class _CloudShadow extends CustomPainter {
  _CloudShadow(this.state) : super(repaint: state.repaint);
  final _AirState state;
  @override
  void paint(Canvas c, Size size) {
    final width = size.width * .88 * (.97 + state.energy * .04);
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: width,
      height: size.height,
    );
    final matrix = Matrix4.identity()
      ..translateByDouble(size.width * .5, size.height * .35, 0, 1)
      ..scaleByDouble(.72 * width, .85 * size.height, 1, 1);
    c.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(22)),
      Paint()
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16)
        ..shader = ui.Gradient.radial(
          Offset.zero,
          1,
          [
            const Color(0xff2586da).withValues(alpha: .18 + state.energy * .10),
            const Color(0x1f7dc6fa),
            const Color(0x007dc6fa),
          ],
          const [0, .52, .8],
          TileMode.clamp,
          matrix.storage,
        ),
    );
  }

  @override
  bool shouldRepaint(_CloudShadow old) => state != old.state;
}

class _AirPainter extends CustomPainter {
  _AirPainter(this.state, this.aura, this.recording)
    : super(repaint: state.repaint);
  final _AirState state;
  final bool aura, recording;
  @override
  void paint(Canvas c, Size size) {
    final w = size.width, h = size.height;
    if (w < 5 || h < 5) return;
    final p = Paint();
    c.save();
    c.clipRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(2),
        const Radius.circular(26),
      ),
    );
    if (aura) {
      c.drawRect(
        Offset.zero & size,
        p
          ..shader = ui.Gradient.radial(
            state.pointer ?? size.center(Offset.zero),
            220,
            const [Color(0x337dd3fc), Color(0x24ffffff), Color(0x007dd3fc)],
            const [0, .45, .74],
          ),
      );
    }
    final edge = Offset(w * .1, 2.5);
    c.drawLine(
      edge,
      Offset(w * .9, 2.5),
      p
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(
          edge,
          Offset(w * .9, 2.5),
          const [Color(0x00ffffff), Colors.white, Color(0x00ffffff)],
          const [0, .5, 1],
        ),
    );
    c.drawRect(
      Rect.fromLTWH(0, h - 38, w, 36),
      p
        ..shader = ui.Gradient.linear(Offset(0, h - 38), Offset(0, h - 2), [
          const Color(0x00e0f2fe),
          const Color(0xffbae6fd).withValues(alpha: .18 + state.energy * .12),
        ]),
    );
    if (recording) {
      const lines = [
        (12.0, .018, 3.1, 0x570ea5e9, 2.0),
        (9.0, .025, -2.4, 0x4d38bdf8, 1.5),
        (15.0, .013, 1.9, 0x617dd3fc, 1.2),
      ];
      for (final (i, line) in lines.indexed) {
        final path = Path()..moveTo(0, h * .52);
        for (double x = 6; x <= w; x += 6) {
          path.lineTo(
            x,
            h * .52 +
                math.sin(x * line.$2 + state.clock * line.$3 + i) *
                    line.$1 *
                    math.sin(x / w * math.pi),
          );
        }
        c.drawPath(
          path,
          Paint()
            ..color = Color(line.$4)
            ..style = PaintingStyle.stroke
            ..strokeWidth = line.$5,
        );
      }
    }
    for (final age in state.gusts) {
      for (var i = 0; i < 3; i++) {
        final head = (-.15 - i * .08 + age * (.036 + i * .005)) * w;
        final tail = head - w * .42;
        final base = h * (.34 + i * .22);
        final path = Path();
        final x0 = math.max(0.0, tail);
        for (double x = x0; x <= math.min(w, head); x += 8) {
          final y = base - math.sin(x / w * math.pi * 1.2) * (8 + i * 4);
          if (x == x0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        c.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeCap = StrokeCap.round
            ..shader = ui.Gradient.linear(
              Offset(tail, base),
              Offset(head, base),
              const [Color(0x007dd3fc), Color(0x5c38bdf8), Color(0xd9ffffff)],
              const [0, .7, 1],
            ),
        );
      }
    }
    for (final q in state.wisps) {
      if (q.spark) {
        c.drawCircle(
          q.pos,
          1.5 * q.life,
          Paint()
            ..color = const Color(0xff0ea5e9).withValues(alpha: q.life * .55),
        );
      } else {
        c.drawCircle(
          q.pos,
          q.radius,
          p
            ..shader = ui.Gradient.radial(q.pos, q.radius, [
              const Color(0xff7dd3fc).withValues(alpha: q.life * .42),
              const Color(0x007dd3fc),
            ]),
        );
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_AirPainter old) =>
      old.state != state || old.aura != aura || old.recording != recording;
}

class SkyActionIcon extends StatelessWidget {
  const SkyActionIcon({super.key, required this.pulse, required this.voice});
  final int pulse;
  final bool voice;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    key: ValueKey(pulse),
    tween: Tween(begin: pulse == 0 ? 1.0 : 0.0, end: 1),
    duration: AppMotion.reduced(context)
        ? Duration.zero
        : const Duration(milliseconds: 580),
    builder: (context, t, child) {
      final out = t < .5;
      final distance = out ? t * 2 : (t - 1) * 2;
      return Transform.translate(
        offset: Offset(16 * distance, -16 * distance),
        child: Opacity(
          opacity: 1 - distance.abs(),
          child: Transform.scale(scale: 1 - .25 * distance.abs(), child: child),
        ),
      );
    },
    child: CustomPaint(
      size: Size.square(voice ? 19 : 17),
      painter: _Glyph(voice),
    ),
  );
}

class _Glyph extends CustomPainter {
  const _Glyph(this.voice);
  final bool voice;
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 24);
    final p = Paint()..color = Colors.white;
    if (voice) {
      for (final (x, h) in [(5.2, 5.4), (9.1, 11.6), (13.0, 6.8)]) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, 12 - h / 2, 2.2, h),
            const Radius.circular(1),
          ),
          p,
        );
      }
      c.drawPath(
        Path()
          ..moveTo(18, 4)
          ..lineTo(19, 6.7)
          ..lineTo(21.5, 7.6)
          ..lineTo(19, 8.5)
          ..lineTo(18, 11)
          ..lineTo(17, 8.5)
          ..lineTo(14.8, 7.6)
          ..lineTo(17, 6.7)
          ..close(),
        p..color = const Color(0xfffef9c3),
      );
    } else {
      c.drawPath(
        Path()
          ..moveTo(22, 2)
          ..lineTo(15, 22)
          ..lineTo(11, 13)
          ..lineTo(2, 9)
          ..close()
          ..lineTo(11, 13),
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Glyph old) => old.voice != voice;
}
