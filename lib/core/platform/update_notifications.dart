import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'android_public_reminders.dart';

enum NotificationTarget { catalog, update, library, interaction }

class UpdateTap {
  const UpdateTap(this.target, this.origin, this.revision, {this.editionId})
    : interaction = null;
  const UpdateTap.interaction(this.interaction)
    : target = NotificationTarget.interaction,
      origin = null,
      revision = null,
      editionId = null;
  final String? editionId;
  final Map<String, String>? interaction;
  final NotificationTarget target;
  final String? origin;
  final int? revision;
  static UpdateTap? parse(String payload) {
    if (payload.length > 2048) return null;
    try {
      final data = jsonDecode(payload) as Map;
      final target = NotificationTarget.values.byName(data['target'] as String);
      // Account-specific targets are accepted only via the scoped inbox.
      if (target == NotificationTarget.interaction) return null;
      final origin = data['origin'] as String?;
      final revision = data['revision'] as int?;
      if (target == NotificationTarget.catalog &&
          (origin == null || revision == null || revision < 1)) {
        return null;
      }
      final id = data['editionId'] as String?;
      if (id != null &&
          (target != NotificationTarget.catalog ||
              id.isEmpty ||
              id.length > 256 ||
              id.contains('/'))) {
        return null;
      }
      return UpdateTap(target, origin, revision, editionId: id);
    } catch (_) {
      return null;
    }
  }
}

class PackageState {
  const PackageState({
    this.build = 0,
    this.percent = -1,
    this.ready = false,
    this.version = '',
  });
  final int build, percent;
  final bool ready;
  final String version;
  factory PackageState.parse(Map data) => PackageState(
    build: data['build'] as int? ?? 0,
    percent: data['percent'] as int? ?? -1,
    ready: data['ready'] == true,
    version: data['version'] as String? ?? '',
  );
}

/// The native process owns the single write lease across Flutter engines.
abstract final class WifiUpdates {
  static const channel = MethodChannel('board_game_agent/wifi_updates');
  static Future<Map> _call(String method, [Map<String, Object>? args]) async {
    if (!AndroidPublicReminders.supported) return const {};
    try {
      return await channel
              .invokeMethod<Map>(method, args)
              .timeout(const Duration(seconds: 5)) ??
          const {};
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    } on TimeoutException {
      return const {};
    }
  }

  static Future<void> configure(Uri origin, bool enabled) async {
    await _call('configure', {'origin': origin.origin, 'enabled': enabled});
  }

  static Future<void> request(Uri origin, int build) async {
    await _call('request', {'origin': origin.origin, 'build': build});
  }

  static Future<PackageState> status(Uri origin) async =>
      PackageState.parse(await _call('state', {'origin': origin.origin}));
  static Future<void> cancel(Uri origin, int build) async {
    await _call('cancel', {'origin': origin.origin, 'build': build});
  }

  static Future<void> acquire(String id) async {
    final result = await channel
        .invokeMethod<bool>('manual', id)
        .timeout(const Duration(seconds: 8));
    if (result != true) throw StateError('Update busy');
  }

  static Future<void> release(String id) async {
    await _call('release', {'id': id});
  }
}
