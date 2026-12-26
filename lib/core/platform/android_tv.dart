import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

Future<bool> detectAndroidTv() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  const channel = MethodChannel('board_game_agent/device');
  try {
    return await channel.invokeMethod<bool>('isTelevision') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
