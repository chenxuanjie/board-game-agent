import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../identity/services/tv_pairing_client.dart';
import 'tv_lan_protocol.dart';
import 'tv_lan_store.dart';

class TvLanReceiver {
  TvLanReceiver._(
    this.deviceId,
    this.name,
    this._dispatch,
    this._http,
    this._trusted,
    this._peer,
    this._origins,
  ) {
    _http.listen((request) => unawaited(_upgrade(request)));
  }

  final String deviceId;
  final String name;
  final HttpServer _http;
  final Future<void> Function(TvRemoteCommand) _dispatch;
  final Set<String> _origins;
  final Set<String> _trusted;
  TvLanPeer? _peer;
  TvLanPeer? get peer => _peer;
  final _clients = <_TvSocket>{};
  final _random = Random.secure();
  final _clock = Stopwatch()..start();
  static final _gameIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$');
  TvLanState _state = const TvLanState(0, 'discover');
  Future<void> _work = Future.value();
  String? _code;
  Duration _expires = Duration.zero;
  int _attempts = 0;
  int _queued = 0;
  bool _closed = false;

  static Future<TvLanReceiver> start({
    required String deviceId,
    required String name,
    required Future<void> Function(TvRemoteCommand) dispatch,
    InternetAddress? bindAddress,
    int port = tvLanPort,
    Set<String> origins = const {tvWebOrigin},
  }) async {
    if (!isTvDeviceId(deviceId)) throw ArgumentError.value(deviceId);
    final trusted = await TvLanStore.trustedTokens();
    final addresses = bindAddress != null
        ? [bindAddress]
        : await _localAddresses();
    final host = addresses.firstOrNull;
    final http = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      port,
    );
    http.idleTimeout = const Duration(seconds: 10);
    final peer = host == null
        ? null
        : TvLanPeer(
            host: host.address,
            port: http.port,
            id: deviceId,
            name: name,
            allowLoopback: host.isLoopback,
          );
    return TvLanReceiver._(
      deviceId,
      name,
      dispatch,
      http,
      trusted,
      peer,
      origins,
    );
  }

  static Future<List<InternetAddress>> _localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    // Prefer the active Wi-Fi/Ethernet interfaces to virtual adapters.
    int rank(NetworkInterface interface) {
      final name = interface.name.toLowerCase();
      if (name.contains('wlan') ||
          name.contains('wi-fi') ||
          name.contains('wireless') ||
          name.contains('wifi')) {
        return 0;
      }
      if (name.startsWith('eth') || name == 'ethernet') return 1;
      if (name.contains('virtual') ||
          name.contains('vmware') ||
          name.contains('vethernet') ||
          name.contains('vpn') ||
          name.startsWith('tun')) {
        return 3;
      }
      return 2;
    }

    interfaces.sort((a, b) => rank(a).compareTo(rank(b)));
    return [
      for (final interface in interfaces)
        for (final address in interface.addresses)
          if (isTvLanAddress(address.address)) address,
    ];
  }

  Future<void> refreshAddress() async {
    final address = (await _localAddresses()).firstOrNull;
    if (_closed) return;
    _peer = address == null
        ? null
        : TvLanPeer(
            host: address.address,
            port: _http.port,
            id: deviceId,
            name: name,
          );
  }

  void Function()? onPaired;
  void cancelCode() => _code = null;
  String newCode() {
    _code = _random.nextInt(1000000).toString().padLeft(6, '0');
    _expires = _clock.elapsed + const Duration(minutes: 2);
    _attempts = 0;
    return _code!;
  }

  Future<void> revokeAll() => _enqueue(() async {
    await TvLanStore.saveTrusted({});
    _trusted.clear();
    _code = null;
    for (final client in _clients.toList()) {
      if (client.authorized) _closeClient(client, 1008);
    }
  });

  void updateState(String screen, {String? gameId, int? page}) {
    if (_closed ||
        (_state.screen == screen &&
            _state.gameId == gameId &&
            _state.page == page)) {
      return;
    }
    _state = TvLanState(
      _state.revision + 1,
      screen,
      gameId: gameId,
      page: page,
    );
    for (final client in _clients.toList()) {
      if (client.authorized) {
        client.send({
          'jsonrpc': '2.0',
          'method': 'tv.stateChanged',
          'params': _state.toJson(),
        });
      }
    }
  }

  Future<void> _upgrade(HttpRequest request) async {
    if (_closed ||
        request.uri.path != tvLanPath ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final origin = request.headers.value('origin');
    final source = request.connectionInfo?.remoteAddress.address;
    if (source == null ||
        !isTvLanAddress(source, loopback: true) ||
        (origin != null && !_origins.contains(origin)) ||
        _clients.length >= 12) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    try {
      final socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
      );
      if (_closed || _clients.length >= 12) {
        unawaited(socket.close(1008));
        return;
      }
      socket.pingInterval = const Duration(seconds: 15);
      final client = _TvSocket(socket);
      _clients.add(client);
      client.deadline = Timer(
        const Duration(minutes: 2),
        () => _closeClient(client, 1008),
      );
      socket.listen(
        (frame) => _read(client, frame),
        onError: (Object _) => _forget(client),
        onDone: () => _forget(client),
      );
    } on Exception {
      // A failed upgrade has no live session to retain.
    }
  }

  void _forget(_TvSocket client) {
    _clients.remove(client);
    client.deadline?.cancel();
  }

  void _closeClient(_TvSocket client, int code) {
    _forget(client);
    unawaited(
      client.socket.close(code).then<void>((_) {}, onError: (Object _) {}),
    );
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _work.then((_) => action());
    _work = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  void _read(_TvSocket client, Object? frame) {
    Map<String, dynamic> request;
    try {
      request = tvRpcObject(frame);
    } on FormatException {
      _closeClient(client, 1003);
      return;
    }
    final id = request['id'];
    final method = request['method'];
    final params = request['params'] ?? <String, dynamic>{};
    if ((id is! int && id is! String) ||
        method is! String ||
        params is! Map<String, dynamic>) {
      client.send(
        _error(
          id is int || id is String ? id : null,
          -32600,
          'Invalid request',
        ),
      );
      return;
    }
    if (_queued >= 24) {
      client.send(_error(id, TvLanFault.busy, 'TV is busy'));
      return;
    }
    _queued++;
    unawaited(
      _enqueue(() async {
        try {
          if (_closed || !_clients.contains(client)) return;
          final result = await _run(client, method, params);
          client.send({'jsonrpc': '2.0', 'id': id, 'result': result});
        } on TvLanFault catch (error) {
          client.send(_error(id, error.code, error.message));
        } catch (_) {
          client.send(
            _error(id, TvLanFault.commandFailed, 'TV command failed'),
          );
        } finally {
          _queued--;
        }
      }),
    );
  }

  Map<String, Object?> _error(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  static String _digest(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  Future<Map<String, Object?>> _run(
    _TvSocket client,
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method == 'tv.hello') {
      if (params['version'] != tvLanProtocol) {
        throw const TvLanFault(
          TvLanFault.incompatible,
          'Unsupported TV protocol',
        );
      }
      client.greeted = true;
      return {'version': tvLanProtocol, 'deviceId': deviceId, 'name': name};
    }
    if (!client.greeted) throw const TvLanFault(-32600, 'TV hello required');
    if (method == 'tv.authenticate') {
      final token = params['credential'];
      if (token is! String ||
          token.length != 43 ||
          !_trusted.contains(_digest(token))) {
        throw const TvLanFault(
          TvLanFault.pairingRequired,
          'TV pairing required',
        );
      }
      client.authorize();
      return {'authorized': true};
    }
    if (method == 'tv.pair') {
      if (_code == null ||
          _clock.elapsed >= _expires ||
          _attempts >= 6 ||
          params['code'] != _code) {
        _attempts++;
        throw const TvLanFault(
          TvLanFault.invalidCode,
          'TV code invalid or expired',
        );
      }
      final token = base64Url
          .encode(List.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');
      final next = {..._trusted, _digest(token)};
      if (next.length > 32) next.remove(next.first);
      await TvLanStore.saveTrusted(next);
      _trusted
        ..clear()
        ..addAll(next);
      _code = null;
      client.authorize();
      onPaired?.call();
      return {'credential': token};
    }
    if (!client.authorized) {
      throw const TvLanFault(TvLanFault.pairingRequired, 'TV pairing required');
    }
    if (method == 'tv.state') return _state.toJson();
    switch (method) {
      case 'tv.key':
        final key = TvRemoteKey.values
            .where((key) => key.name == params['key'])
            .firstOrNull;
        if (key == null) throw const TvLanFault(-32602, 'Unknown TV key');
        await _dispatch((key: key, launch: null));
      case 'tv.open':
        final gameId = params['gameId'];
        final target = TvLaunchTarget.values
            .where((item) => item.name == params['target'])
            .firstOrNull;
        if (gameId is! String ||
            !_gameIdPattern.hasMatch(gameId) ||
            target == null) {
          throw const TvLanFault(-32602, 'Invalid TV launch');
        }
        await _dispatch((key: null, launch: TvLaunchRequest(gameId, target)));
      default:
        throw const TvLanFault(-32601, 'Unknown TV method');
    }
    return {'accepted': true, 'revision': _state.revision};
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final client in _clients.toList()) {
      _closeClient(client, 1001);
    }
    await _http.close(force: true);
  }
}

class _TvSocket {
  _TvSocket(this.socket);
  final WebSocket socket;
  Timer? deadline;
  bool greeted = false;
  bool authorized = false;

  void authorize() {
    authorized = true;
    deadline?.cancel();
  }

  void send(Map<String, Object?> message) {
    if (socket.readyState == WebSocket.open) socket.add(jsonEncode(message));
  }
}
