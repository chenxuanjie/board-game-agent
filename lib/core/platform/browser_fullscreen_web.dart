import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser_fullscreen.dart';

BrowserFullscreen createBrowserFullscreen() => _WebBrowserFullscreen();

class _WebBrowserFullscreen extends BrowserFullscreen {
  _WebBrowserFullscreen() {
    web.document.addEventListener('fullscreenchange', _syncListener);
    _windowFullscreen.addEventListener('change', _syncListener);
    _sync();
  }

  final _windowFullscreen = web.window.matchMedia('(display-mode: fullscreen)');
  late final JSFunction _syncListener = ((web.Event _) => _sync()).toJS;
  bool _disposed = false;

  @override
  bool get canRequest => web.document.fullscreenEnabled;

  void _sync() {
    if (_disposed) return;
    final fullscreen = web.document.fullscreenElement;
    value = fullscreen == web.document.documentElement && fullscreen != null
        ? BrowserFullscreenMode.document
        : fullscreen == null && _windowFullscreen.matches
        ? BrowserFullscreenMode.browser
        : BrowserFullscreenMode.windowed;
  }

  @override
  Future<bool> request() async {
    final root = web.document.documentElement;
    if (root == null || !canRequest) return false;
    if (value == BrowserFullscreenMode.document) return true;
    try {
      await root.requestFullscreen().toDart;
      _sync();
      return value == BrowserFullscreenMode.document;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> exit() async {
    if (web.document.fullscreenElement == null) return true;
    try {
      await web.document.exitFullscreen().toDart;
      _sync();
      return web.document.fullscreenElement == null;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    web.document.removeEventListener('fullscreenchange', _syncListener);
    _windowFullscreen.removeEventListener('change', _syncListener);
    super.dispose();
  }
}
