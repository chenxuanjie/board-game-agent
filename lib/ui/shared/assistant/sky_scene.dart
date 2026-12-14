import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:board_game_agent/ui/shared/workspace_consumer.dart';
import 'package:board_game_agent/features/skins/state/skin_shop_provider.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/color_scheme_option.dart';
import '../../../features/skins/models/skin_shop_models.dart';

part 'sky_composer.dart';
part 'sky_clouds.dart';
part 'sunlit_pool.dart';

/// A continuous background spanning both assistant history and chat.
class AssistantBackdrop extends StatelessWidget {
  const AssistantBackdrop({
    super.key,
    required this.controller,
    required this.builder,
    this.clipRadius = 0,
  });
  final AppController controller;
  final WidgetBuilder builder;
  final double clipRadius;
  static bool active(BuildContext context) =>
      SkyScene._of(context) != null ||
      context.findAncestorStateOfType<_SunlitPoolState>() != null;

  static final _light = AppTheme.buildTheme(
    const AppPalette(
      scheme: ColorSchemeOption.warmwoodStudy,
      nameZh: '晴空流云',
      nameEn: 'Clear Sky',
      pageBackground: Color(0xfff7fbff),
      surface: Colors.white,
      surfaceContainer: Color(0xffe5f4ff),
      surfaceVariant: Color(0xffd9eeff),
      inputSurface: Colors.white,
      textPrimary: SkyComposerSurface.ink,
      textSecondary: Color(0xff254c70),
      outline: Color(0x504a98d4),
      primary: Color(0xff076cae),
      primaryContainer: Color(0xffe3f4ff),
      onPrimary: Colors.white,
      onPrimaryContainer: SkyComposerSurface.ink,
      secondary: Color(0xff256596),
      secondaryContainer: Color(0xffdef2ff),
      onSecondary: Colors.white,
      onSecondaryContainer: SkyComposerSurface.ink,
      success: Color(0xff18634e),
      onSuccess: Colors.white,
      warning: Color(0xff854507),
      onWarning: Colors.white,
      error: Color(0xffa42340),
      onError: Colors.white,
      focusRing: SkyComposerSurface.cursor,
      disabledForeground: Color(0xff577694),
      disabledBackground: Color(0xffe1effa),
      shadow: Color(0xff1866b2),
    ),
  );

  @override
  Widget build(BuildContext context) => WorkspaceConsumer(
    container: controller.providers,
    child: Builder(builder: builder),
    builder: (context, ref, child) {
      final id = ref.watch(
        skinShopProvider.select(
          (s) => s.equippedIdFor(SkinSlot.workspaceBackdrop),
        ),
      );
      if (MediaQuery.highContrastOf(context)) return child!;
      final Widget scene;
      if (id == SkinShopCatalog.sunlitPoolId) {
        // Keep the installed theme, including the original bubbles and composer.
        scene = SunlitPoolScene(
          dark: Theme.of(context).brightness == Brightness.dark,
          child: child!,
        );
      } else if (id == SkinShopCatalog.noonSkyId) {
        scene = Theme(
          data: _light,
          child: SkyScene(child: child!),
        );
      } else {
        return child!;
      }
      return clipRadius == 0
          ? scene
          : ClipRRect(
              borderRadius: BorderRadius.circular(clipRadius),
              child: scene,
            );
    },
  );
}

/// Advance the prototype's frame-based physics in 60 Hz steps, independently
/// of display refresh rate. Pause on covered routes and while backgrounded.
abstract class _EffectState<T extends StatefulWidget> extends State<T>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  bool _visible = false;
  bool _foreground = true;
  bool get moving => _ticker.isActive;
  Duration _previous = Duration.zero;
  double _frames = 0;
  final repaint = ValueNotifier<int>(0);
  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled &&
        !AppMotion.reduced(context) &&
        !MediaQuery.highContrastOf(context);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    if (_visible && _foreground) {
      if (!moving) {
        _previous = Duration.zero;
        _ticker.start();
      }
    } else if (moving) {
      _ticker.stop();
      resetEffects();
      repaint.value++;
    }
  }

  void _tick(Duration now) {
    _frames += math.min(5.0, (now - _previous).inMicroseconds * .00006);
    _previous = now;
    if (_frames < 1) return;
    while (_frames >= 1) {
      step();
      _frames--;
    }
    repaint.value++;
  }

  void step();
  void resetEffects();
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    repaint.dispose();
    super.dispose();
  }
}

class SkyScene extends StatefulWidget {
  const SkyScene({super.key, required this.child});
  final Widget child;
  static _SkySceneState? _of(BuildContext context) =>
      context.findAncestorStateOfType<_SkySceneState>();
  static bool active(BuildContext context) => _of(context) != null;
  static void launch(BuildContext context, BuildContext? button) {
    final sky = _of(context);
    if (sky == null || !sky.moving) return;
    final stage = sky.context.findRenderObject() as RenderBox?;
    final origin = button?.findRenderObject() as RenderBox?;
    if (stage == null || origin == null || !origin.hasSize || !stage.hasSize) {
      return;
    }
    sky.world.launch(
      stage.size,
      stage.globalToLocal(
        origin.localToGlobal(origin.size.center(Offset.zero)),
      ),
    );
  }

  @override
  State<SkyScene> createState() => _SkySceneState();
}

class _SkySceneState extends _EffectState<SkyScene> {
  final world = _SkyWorld();
  @override
  void step() => world.step();
  @override
  void resetEffects() => world.reset();
  @override
  void dispose() {
    world.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onExit: (_) => world.pointer = null,
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerMove: (e) => world.move(e.localPosition),
      onPointerHover: (e) => world.move(e.localPosition),
      onPointerUp: (e) {
        if (e.kind != ui.PointerDeviceKind.mouse) world.pointer = null;
      },
      onPointerCancel: (_) => world.pointer = null,
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(painter: _SkyPainter(world, repaint)),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    ),
  );
}
