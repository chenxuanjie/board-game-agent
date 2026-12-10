import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/theme/app_motion.dart';
import '../../desktop/desktop_responsive.dart';

part 'fireside_composer_artwork.dart';

/// The decorative surface shared by the shop sandbox and both wide and
/// narrow/mobile AI assistant composers. Its canvas sits behind the editable
/// field and controls.
class FiresideComposerSurface extends StatefulWidget {
  const FiresideComposerSurface({
    super.key,
    required this.textController,
    required this.focused,
    required this.sendPulse,
    required this.child,
    this.compact = false,
    this.capsule = false,
    this.suppressAtmosphere = false,
    double? emberHeight,
  }) : emberHeight =
           emberHeight ??
           (compact
               ? _FiresidePainter.compactAbove
               : _FiresidePainter.wideAbove);

  static const textColor = Color(0xFF3B2116);
  static const hintColor = Color(0xFF896653);
  static const toolColor = Color(0xFF795948);
  static const actionColor = Color(0xFFC64229);
  static const actionGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF04E36), Color(0xFFFF8B45)],
  );

  /// Fireside Christmas supports both wide desktop/Web and compact mobile
  /// viewports (adapting automatically to compact proportions on narrow).
  static bool supportsViewport(BuildContext context, {bool desktop = false}) =>
      true;

  static bool isCompactViewport(
    BuildContext context, {
    double? availableWidth,
  }) {
    return DesktopResponsive.isNarrow(MediaQuery.sizeOf(context).width) ||
        (availableWidth != null && availableWidth < 560);
  }

  final TextEditingController textController;
  final bool focused;
  final int sendPulse;
  final Widget child;

  /// Lightweight mobile/narrow proportions (top-edge embers, tucked molten rim,
  /// energy-driven fog melting without offscreen saveLayer wipes).
  final bool compact;

  /// Matches the single-line pill geometry on mobile when unexpanded.
  final bool capsule;

  /// Temporarily fades out rising embers (e.g. while the mobile voice-recording
  /// banner sits directly above the composer).
  final bool suppressAtmosphere;

  /// Vertical headroom above the card used by rising warm embers.
  final double emberHeight;

  @override
  FiresideComposerSurfaceState createState() => FiresideComposerSurfaceState();
}

