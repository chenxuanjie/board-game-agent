import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/state/app_controller.dart';
import '../../core/platform/browser_fullscreen.dart';
import '../../core/theme/app_theme.dart';
import 'tv_workspace.dart';

/// Opens the TV workspace above the current Web page, with its own history.
class WebTvFullscreen extends StatefulWidget {
  const WebTvFullscreen({
    super.key,
    required this.controller,
    required this.navigatorKey,
    required this.initialization,
    required this.viewport,
    required this.child,
    this.enabled = true,
    this.fullscreen,
  });

  static bool ownsRoute(Route<dynamic>? route) => route is _WebTvRoute;

  final AppController controller;
  final GlobalKey<NavigatorState> navigatorKey;
  final Future<void> initialization;
  final Size viewport;
  final Widget child;
  final bool enabled;
  final BrowserFullscreen? fullscreen;

  @override
  State<WebTvFullscreen> createState() => _WebTvFullscreenState();
}

class _WebTvFullscreenState extends State<WebTvFullscreen> {
  late final _fullscreen = widget.fullscreen ?? BrowserFullscreen.platform();
  _WebTvRoute? _route;
  bool _wantsTv = false;
  bool _syncScheduled = false;

  @override
  void dispose() {
    if (widget.fullscreen == null) _fullscreen.dispose();
    super.dispose();
  }

  void _scheduleRouteSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (mounted) _syncRoute();
    });
  }

  void _syncRoute() {
    final navigator = widget.navigatorKey.currentState;
    final old = _route;
    if (old != null) {
      if (_wantsTv && old.isActive && identical(old.navigator, navigator)) {
        return;
      }
      _route = null;
      if (old.isActive) old.navigator?.removeRoute(old);
    }
    if (!_wantsTv || navigator == null) return;

    final route = _WebTvRoute(widget.controller, _fullscreen);
    _route = route;
    unawaited(navigator.push(route));
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: widget.initialization,
      builder: (context, snapshot) {
        return ValueListenableBuilder<BrowserFullscreenMode>(
          valueListenable: _fullscreen,
          builder: (context, mode, child) {
            final size = widget.viewport;
            final ready =
                widget.enabled &&
                snapshot.connectionState == ConnectionState.done &&
                !snapshot.hasError;
            final wide =
                size.width >= 720 &&
                size.height >= 360 &&
                size.width > size.height;
            _wantsTv = ready && wide && mode != BrowserFullscreenMode.windowed;
            if (_wantsTv || _route != null) _scheduleRouteSync();
            return _FullscreenEntry(
              request:
                  ready &&
                      wide &&
                      mode == BrowserFullscreenMode.windowed &&
                      _fullscreen.canRequest
                  ? _fullscreen.request
                  : null,
              label: widget.controller.copy.localized('TV 全屏', 'TV fullscreen'),
              error: widget.controller.copy.localized(
                '浏览器无法进入全屏',
                'The browser could not enter fullscreen',
              ),
              child: child!,
            );
          },
          child: widget.child,
        );
      },
    );
  }
}

class _WebTvRoute extends MaterialPageRoute<void> {
  _WebTvRoute(AppController controller, BrowserFullscreen fullscreen)
    : super(
        builder: (_) =>
            _TvFullscreenPage(controller: controller, fullscreen: fullscreen),
      );
}

class _TvFullscreenPage extends StatefulWidget {
  const _TvFullscreenPage({required this.controller, required this.fullscreen});

  final AppController controller;
  final BrowserFullscreen fullscreen;

  @override
  State<_TvFullscreenPage> createState() => _TvFullscreenPageState();
}

class _TvFullscreenPageState extends State<_TvFullscreenPage> {
  final _tvNavigator = GlobalKey<NavigatorState>();

  Future<void> _exitFullscreen(BuildContext context) async {
    if (await widget.fullscreen.exit() || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          widget.controller.copy.localized(
            '无法退出全屏，请按 Esc',
            'Could not exit fullscreen. Press Esc.',
          ),
        ),
      ),
    );
  }

  void _back() {
    final child = _tvNavigator.currentState;
    if (child?.canPop() == true) {
      unawaited(child!.maybePop());
    } else if (widget.fullscreen.value == BrowserFullscreenMode.document) {
      unawaited(_exitFullscreen(context));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.backspace): _back},
        child: Theme(
          data: AppTheme.buildTheme(widget.controller.palette),
          child: Navigator(
            key: _tvNavigator,
            // The parent route owns browser history for this fullscreen session.
            reportsRouteUpdateToEngine: false,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (context) => ValueListenableBuilder(
                valueListenable: widget.fullscreen,
                builder: (context, mode, _) => TvWorkspace(
                  controller: widget.controller,
                  onExitFullscreen: mode == BrowserFullscreenMode.document
                      ? () => _exitFullscreen(context)
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FullscreenEntry extends InheritedWidget {
  const _FullscreenEntry({
    required this.request,
    required this.label,
    required this.error,
    required super.child,
  });

  final Future<bool> Function()? request;
  final String label;
  final String error;

  @override
  bool updateShouldNotify(_FullscreenEntry oldWidget) =>
      request != oldWidget.request ||
      label != oldWidget.label ||
      error != oldWidget.error;
}

/// The shared launcher in the Web home headers.
class WebTvFullscreenButton extends StatelessWidget {
  const WebTvFullscreenButton({super.key});

  @override
  Widget build(BuildContext context) {
    final entry = context
        .dependOnInheritedWidgetOfExactType<_FullscreenEntry>();
    final request = entry?.request;
    if (entry == null || request == null) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: () async {
        if (await request() || !context.mounted) return;
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(entry.error)));
      },
      icon: const Icon(Icons.fullscreen_rounded),
      label: Text(entry.label),
    );
  }
}
