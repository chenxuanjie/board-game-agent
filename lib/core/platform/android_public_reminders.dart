import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Public reminders start automatically on phones when Android allows notifications.
abstract final class AndroidPublicReminders {
  static const _channel = MethodChannel('board_game_agent/public_reminders');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> configure(Uri origin, bool checkUpdates) async {
    if (!supported) return;
    await _channel
        .invokeMethod<void>('configure', {
          'origin': origin.origin,
          'checkUpdates': checkUpdates,
        })
        .timeout(const Duration(seconds: 5));
  }

  static Future<({bool enabled, bool allowed})> state() async {
    if (!supported) return (enabled: false, allowed: false);
    final raw = await _channel
        .invokeMapMethod<String, dynamic>('state')
        .timeout(const Duration(seconds: 5));
    return (enabled: raw?['enabled'] == true, allowed: raw?['allowed'] == true);
  }
}
