import 'package:app_client/app_client.dart';

import '../../television/tv_lan_protocol.dart';

enum TvDeviceKind {
  android,
  web,
  windows;

  static TvDeviceKind parse(Object? value) => values.singleWhere(
    (kind) => kind.name == value,
    orElse: () => throw const FormatException('Unknown TV device kind'),
  );
}

String? parseTvPairingCode(String input) {
  const prefix = 'board-game-agent:tv:';
  var code = input.trim();
  if (code.startsWith(prefix)) code = code.substring(prefix.length);
  code = code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  return RegExp(r'^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{8}$').hasMatch(code)
      ? code
      : null;
}

class TvPairingTicket {
  const TvPairingTicket(
    this.code,
    this.key,
    this.kind,
    this.headers,
    this.lifetime,
    this.origin, {
    this.discoveryId,
  });
  final String code;
  final String key;
  final TvDeviceKind kind;
  final Map<String, String> headers;
  final Duration lifetime;
  final String origin;
  final String? discoveryId;

  String get qrData => 'board-game-agent:tv:$code';
  String get displayCode => '${code.substring(0, 4)}-${code.substring(4)}';
  Map<String, dynamic> get body => {'kind': kind.name, 'device_key': key};
}

class NearbyTv {
  const NearbyTv(this.id, this.kind);
  final String id;
  final TvDeviceKind kind;

  static String label(String id) => id.substring(id.length - 4).toUpperCase();
}

class TvLoginRequest {
  const TvLoginRequest(this.id, this.accountName);
  final String id;
  final String accountName;
}

typedef TvPairingResult = ({String status, TvLoginRequest? request});

final _uuid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');

class ConnectedTv {
  const ConnectedTv(this.id, this.kind, this.createdAt);
  final String id;
  final TvDeviceKind kind;
  final DateTime createdAt;
}

enum OnlineTvStatus { available, connecting, connected }

enum TvRemoteKey {
  up,
  down,
  left,
  right,
  select,
  back,
  home,
  previousPage,
  nextPage,
}

typedef TvHeartbeat = ({bool connected, String? remoteId});

enum TvLaunchTarget { detail, rulebook }

class TvLaunchRequest {
  const TvLaunchRequest(this.gameId, this.target);

  final String gameId;
  final TvLaunchTarget target;

  Map<String, String> toJson() => {'gameId': gameId, 'target': target.name};
}

typedef TvRemoteCommand = ({TvRemoteKey? key, TvLaunchRequest? launch});

class OnlineTv {
  const OnlineTv(this.id, this.kind, this.status, {this.lan});

  final String id;
  final TvDeviceKind kind;
  final OnlineTvStatus status;
  final TvLanPeer? lan;
}

class TvPairingClient {
  const TvPairingClient(this._client, {required this.browser});
  final AppJsonClient _client;
  final bool browser;
  static const _timeout = Duration(seconds: 12);

  Future<TvPairingTicket> start() async {
    final kind = browser ? TvDeviceKind.web : TvDeviceKind.android;
    Map<String, String> headers = const {};
    if (browser) {
      final response = await _client.request(
        '/v1/auth/browser/bootstrap',
        body: {},
        timeout: _timeout,
      );
      final csrf = response['csrf_token'];
      if (csrf is! String || csrf.isEmpty) {
        throw const FormatException('Missing CSRF token');
      }
      headers = {'X-CSRF-Token': csrf};
    }
    final result = await _client.request(
      '/v1/tv/start',
      body: {'kind': kind.name, 'discoverable': true},
      headers: headers,
      timeout: _timeout,
    );
    final code = result['code'];
    final key = result['device_key'];
    final seconds = result['expires_in'];
    final discoveryId = result['discovery_id'];
    if (code is! String ||
        parseTvPairingCode(code) != code ||
        key is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(key) ||
        (discoveryId != null &&
            (discoveryId is! String || !_uuid.hasMatch(discoveryId)))) {
      throw const FormatException('Invalid TV pairing');
    }
    if (seconds is! int || seconds < 1 || seconds > 180) {
      throw const FormatException('Invalid TV pairing lifetime');
    }
    return TvPairingTicket(
      code,
      key,
      kind,
      headers,
      Duration(seconds: seconds),
      _client.origin.origin,
      discoveryId: discoveryId as String?,
    );
  }

