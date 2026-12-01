import 'package:flutter/foundation.dart';

import 'browser_fullscreen_stub.dart'
    if (dart.library.js_interop) 'browser_fullscreen_web.dart'
    as platform;

enum BrowserFullscreenMode { windowed, document, browser }

abstract class BrowserFullscreen extends ValueNotifier<BrowserFullscreenMode> {
  BrowserFullscreen() : super(BrowserFullscreenMode.windowed);

  factory BrowserFullscreen.platform() => platform.createBrowserFullscreen();

  bool get canRequest;
  Future<bool> request();
  Future<bool> exit();
}
