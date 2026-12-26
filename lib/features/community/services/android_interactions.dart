import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/platform/android_public_reminders.dart';
import 'game_comments_service.dart';

/// Only the main engine may obtain the scoped grant. Persist the opt-in alone.
abstract final class AndroidInteractions {
  static const _channel = MethodChannel('board_game_agent/public_reminders');
  static int _generation = 0;
  static String _key(GameCommentsService service) =>
      'comment_reminders.${service.scope}';

  static Future<bool> enabled(GameCommentsService service) async =>
      (await SharedPreferences.getInstance()).getBool(_key(service)) ?? false;

  static Future<void> setEnabled(
    GameCommentsService service,
    bool value,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (!service.canWrite) throw StateError('账号已切换');
    if (!await prefs.setBool(_key(service), value)) throw StateError('设置未保存');
    if (!service.isActive()) return;
    try {
      await bind(service);
    } catch (_) {
      if (value) await prefs.setBool(_key(service), false);
      rethrow;
    }
  }

  static Future<void> bind(GameCommentsService? service) async {
    if (!AndroidPublicReminders.supported) return;
    final generation = ++_generation;
    Future<bool> send(Map<String, dynamic> data) async =>
        await _channel
            .invokeMethod<bool>('interactionAccount', data)
            .timeout(const Duration(seconds: 5)) ??
        false;
    if (service == null || service.readOnly || !service.isActive()) {
      await send({});
      return;
    }
    final opted = await enabled(service);
    if (generation != _generation || !service.isActive()) return;
    final account = {
      'origin': service.client.origin.origin,
      'scope': service.scope,
    };
    if (await send(opted ? account : {}) || !opted) return;
    if (!(await AndroidPublicReminders.state()).enabled ||
        generation != _generation) {
      return;
    }
    final grant = await service.reminderGrant();
    if (generation != _generation || !service.isActive()) return;
    if (!await send({
      ...account,
      'user': grant['user_id'],
      'grant': grant['grant'],
    })) {
      throw StateError('请先启用 NAS 实时更新提醒');
    }
  }

  static Future<Map<String, String>?> takeTap() => _channel
      .invokeMapMethod<String, String>('interactionTap')
      .timeout(const Duration(seconds: 5));
}