  Future<Map<String, dynamic>> poll(
    TvPairingTicket ticket, {
    String? confirmationId,
  }) => _receive('poll', ticket, confirmationId: confirmationId);

  Future<void> cancel(TvPairingTicket ticket) async {
    await _receive('cancel', ticket);
  }

  Future<Map<String, dynamic>> _receive(
    String action,
    TvPairingTicket ticket, {
    String? confirmationId,
  }) async {
    if (ticket.origin != _client.origin.origin ||
        (ticket.kind == TvDeviceKind.web) != browser) {
      throw const AppClientFailure('应用服务已切换', code: 'cancelled');
    }
    return _client.request(
      '/v1/tv/$action',
      body: {...ticket.body, 'confirmation_id': ?confirmationId},
      headers: ticket.headers,
      timeout: _timeout,
    );
  }

  Future<List<NearbyTv>> nearby(String token) async {
    final result = await _client.request(
      '/v1/tv/nearby',
      get: true,
      token: token,
      timeout: _timeout,
    );
    return (result['devices'] as List)
        .map((row) {
          final data = row as Map;
          final id = data['id'] as String;
          if (!_uuid.hasMatch(id)) throw const FormatException('Invalid TV ID');
          return NearbyTv(id, TvDeviceKind.parse(data['kind']));
        })
        .toList(growable: false);
  }

  Future<void> requestNearby(NearbyTv tv, String token) async {
    if (!_uuid.hasMatch(tv.id)) throw const FormatException('Invalid TV ID');
    await _client.request(
      '/v1/tv/nearby/${tv.id}/request',
      body: {},
      token: token,
      timeout: _timeout,
    );
  }

  Future<List<OnlineTv>> online(String token) async {
    final result = await _client.request(
      '/v1/tv/online',
      get: true,
      token: token,
      timeout: _timeout,
    );
    return (result['devices'] as List)
        .map((row) {
          final data = row as Map;
          final id = data['id'] as String;
          if (!_uuid.hasMatch(id)) throw const FormatException('Invalid TV ID');
          return OnlineTv(
            id,
            TvDeviceKind.parse(data['kind']),
            OnlineTvStatus.values.byName(data['status'] as String),
            lan: _lan(data['lan'], id),
          );
        })
        .toList(growable: false);
  }

  Future<String?> connectOnline(OnlineTv tv, String token) async {
    if (!_uuid.hasMatch(tv.id)) throw const FormatException('Invalid TV ID');
    final result = await _client.request(
      '/v1/tv/online/${tv.id}/connect?remote=true',
      body: {},
      token: token,
      timeout: _timeout,
    );
    return _remoteId(result);
  }

  TvLanPeer? _lan(Object? raw, String deviceId) {
    final peer = TvLanPeer.fromJson(raw);
    return peer?.id == deviceId ? peer : null;
  }

  Future<TvHeartbeat> onlineHeartbeat(
    String id,
    String token, {
    TvDeviceKind? kind,
    TvLanPeer? lan,
  }) async {
    if (!_uuid.hasMatch(id)) throw const FormatException('Invalid TV ID');
    final deviceKind =
        kind ?? (browser ? TvDeviceKind.web : TvDeviceKind.android);
    Future<Map<String, dynamic>> heartbeat(
      TvDeviceKind kind,
      TvLanPeer? peer,
    ) => _client.request(
      '/v1/tv/online/$id/heartbeat?remote=true',
      body: {
        'kind': kind.name,
        if (peer != null)
          'lan': {'host': peer.host, 'port': peer.port, 'name': peer.name},
      },
      token: token,
      timeout: _timeout,
    );
    Map<String, dynamic> result;
    try {
      result = await heartbeat(deviceKind, lan);
    } on AppClientFailure catch (error) {
      if (error.status != 422 ||
          (lan == null && deviceKind != TvDeviceKind.windows)) {
        rethrow;
      }
      // Older NAS versions reject the optional presence fields.
      result = await heartbeat(
        deviceKind == TvDeviceKind.windows ? TvDeviceKind.android : deviceKind,
        null,
      );
    }
    return (
      connected: result['connected'] as bool,
      remoteId: _remoteId(result),
    );
  }