class FiresideComposerSurfaceState extends State<FiresideComposerSurface>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _FiresideScene _scene = _FiresideScene();
  late final Ticker _ticker;
  late String _lastText;
  Duration _lastTick = Duration.zero;
  bool _visible = false;
  bool _highContrast = false;
  bool _foreground = true;
  bool _routingPointer = false;
  int? _touchPointer;

  @visibleForTesting
  int get debugWipeStampCount => _scene._stamps.length;

  @visibleForTesting
  int get debugBurstCount => _scene._bursts.length;

  @visibleForTesting
  List<Offset> get debugEmberPositions =>
      _scene._embers.map((e) => e.position).toList(growable: false);

  @visibleForTesting
  double get debugCompactFogOpacity => _scene.compactFogOpacity;

  @visibleForTesting
  double get debugAtmosphereOpacity => _scene.atmosphereOpacity;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _lastText = widget.textController.text;
    widget.textController.addListener(_onTextChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final reduced = AppMotion.reduced(context);
    _highContrast = MediaQuery.highContrastOf(context);
    _visible = routeVisible && tickerEnabled && !reduced && !_highContrast;
    _syncActivity();
  }

  @override
  void didUpdateWidget(FiresideComposerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.textController != widget.textController) {
      oldWidget.textController.removeListener(_onTextChanged);
      _lastText = widget.textController.text;
      widget.textController.addListener(_onTextChanged);
    }
    if (oldWidget.compact != widget.compact) {
      _syncActivity();
    }
    if (!_ticker.isActive) return;
    if (widget.sendPulse > oldWidget.sendPulse) {
      _scene.warmUp(
        1,
        burst: widget.suppressAtmosphere ? 0 : (widget.compact ? 8 : 16),
      );
    } else if (widget.focused && !oldWidget.focused) {
      _scene.warmUp(widget.compact ? 0.42 : 0.28);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncActivity();
  }

  void _syncActivity() {
    final animate = _visible && _foreground;
    final wantPointer = animate && !widget.compact;
    final router = GestureBinding.instance.pointerRouter;
    if (wantPointer != _routingPointer) {
      if (wantPointer) {
        router.addGlobalRoute(_followPointer);
      } else {
        router.removeGlobalRoute(_followPointer);
        _touchPointer = null;
        _scene.clearPointer();
      }
      _routingPointer = wantPointer;
    }
    if (animate == _ticker.isActive) return;
    if (animate) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else {
      _ticker.stop();
      _touchPointer = null;
      _scene.clearMotion();
    }
  }

  void _onTextChanged() {
    final text = widget.textController.text;
    final changed = text != _lastText;
    _lastText = text;
    if (changed && text.isNotEmpty && _ticker.isActive) {
      _scene.warmUp(
        _scene.targetEnergy + (widget.compact ? 0.24 : 0.22),
        burst: widget.suppressAtmosphere ? 0 : (widget.compact ? 1 : 2),
      );
    }
  }

  void _tick(Duration elapsed) {
    final delta = elapsed - _lastTick;
    _lastTick = elapsed;
    _scene.advance(
      delta.inMicroseconds / Duration.microsecondsPerSecond,
      focused: widget.focused,
      suppressAtmosphere: widget.suppressAtmosphere,
    );
  }

  // The ember field extends beyond the card. Observe pointer events without
  // adding a hit-test surface over the chat list, text selection, or menus.
  void _followPointer(PointerEvent event) {
    if (event is PointerRemovedEvent && event.kind == PointerDeviceKind.mouse) {
      _scene.clearPointer();
      return;
    }
    final mouse = event.kind == PointerDeviceKind.mouse;
    if (!mouse &&
        event.pointer == _touchPointer &&
        (event is PointerUpEvent || event is PointerCancelEvent)) {
      _touchPointer = null;
      _scene.clearPointer();
      return;
    }
    if (event is! PointerHoverEvent &&
        event is! PointerMoveEvent &&
        event is! PointerDownEvent) {
      return;
    }
    final renderBox = context.findRenderObject();
    if (renderBox is! RenderBox || !renderBox.hasSize) return;
    final point = renderBox.globalToLocal(event.position);
    final card = Offset.zero & renderBox.size;
    if (!mouse) {
      if (_touchPointer == null &&
          event is PointerDownEvent &&
          card.contains(point)) {
        _touchPointer = event.pointer;
      }
      if (_touchPointer != event.pointer) return;
    }
    _scene.movePointer(point);
  }

  @override
  void dispose() {
    if (_routingPointer) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_followPointer);
      _routingPointer = false;
    }
    _ticker.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.textController.removeListener(_onTextChanged);
    _scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double side = widget.compact
        ? _FiresidePainter.compactSide
        : _FiresidePainter.wideSide;
    final double above = widget.emberHeight;
    final double below = widget.compact
        ? _FiresidePainter.compactBelow
        : _FiresidePainter.wideBelow;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -side,
          right: -side,
          top: -above,
          bottom: -below,
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _FiresidePainter(
                  _scene,
                  focused: widget.focused,
                  highContrast: _highContrast,
                  pixelRatio: math.min(View.of(context).devicePixelRatio, 2),
                  animate: _visible,
                  compact: widget.compact,
                  capsule: widget.capsule,
                  suppressAtmosphere: widget.suppressAtmosphere,
                  side: side,
                  above: above,
                  below: below,
                ),
                willChange: _visible,
              ),
            ),
          ),
        ),
        RepaintBoundary(child: widget.child),
      ],
    );
  }
}
