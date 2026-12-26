import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'tv_lan_protocol.dart';

class TvLanStore {
  static const _device = 'tv.lan.device.v1';
  static const _trusted = 'tv.lan.trusted.v1';
  static const _previous = 'tv.lan.previous.v1';

  static Future<String>? _deviceLoad;
  static Future<String> deviceId() =>
      _deviceLoad ??= _loadDevice().onError((Object error, StackTrace stack) {
        _deviceLoad = null;
        Error.throwWithStackTrace(error, stack);
      });

  static Future<String> _loadDevice() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_device);
    if (saved != null && isTvDeviceId(saved)) return saved;
    final id = const Uuid().v4();
    if (!await prefs.setString(_device, id)) {
      throw StateError('TV ID save failed');
    }
    return id;
  }

  static Future<Set<String>> trustedTokens() async =>
      ((await SharedPreferences.getInstance()).getStringList(_trusted) ?? [])
          .toSet();

  static Future<void> saveTrusted(Set<String> tokens) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(_trusted, tokens.toList())) {
      throw StateError('TV pairings save failed');
    }
  }

  static Future<String?> credential(String id) async =>
      (await SharedPreferences.getInstance()).getString(
        'tv.lan.credential.v1.$id',
      );

  static Future<void> forgetCredential(String id) async {
    await (await SharedPreferences.getInstance()).remove(
      'tv.lan.credential.v1.$id',
    );
  }

  static Future<void> remember(TvLanPeer peer, String? credential) async {
    final prefs = await SharedPreferences.getInstance();
    if (credential != null &&
        !await prefs.setString('tv.lan.credential.v1.${peer.id}', credential)) {
      throw StateError('TV pairing save failed');
    }
    if (!await prefs.setString(_previous, jsonEncode(peer.toJson()))) {
      throw StateError('TV address save failed');
    }
  }

  static Future<TvLanPeer?> previous() async {
    final saved = (await SharedPreferences.getInstance()).getString(_previous);
    if (saved == null) return null;
    try {
      return TvLanPeer.fromJson(jsonDecode(saved));
    } on FormatException {
      return null;
    }
  }
}