  String? _remoteId(Map<String, dynamic> result) {
    final id = result['remoteId'] as String?;
    if (id != null && !_uuid.hasMatch(id)) {
      throw const FormatException('Invalid TV remote ID');
    }
    return id;
  }

  Future<Map<String, dynamic>> _remote(
    String tvId,
    String id,
    String operation,
    String token, {
    Map<String, dynamic> body = const {},
  }) {
    if (!_uuid.hasMatch(tvId) || !_uuid.hasMatch(id)) {
      throw const FormatException('Invalid TV remote');
    }
    return _client.request(
      '/v1/tv/online/$tvId/remote/$id/$operation',
      body: body,
      token: token,
      timeout: _timeout,
    );
  }

  Future<bool> remoteStatus(String tvId, String id, String token) async =>
      (await _remote(tvId, id, 'status', token))['connected'] as bool;

  Future<void> remoteKey(
    String tvId,
    String id,
    TvRemoteKey key,
    String token,
  ) async {
    await _remote(tvId, id, 'key', token, body: {'key': key.name});
  }

  Future<void> remoteOpen(
    String tvId,
    String id,
    TvLaunchRequest launch,
    String token,
  ) async {
    await _remote(tvId, id, 'open', token, body: launch.toJson());
  }

  Future<List<TvRemoteCommand>> readRemote(
    String tvId,
    String id,
    String token,
  ) async {
    final result = await _remote(tvId, id, 'read', token);
    final commands = result['commands'] as List?;
    if (commands == null) {
      return (result['keys'] as List)
          .map<TvRemoteCommand>(
            (key) =>
                (key: TvRemoteKey.values.byName(key as String), launch: null),
          )
          .toList(growable: false);
    }
    return commands
        .map<TvRemoteCommand>(
          (item) => switch (item) {
            {'key': final String key} => (
              key: TvRemoteKey.values.byName(key),
              launch: null,
            ),
            {
              'open': {
                'gameId': final String game,
                'target': final String target,
              },
            } =>
              (
                key: null,
                launch: TvLaunchRequest(
                  game,
                  TvLaunchTarget.values.byName(target),
                ),
              ),
            _ => throw const FormatException('Invalid TV command'),
          },
        )
        .toList(growable: false);
  }

  Future<void> disconnectRemote(String tvId, String id, String token) async {
    await _remote(tvId, id, 'disconnect', token);
  }

  Future<void> stopOnline(String id, String token) async {
    if (!_uuid.hasMatch(id)) throw const FormatException('Invalid TV ID');
    await _client.request(
      '/v1/tv/online/$id/stop',
      body: {},
      token: token,
      timeout: _timeout,
    );
  }

  Future<TvDeviceKind> inspect(String code, String token) async {
    final result = await _client.request(
      '/v1/tv/inspect',
      body: {'code': code},
      token: token,
      timeout: _timeout,
    );
    return TvDeviceKind.parse(result['kind']);
  }

  Future<void> approve(String code, String token) async {
    await _client.request(
      '/v1/tv/approve',
      body: {'code': code},
      token: token,
      timeout: _timeout,
    );
  }

  Future<List<ConnectedTv>> devices(String token) async {
    final result = await _client.request(
      '/v1/tv/devices',
      get: true,
      token: token,
      timeout: _timeout,
    );
    return (result['devices'] as List)
        .map((row) {
          final data = row as Map;
          return ConnectedTv(
            data['id'] as String,
            TvDeviceKind.parse(data['device_kind']),
            DateTime.parse(data['created_at'] as String),
          );
        })
        .toList(growable: false);
  }

  Future<void> revoke(String id, String token) async {
    if (!_uuid.hasMatch(id)) {
      throw const FormatException('Invalid session ID');
    }
    await _client.request(
      '/v1/tv/devices/$id/revoke',
      body: {},
      token: token,
      timeout: _timeout,
    );
  }
}
