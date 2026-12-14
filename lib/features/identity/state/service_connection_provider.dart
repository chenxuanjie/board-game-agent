import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/service_configuration.dart';

final serviceConnectionProvider =
    NotifierProvider<ServiceConnection, ServiceConfiguration?>(
      ServiceConnection.new,
    );

/// The origin is device-wide. Account credentials never enter this state.
final class ServiceConnection extends Notifier<ServiceConfiguration?> {
  static const serviceOriginKey = 'board_game_agent.app_service.origin.v1';
  @override
  ServiceConfiguration? build() => null;
  ServiceConfiguration? get configuration => state;
  String get serviceAddress => state?.origin.origin ?? '';
  bool get isConfigured => state != null;
  late bool _web;
  late bool Function() _canChange;
  late void Function(bool) _setBusy;
  late Future<void> Function() _disconnect, _connect;

  void bind({
    required bool web,
    required bool Function() canChange,
    required void Function(bool) setBusy,
    required Future<void> Function() disconnect,
    required Future<void> Function() connect,
  }) {
    _web = web;
    _canChange = canChange;
    _setBusy = setBusy;
    _disconnect = disconnect;
    _connect = connect;
  }

  Future<void> restore(Uri? browserOrigin) async {
    final address = _web
        ? (browserOrigin ?? Uri.base).origin
        : (await SharedPreferences.getInstance()).getString(serviceOriginKey) ??
              ServiceConfiguration.defaultUpdateOrigin;
    if (ref.mounted) {
      state = address.isEmpty ? null : ServiceConfiguration(Uri.parse(address));
    }
  }

  Future<void> configureService(String address) async {
    await _change(ServiceConfiguration(Uri.parse(address.trim())));
  }

  Future<void> clearConfiguration() => _change(null);
  Future<void> _change(ServiceConfiguration? next) async {
    if (_web) throw StateError('账号服务由当前站点管理');
    if (!_canChange()) throw StateError('请先退出账号');
    _setBusy(true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = next == null
          ? await prefs.remove(serviceOriginKey)
          : await prefs.setString(serviceOriginKey, next.origin.origin);
      if (!saved) throw StateError('服务地址未能保存');
      await _disconnect();
      if (!ref.mounted) return;
      state = next;
      if (next != null) await _connect();
    } finally {
      _setBusy(false);
    }
  }
}
