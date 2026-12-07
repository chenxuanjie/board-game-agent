import 'dart:convert';

const tvLanProtocol = 1;
const tvLanPort = 8765;
const tvLanPath = '/ws';
const tvLanService = '_boardgame-tv._tcp';
const tvWebOrigin = String.fromEnvironment(
  'BOARD_TV_WEB_ORIGIN',
  defaultValue: 'https://cznas.pp.ua:8084',
);

final _uuid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');
final tvLanCodePattern = RegExp(r'^\d{6}$');

bool isTvDeviceId(Object? value) => value is String && _uuid.hasMatch(value);

/// The first protocol version uses private IPv4 addresses. Numeric parsing
/// avoids accidental DNS or proxy routing of a candidate supplied by discovery.
bool isTvLanAddress(String host, {bool loopback = false}) {
  final octets = host.split('.');
  if (octets.length != 4) return false;
  final parts = <int>[];
  for (final octet in octets) {
    final value = int.tryParse(octet);
    if (value == null || value < 0 || value > 255 || '$value' != octet) {
      return false;
    }
    parts.add(value);
  }
  return parts[0] == 10 ||
      (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31) ||
      (parts[0] == 192 && parts[1] == 168) ||
      (loopback && host == '127.0.0.1');
}

class TvLanPeer {
  TvLanPeer({
    required this.host,
    this.port = tvLanPort,
    this.id,
    this.name,
    bool allowLoopback = false,
  }) {
    if (!isTvLanAddress(host, loopback: allowLoopback) ||
        port < 1 ||
        port > 65535 ||
        (id != null && !isTvDeviceId(id))) {
      throw const FormatException('Invalid TV LAN endpoint');
    }
  }

  final String host;
  final int port;
  final String? id;
  final String? name;
  Uri get endpoint =>
      Uri(scheme: 'ws', host: host, port: port, path: tvLanPath);
  String get address => '$host:$port';

  static TvLanPeer manual(String address) {
    final parts = address.trim().split(':');
    if (parts.length > 2) throw const FormatException('Invalid TV address');
    return TvLanPeer(
      host: parts.first,
      port: parts.length == 1 ? tvLanPort : int.parse(parts.last),
    );
  }

  static TvLanPeer? fromJson(Object? value) {
    if (value case {
      'host': final String host,
      'port': final int port,
      'id': final String id,
    }) {
      try {
        return TvLanPeer(
          host: host,
          port: port,
          id: id,
          name: value['name'] is String ? value['name'] as String : null,
        );
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'host': host,
    'port': port,
    'id': id,
    'name': name,
  };
}

class TvLanPairing {
  const TvLanPairing(this.peer, this.code);

  final TvLanPeer peer;
  final String code;

  String link({String origin = tvWebOrigin}) {
    final route = Uri(
      path: '/connect-tv',
      queryParameters: {
        'id': peer.id!,
        'host': peer.host,
        'port': '${peer.port}',
        'code': code,
      },
    );
    return Uri.parse(
      origin,
    ).replace(path: '/', fragment: route.toString()).toString();
  }

  static TvLanPairing? parse(String input) {
    try {
      final url = Uri.parse(input.trim());
      final route = url.hasFragment ? Uri.parse(url.fragment) : url;
      if (route.path != '/connect-tv') return null;
      final query = route.queryParameters;
      final code = query['code'];
      if ((url.hasScheme && url.scheme != 'https') ||
          !isTvDeviceId(query['id']) ||
          code == null ||
          !tvLanCodePattern.hasMatch(code)) {
        return null;
      }
      final peer = TvLanPeer(
        host: query['host']!,
        port: int.parse(query['port']!),
        id: query['id'],
      );
      return TvLanPairing(peer, code);
    } catch (_) {
      return null;
    }
  }
}

class TvLanFault implements Exception {
  const TvLanFault(this.code, this.message);
  final int code;
  final String message;

  @override
  String toString() => 'TvLanFault($code): $message';

  static const pairingRequired = -32001;
  static const invalidCode = -32002;
  static const wrongDevice = -32003;
  static const incompatible = -32004;
  static const unavailable = -32005;
  static const commandFailed = -32006;
  static const busy = -32007;
}

class TvLanState {
  const TvLanState(this.revision, this.screen, {this.gameId, this.page});
  final int revision;
  final String screen;
  final String? gameId;
  final int? page;

  Map<String, Object?> toJson() => {
    'revision': revision,
    'screen': screen,
    'gameId': gameId,
    'page': page,
  };

  static TvLanState parse(Object? value) {
    if (value case {
      'revision': final int revision,
      'screen': final String screen,
    }) {
      if (revision >= 0 &&
          const {
            'discover',
            'catalog',
            'detail',
            'rulebook',
          }.contains(screen)) {
        return TvLanState(
          revision,
          screen,
          gameId: value['gameId'] as String?,
          page: value['page'] as int?,
        );
      }
    }
    throw const FormatException('Invalid TV state');
  }
}

Map<String, dynamic> tvRpcObject(Object? frame) {
  if (frame is! String || frame.length > 8192) {
    throw const FormatException('Invalid TV frame');
  }
  final decoded = jsonDecode(frame);
  if (decoded is! Map<String, dynamic> || decoded['jsonrpc'] != '2.0') {
    throw const FormatException('Invalid JSON-RPC envelope');
  }
  return decoded;
}
