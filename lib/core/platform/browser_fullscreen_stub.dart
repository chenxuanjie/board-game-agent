import 'browser_fullscreen.dart';

BrowserFullscreen createBrowserFullscreen() => _UnsupportedFullscreen();

class _UnsupportedFullscreen extends BrowserFullscreen {
  @override
  bool get canRequest => false;

  @override
  Future<bool> request() async => false;

  @override
  Future<bool> exit() async => false;
}
