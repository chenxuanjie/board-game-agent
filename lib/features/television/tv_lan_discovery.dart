import 'dart:async';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

import 'tv_lan_protocol.dart';

bool get canDiscoverLocalTvs =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.windows);

Future<void> advertiseLocalTv(BonsoirBroadcast advertisement) async {
  await advertisement.initialize().timeout(const Duration(seconds: 5));
  await advertisement.start().timeout(const Duration(seconds: 5));
}

BonsoirBroadcast tvAdvertisement(TvLanPeer peer) => BonsoirBroadcast(
  printLogs: false,
  service: BonsoirService(
    name: peer.name ?? 'Board Game Agent TV',
    type: tvLanService,
    port: peer.port,
    attributes: {'id': peer.id!, 'v': '$tvLanProtocol'},
  ),
);

/// Lives only while the device picker is active.
class TvLanDiscovery extends ChangeNotifier {
  final _peers = <String, TvLanPeer>{};
  final _idsByService = <String, String>{};
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _events;
  bool _disposed = false;
  VoidCallback? _cancelStartup;

  List<TvLanPeer> get peers => _peers.values.toList(growable: false);

  Future<void> start() async {
    if (_disposed || !canDiscoverLocalTvs || _discovery != null) return;
    final discovery = BonsoirDiscovery(type: tvLanService, printLogs: false);
    _discovery = discovery;
    try {
      await _startup(discovery.initialize());
      if (!identical(_discovery, discovery)) return;
      _events = discovery.eventStream?.listen((event) {
        if (!identical(_discovery, discovery)) return;
        switch (event) {
          case BonsoirDiscoveryServiceFoundEvent(:final service):
            if (service.hostAddresses.isEmpty) {
              unawaited(
                service
                    .resolve(discovery.serviceResolver)
                    .catchError((Object _) {}),
              );
            } else {
              _resolved(service);
            }
          case BonsoirDiscoveryServiceResolvedEvent(:final service) ||
              BonsoirDiscoveryServiceUpdatedEvent(:final service):
            _resolved(service);
          case BonsoirDiscoveryServiceLostEvent(:final service):
            if (_peers.remove(_idsByService.remove(service.name)) != null) {
              notifyListeners();
            }
          default:
            break;
        }
      }, onError: (Object _) {});
      await _startup(discovery.start());
    } catch (_) {
      if (identical(_discovery, discovery)) await stop();
    }
  }

  void _resolved(BonsoirService service) {
    final id = service.attributes['id'];
    final host = service.hostAddresses.where(isTvLanAddress).firstOrNull;
    if (!isTvDeviceId(id) ||
        host == null ||
        service.port < 1 ||
        service.port > 65535 ||
        service.attributes['v'] != '$tvLanProtocol') {
      return;
    }
    _idsByService[service.name] = id!;
    _peers[id] = TvLanPeer(
      host: host,
      port: service.port,
      id: id,
      name: service.name,
    );
    notifyListeners();
  }

  Future<void> _startup(Future<void> action) async {
    final result = Completer<void>();
    final timer = Timer(const Duration(seconds: 5), () {
      result.completeError(TimeoutException('TV discovery startup'));
    });
    void cancel() {
      if (!result.isCompleted) {
        result.completeError(StateError('TV discovery stopped'));
      }
    }

    _cancelStartup = cancel;
    unawaited(
      action.then<void>(
        (_) {
          if (!result.isCompleted) result.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    try {
      await result.future;
    } finally {
      timer.cancel();
      if (identical(_cancelStartup, cancel)) _cancelStartup = null;
    }
  }

  Future<void> stop() async {
    final discovery = _discovery;
    if (discovery == null) return;
    final events = _events;
    _discovery = null;
    _events = null;
    _cancelStartup?.call();
    _peers.clear();
    _idsByService.clear();
    if (!_disposed) notifyListeners();
    await events?.cancel();
    // Identifiers are per discovery. A delayed stop cannot affect a restart.
    unawaited(discovery.stop().catchError((Object _) {}));
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
