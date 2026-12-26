import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'tv_lan_protocol.dart';
import 'tv_lan_store.dart';

typedef TvLanConnector =
    Future<TvLanClient> Function(
      TvLanPeer peer, {
      String? code,
      Future<String?> Function()? requestCode,
      Duration? connectTimeout,
    });

class TvLanClient {
  TvLanClient._(this._channel) {
    _subscription = _channel.stream.listen(
      _receive,
      onError: (Object _) => _end(),
      onDone: _end,
    );
  }

  final WebSocketChannel _channel;
  late final StreamSubscription<dynamic> _subscription;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final state = ValueNotifier<TvLanState?>(null);
  late final TvLanPeer peer;
  int _nextId = 0;
  bool _ended = false;

  bool get isOpen => !_ended;

  static Future<TvLanClient> open(
    TvLanPeer candidate, {
    String? code,
    Future<String?> Function()? requestCode,
    Duration? connectTimeout,
  }) async {
    final client = TvLanClient._(WebSocketChannel.connect(candidate.endpoint));
    try {
      try {
        await client._channel.ready.timeout(
          connectTimeout ?? Duration(seconds: kIsWeb ? 60 : 5),
        );
      } catch (_) {
        throw const TvLanFault(
          TvLanFault.unavailable,
          'TV connection unavailable',
        );
      }
      final hello = await client.call('tv.hello', {'version': tvLanProtocol});
      final device = hello['deviceId'];
      if (!isTvDeviceId(device) ||
          (candidate.id != null && candidate.id != device)) {
        throw const TvLanFault(
          TvLanFault.wrongDevice,
          'TV device does not match',
        );
      }
      client.peer = TvLanPeer(
        host: candidate.host,
        port: candidate.port,
        id: device as String,
        name: hello['name'] as String?,
        allowLoopback: candidate.host == '127.0.0.1',
      );
      final stored = await TvLanStore.credential(device);
      String? credential;
      var authorized = false;
      if (stored != null) {
        try {
          await client.call('tv.authenticate', {'credential': stored});
          authorized = true;
        } on TvLanFault catch (error) {
          if (error.code != TvLanFault.pairingRequired) rethrow;
          await TvLanStore.forgetCredential(device);
        }
      }
      if (!authorized) {
        final pin = code ?? await requestCode?.call();
        if (pin == null) {
          throw const TvLanFault(
            TvLanFault.pairingRequired,
            'TV pairing required',
          );
        }
        final result = await client.call('tv.pair', {'code': pin});
        credential = result['credential'] as String;
      }
      client._update(TvLanState.parse(await client.call('tv.state')));
      await TvLanStore.remember(client.peer, credential);
      return client;
    } catch (_) {
      await client.close();
      rethrow;
    }
  }

  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, Object?> params = const {},
  ]) async {
    if (_ended) {
      throw const TvLanFault(TvLanFault.unavailable, 'TV disconnected');
    }
    final id = ++_nextId;
    final result = Completer<Map<String, dynamic>>();
    _pending[id] = result;
    try {
      _channel.sink.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'method': method,
          'params': params,
        }),
      );
      return await result.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw const TvLanFault(
          TvLanFault.unavailable,
          'TV response timed out',
        ),
      );
    } finally {
      _pending.remove(id);
    }
  }

  void _update(TvLanState next) {
    if (next.revision >= (state.value?.revision ?? -1)) state.value = next;
  }

  void _receive(dynamic frame) {
    if (_ended) return;
    try {
      final message = tvRpcObject(frame);
      if (message['method'] == 'tv.stateChanged') {
        _update(TvLanState.parse(message['params']));
        return;
      }
      final completion = _pending.remove(message['id']);
      if (completion == null) return;
      if (message['error'] case {
        'code': final int code,
        'message': final String reason,
      }) {
        completion.completeError(TvLanFault(code, reason));
      } else if (message['result'] case final Map<String, dynamic> result) {
        completion.complete(result);
      } else {
        completion.completeError(const FormatException('Invalid TV result'));
      }
    } on FormatException {
      _end();
    } on TypeError {
      _end();
    }
  }

  void _end() {
    if (_ended) return;
    _ended = true;
    for (final completion in _pending.values) {
      completion.completeError(
        const TvLanFault(TvLanFault.unavailable, 'TV disconnected'),
      );
    }
    _pending.clear();
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _end();
    await _subscription.cancel();
    state.dispose();
    // In a browser, closing a still-pending permission request needn't
    // complete immediately. Do not hold navigation or relay fallback open.
    unawaited(
      _channel.sink
          .close()
          .timeout(const Duration(seconds: 1))
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }
}
