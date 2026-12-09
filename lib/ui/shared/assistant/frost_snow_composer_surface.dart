import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/theme/app_motion.dart';
import '../../desktop/desktop_responsive.dart';

part 'frost_snow_composer_artwork.dart';

/// Decorative Frost & Snow Dust composer surface shared by the Skin Shop
/// sandbox and the real wide-viewport AI assistant composer.
///
/// Renders:
/// 1. Behind [child]: dark obsidian double-frame glass card, pre-baked
///    dendritic fern frost crystals & snow-dust stippling, twinkling ice
///    shimmers, rim sheen, and cool pointer glint.
/// 2. Above [child] (non-interactive overlay): localized snowfall curtain,
///    1D height-field snow ridge along the top rim, and parabolic snow puffs
///    when brushed by pointer/touch or nudged on send.
class FrostSnowComposerSurface extends StatefulWidget {
  const FrostSnowComposerSurface({
    super.key,
    required this.focused,
    required this.sendPulse,
    required this.child,
    this.curtainHeight = _SnowOverlayPainter.defaultAbove,
  });

  static const textColor = Color(0xFFF2F4F8);
  static const hintColor = Color(0xFF8C9099);
  static const toolColor = Color(0xFFB4B8C2);
  static const actionBackground = Color(0xFFF8FAFC);
  static const actionForeground = Color(0xFF0D0E11);
  static const disabledActionBackground = Color(0xFF282B33);
  static const disabledActionForeground = Color(0xFF6B707D);
  static const actionShadows = <BoxShadow>[
    BoxShadow(color: Color(0x42FFFFFF), blurRadius: 16),
    BoxShadow(color: Color(0x30D7EBFF), blurRadius: 12),
  ];

  static bool supportsViewport(BuildContext context, {bool desktop = false}) {
    return (desktop ||
            kIsWeb ||
            defaultTargetPlatform == TargetPlatform.windows) &&
        !DesktopResponsive.isNarrow(MediaQuery.sizeOf(context).width);
  }

  final bool focused;
  final int sendPulse;
  final Widget child;

  /// Vertical headroom above the card used by the localized snowfall curtain.
  final double curtainHeight;

  @override
  FrostSnowComposerSurfaceState createState() =>
      FrostSnowComposerSurfaceState();
}

class FrostSnowComposerSurfaceState extends State<FrostSnowComposerSurface>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _FrostSnowScene _scene = _FrostSnowScene();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  bool _visible = false;
  bool _highContrast = false;
  bool _foreground = true;
  int? _touchPointer;

  @visibleForTesting
  int get debugFlakeCount => _scene._flakes.length;

  @visibleForTesting
  int get debugPuffCount => _scene._puffs.length;

  @visibleForTesting
  double get debugMaxRidgeHeight => _scene.maxRidgeHeight;

  @visibleForTesting
  double debugRidgeHeightAt(double cardLocalX) =>
      _scene.ridgeHeightAt(cardLocalX);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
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
  void didUpdateWidget(FrostSnowComposerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_ticker.isActive) return;
    if (widget.sendPulse > oldWidget.sendPulse) {
      _scene.scatterOnSend();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncActivity();
  }

  void _syncActivity() {
    final animate = _visible && _foreground;
    if (animate == _ticker.isActive) return;
    final router = GestureBinding.instance.pointerRouter;
    if (animate) {
      _lastTick = Duration.zero;
      router.addGlobalRoute(_followPointer);
      _ticker.start();
    } else {
      router.removeGlobalRoute(_followPointer);
      _ticker.stop();
      _touchPointer = null;
      _scene.clearPointer();
    }
  }

  void _tick(Duration elapsed) {
    final delta = elapsed - _lastTick;
    _lastTick = elapsed;
    _scene.advance(delta.inMicroseconds / Duration.microsecondsPerSecond);
  }

  // Passively observe pointer movement so brushing the top snow ridge or
  // hovering over frosted glass never blocks chat hits, text selection, or menus.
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
    final interactionBounds = Rect.fromLTRB(
      -_SnowOverlayPainter.side,
      -18,
      renderBox.size.width + _SnowOverlayPainter.side,
      renderBox.size.height + 6,
    );
    if (!mouse) {
      if (_touchPointer == null &&
          event is PointerDownEvent &&
          interactionBounds.contains(point)) {
        _touchPointer = event.pointer;
      }
      if (_touchPointer != event.pointer) return;
    }
    _scene.handlePointer(point, isTap: event is PointerDownEvent);
  }

  @override
  void dispose() {
    if (_ticker.isActive) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_followPointer);
    }
    _ticker.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double above = widget.curtainHeight;
    final double pixelRatio = math.min(View.of(context).devicePixelRatio, 2.0);
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          left: -_FrostCardPainter.shadowMargin,
          right: -_FrostCardPainter.shadowMargin,
          top: -_FrostCardPainter.shadowMargin,
          bottom: -_FrostCardPainter.shadowBottom,
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _FrostCardPainter(
                  _scene,
                  focused: widget.focused,
                  highContrast: _highContrast,
                  pixelRatio: pixelRatio,
                  animate: _visible,
                ),
                willChange: _visible,
              ),
            ),
          ),
        ),
        RepaintBoundary(child: widget.child),
        if (!_highContrast)
          Positioned(
            left: -_SnowOverlayPainter.side,
            right: -_SnowOverlayPainter.side,
            top: -above,
            bottom: -_SnowOverlayPainter.below,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _SnowOverlayPainter(
                    _scene,
                    above: above,
                    animate: _visible,
                  ),
                  willChange: _visible,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
