import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:flutter/foundation.dart';

import '../../television/tv_lan_protocol.dart';

enum TvRemoteTransport { lan, relay }

/// Keeps a phone's acknowledged remote alive across application routes.
class TvRemoteSession extends ChangeNotifier {
  TvRemoteSession({
    required Future<bool> Function(String tvId, String remoteId) readStatus,
  }) : _readStatus = readStatus;

  final Future<bool> Function(String tvId, String remoteId) _readStatus;
  ({String tvId, String remoteId})? _connection;
  Timer? _timer;
  Future<void>? _check;
  int _generation = 0;
  bool _connected = false;
  bool _unavailable = false;
  bool _foreground = true;
  bool _disposed = false;

  ({String tvId, String remoteId})? get connection => _connection;
  bool get isConnected => _connected;
  TvRemoteTransport transport = TvRemoteTransport.relay;
  TvLanState? tvState;

  void updateTransport(TvRemoteTransport value, [TvLanState? state]) {
    if (_disposed || (transport == value && identical(tvState, state))) return;
    transport = value;
    tvState = state;
    notifyListeners();
  }

  bool matches(String tvId, String remoteId) =>
      _connection == (tvId: tvId, remoteId: remoteId);

  void attach(
    String tvId,
    String remoteId, {
    TvRemoteTransport transport = TvRemoteTransport.relay,
    TvLanState? state,
  }) {
    if (_disposed) return;
    ++_generation;
    _timer?.cancel();
    _connection = (tvId: tvId, remoteId: remoteId);
    this.transport = transport;
    tvState = state;
    _unavailable = false;
    _connected = true;
    notifyListeners();
    _schedule();
  }

  void clear() {
    _timer?.cancel();
    if (_connection == null) return;
    ++_generation;
    _connection = null;
    tvState = null;
    _unavailable = false;
    _connected = false;
    if (!_disposed) notifyListeners();
  }

  void setForeground(bool foreground) {
    if (_foreground == foreground || _disposed) return;
    _foreground = foreground;
    _timer?.cancel();
    if (foreground) unawaited(check());
  }

  Future<void> check() {
    if (_disposed || _connection == null || !_foreground) {
      return Future.value();
    }
    return _check ??= _poll().whenComplete(() {
      _check = null;
      _schedule();
    });
  }

  Future<void> _poll() async {
    final connection = _connection!;
    final generation = _generation;
    var connected = false;
    var unavailable = false;
    try {
      connected = await _readStatus(connection.tvId, connection.remoteId);
      unavailable = !connected;
    } catch (error) {
      if (_disposed || _generation != generation) return;
      if (error is AppClientFailure &&
          (error.status == 401 || error.status == 403)) {
        clear();
        return;
      }
      unavailable = error is AppClientFailure && error.status == 404;
    }
    if (_disposed || _generation != generation) return;
    if (unavailable && _unavailable) {
      clear();
      return;
    }
    _unavailable = unavailable;
    if (_connected != connected) {
      _connected = connected;
      notifyListeners();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (_disposed || !_foreground || _connection == null || _check != null) {
      return;
    }
    _timer = Timer(const Duration(seconds: 2), () => unawaited(check()));
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }
}
