import 'dart:async';
import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/localization/app_copy.dart';
import '../identity/services/service_identity_gateway.dart';
import '../identity/state/account_runtime.dart';
import '../identity/state/auth_session_provider.dart';
import '../identity/services/tv_pairing_client.dart';
import '../identity/services/tv_remote_session.dart';
import '../settings/state/app_settings_provider.dart';
import 'tv_lan_client.dart';
import 'tv_lan_protocol.dart';

final tvControllerProvider = Provider((ref) {
  final controller = TvController(ref);
  ref.listen(
    accountStatusProvider.select((a) => (a?.key, a?.session.scopeKey)),
    (old, next) {
      controller.accountChanged();
    },
  );
  ref.onDispose(controller.dispose);
  return controller;
});

class TvController extends ChangeNotifier with WidgetsBindingObserver {
  TvController(this.ref, {TvLanConnector? connector})
    : _tvLanConnector = connector ?? TvLanClient.open {
    WidgetsBinding.instance.addObserver(this);
  }
  final Ref ref;
  final TvLanConnector _tvLanConnector;
  bool _disposed = false;
  bool _accepting = false;
  AppCopy get copy => ref.read(appCopyProvider);
  AccountRuntime? get _account => ref.read(accountStatusProvider)?.actions;
  String? get currentAccountScope => _account?.currentAccountScope;
  Future<void> signOut() async {
    await _account?.signOut();
  }

  bool get isSignedIn => _account?.isSignedIn == true;
  String get displayName => _account?.displayName ?? '';
  AuthSession get _auth => ref.read(authSessionProvider.notifier);
  Future<String> _verifiedAccessToken() => _auth.accessToken();
  ServiceIdentityGateway _requireServiceGateway() =>
      _auth.serviceGateway ?? (throw StateError('应用服务尚未就绪'));

  void accountChanged() {
    ++_localTvIntent;
    tvRemote.clear();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    tvRemote.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    tvRemote.clear();
    tvRemote.dispose();
    super.dispose();
  }

  Future<TvPairingTicket> startTvPairing() async {
    var gateway = _auth.serviceGateway;
    if (gateway == null) {
      await _account?.initialize();
      if (_disposed) {
        throw const AppClientFailure('页面已关闭', code: 'cancelled');
      }
      if (isSignedIn) {
        throw const IdentityFailure(IdentityFailureCode.sessionRejected);
      }
      gateway = _auth.serviceGateway;
      if (gateway == null) {
        if (kIsWeb && _account?.connection.isConfigured != true) {
          AppJsonClient.parseOrigin(Uri.base.origin);
        }
        throw StateError('应用服务尚未就绪');
      }
    }
    try {
      return await gateway.startTvPairing();
    } on AppClientFailure catch (error) {
      if (error.status != 409 || !gateway.browser) rethrow;
      // Restore first so a genuine signed-in cookie from another tab is adopted
      // rather than logged out; only clear a confirmed unauthenticated 409.
      await _account?.restore();
      if (_disposed || !identical(gateway, _auth.serviceGateway)) rethrow;
      if (isSignedIn) {
        throw const IdentityFailure(IdentityFailureCode.sessionRejected);
      }
      if (_auth.snapshot.error != null) rethrow;
      await gateway.resetStaleBrowserPairingSession();
      if (_disposed || !identical(gateway, _auth.serviceGateway)) rethrow;
      return gateway.startTvPairing();
    }
  }
  Future<void> cancelTvPairing(TvPairingTicket ticket) async {
    if (!_disposed) await _auth.serviceGateway?.tvPairing.cancel(ticket);
  }

  Future<TvPairingResult> pollTvPairing(
    TvPairingTicket ticket, {
    required bool Function() isCurrent,
    String? confirmationId,
  }) async {
    final gateway = _requireServiceGateway();
    final response = await gateway.tvPairing.poll(
      ticket,
      confirmationId: confirmationId,
    );
    final status = response['status'] as String;
    if (status != 'approved') {
      return (
        status: status,
        request: status == 'confirmation_required'
            ? TvLoginRequest(
                response['confirmation_id'] as String,
                response['account_name'] as String,
              )
            : null,
      );
    }
    if (_disposed ||
        !isCurrent() ||
        isSignedIn ||
        _auth.isBusy ||
        _accepting ||
        !identical(gateway, _auth.serviceGateway)) {
      await gateway.tvPairing.cancel(ticket);
      return (status: 'cancelled', request: null);
    }
    _accepting = true;
    try {
      await gateway.acceptTvPairing(response);
      if (_disposed ||
          !isCurrent() ||
          !identical(gateway, _auth.serviceGateway)) {
        await gateway.signOut();
        return (status: 'cancelled', request: null);
      }
      await _account!.restore();
      if (_disposed || !isSignedIn) throw StateError('电视会话验证失败');
      return (status: 'approved', request: null);
    } finally {
      _accepting = false;
    }
  }

  late final tvRemote = TvRemoteSession(readStatus: tvRemoteStatus)
    ..addListener(_releaseEndedTvLink);
  _LocalTvLink? _localTv;
  int _localTvIntent = 0;

  _LocalTvLink? _localLink(String tvId, String id) {
    final local = _localTv;
    return local != null && local.tvId == tvId && local.id == id ? local : null;
  }

  void _releaseEndedTvLink() {
    final local = _localTv;
    if (local == null || tvRemote.matches(local.tvId, local.id)) return;
    _localTv = null;
    unawaited(local.client.close());
  }

  Future<TvLanPeer> connectLocalTv(
    TvLanPeer peer, {
    String? code,
    Future<String?> Function()? requestCode,
    required bool Function() active,
  }) async {
    final intent = ++_localTvIntent;
    final scope = currentAccountScope;
    final client = await _tvLanConnector(
      peer,
      code: code,
      requestCode: requestCode,
    );
    bool current() =>
        !_disposed &&
        intent == _localTvIntent &&
        scope == currentAccountScope &&
        active();
    try {
      if (!current()) {
        throw const TvLanFault(
          TvLanFault.pairingRequired,
          'Connection cancelled',
        );
      }
      final existing = tvRemote.connection;
      if (existing != null) {
        final oldLocal = _localLink(existing.tvId, existing.remoteId);
        final oldRelay = oldLocal == null
            ? existing.remoteId
            : oldLocal.relayId;
        tvRemote.clear();
        if (oldRelay != null) {
          // The old NAS session is cleanup work. An unreachable NAS must
          // never block attaching the newly authorized local socket.
          unawaited(
            _closeRelay(existing.tvId, oldRelay).catchError((Object _) {}),
          );
        }
      }
      final link = _LocalTvLink(const Uuid().v4(), client);
      _localTv = link;
      tvRemote.attach(
        link.tvId,
        link.id,
        transport: TvRemoteTransport.lan,
        state: client.state.value,
      );
      _observeLocalTv(link);
      return client.peer;
    } catch (_) {
      await client.close();
      rethrow;
    }
  }

  void _observeLocalTv(_LocalTvLink link) {
    final client = link.client;
    client.state.addListener(() {
      if (identical(_localTv, link) &&
          identical(link.client, client) &&
          link.relayId == null) {
        tvRemote.updateTransport(TvRemoteTransport.lan, client.state.value);
      }
    });
  }

  Future<bool> _localTvStatus(_LocalTvLink link) async {
    final relay = link.relayId;
    final tvId = link.tvId;
    if (relay != null) {
      return _relayStatus(tvId, relay);
    }
    if (link.client.isOpen) {
      try {
        await link.client.call('tv.state');
        return true;
      } on TvLanFault catch (error) {
        if (error.code != TvLanFault.unavailable) rethrow;
        await link.client.close();
      }
    }
    try {
      final client = await _tvLanConnector(
        link.client.peer,
        connectTimeout: const Duration(seconds: 3),
      );
      if (!identical(_localTv, link)) {
        await client.close();
        return false;
      }
      await link.client.close();
      link.client = client;
      _observeLocalTv(link);
      tvRemote.updateTransport(TvRemoteTransport.lan, client.state.value);
      return true;
    } on TvLanFault catch (error) {
      if (error.code != TvLanFault.unavailable) return false;
    }
    if (!identical(_localTv, link) || !isSignedIn) return false;
    final online = (await onlineTvs()).where((tv) => tv.id == tvId).firstOrNull;
    if (online == null || !identical(_localTv, link)) return false;
    final pairing = _requireServiceGateway().tvPairing;
    final token = await _verifiedAccessToken();
    if (!identical(_localTv, link)) return false;
    final remote = await pairing.connectOnline(online, token);
    if (remote == null) return false;
    if (!identical(_localTv, link)) {
      await pairing.disconnectRemote(tvId, remote, token);
      return false;
    }
    link.relayId = remote;
    tvRemote.updateTransport(TvRemoteTransport.relay);
    return pairing.remoteStatus(tvId, remote, token);
  }

  Future<TvDeviceKind> inspectTv(String code) async {
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.inspect(code, await _verifiedAccessToken());
  }

  Future<void> approveTv(String code) async {
    final pairing = _requireServiceGateway().tvPairing;
    await pairing.approve(code, await _verifiedAccessToken());
  }

  Future<List<NearbyTv>> nearbyTvs() async {
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.nearby(await _verifiedAccessToken());
  }

  Future<void> requestNearbyTv(NearbyTv tv) async {
    final pairing = _requireServiceGateway().tvPairing;
    await pairing.requestNearby(tv, await _verifiedAccessToken());
  }

  Future<List<OnlineTv>> onlineTvs() async {
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.online(await _verifiedAccessToken());
  }

  Future<String?> connectOnlineTv(OnlineTv tv) async {
    final active = tvRemote.connection;
    if (active != null && active.tvId == tv.id) return active.remoteId;
    if (active != null) {
      await disconnectTvRemote(active.tvId, active.remoteId);
    }
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.connectOnline(tv, await _verifiedAccessToken());
  }

  Future<TvHeartbeat> heartbeatOnlineTv(
    String id, {
    TvDeviceKind? kind,
    TvLanPeer? lan,
  }) async {
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.onlineHeartbeat(
      id,
      await _verifiedAccessToken(),
      kind: kind,
      lan: lan,
    );
  }

  Future<bool> tvRemoteStatus(String tvId, String id) {
    final local = _localLink(tvId, id);
    return local == null ? _relayStatus(tvId, id) : _localTvStatus(local);
  }

  Future<bool> _relayStatus(String tvId, String id) async {
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.remoteStatus(tvId, id, await _verifiedAccessToken());
  }

  Future<void> sendTvRemoteKey(String tvId, String id, TvRemoteKey key) async {
    final local = _localLink(tvId, id);
    if (local != null && local.relayId == null) {
      await local.client.call('tv.key', {'key': key.name});
      return;
    }
    final pairing = _requireServiceGateway().tvPairing;
    await pairing.remoteKey(
      tvId,
      local?.relayId ?? id,
      key,
      await _verifiedAccessToken(),
    );
  }

  Future<void> sendTvLaunch(
    String tvId,
    String id,
    TvLaunchRequest launch,
  ) async {
    final local = _localLink(tvId, id);
    if (local != null && local.relayId == null) {
      await local.client.call('tv.open', launch.toJson());
      return;
    }
    final pairing = _requireServiceGateway().tvPairing;
    await pairing.remoteOpen(
      tvId,
      local?.relayId ?? id,
      launch,
      await _verifiedAccessToken(),
    );
  }

  Future<List<TvRemoteCommand>> readTvRemote(String tvId, String id) async {
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.readRemote(tvId, id, await _verifiedAccessToken());
  }

  Future<void> _closeRelay(String tvId, String remoteId) async {
    final pairing = _requireServiceGateway().tvPairing;
    await pairing.disconnectRemote(
      tvId,
      remoteId,
      await _verifiedAccessToken(),
    );
  }

  Future<void> disconnectTvRemote(String tvId, String id) async {
    final local = _localLink(tvId, id);
    if (local == null || local.relayId != null) {
      await _closeRelay(tvId, local?.relayId ?? id);
    }
    if (local != null) await local.client.close();
    if (tvRemote.matches(tvId, id)) tvRemote.clear();
  }

  Future<void> stopOnlineTv(String id) async {
    final pairing = _requireServiceGateway().tvPairing;
    await pairing.stopOnline(id, await _verifiedAccessToken());
  }

  Future<List<ConnectedTv>> connectedTvs() async {
    final pairing = _requireServiceGateway().tvPairing;
    return pairing.devices(await _verifiedAccessToken());
  }

  Future<void> revokeTv(String id) async {
    final pairing = _requireServiceGateway().tvPairing;
    await pairing.revoke(id, await _verifiedAccessToken());
  }
}

class _LocalTvLink {
  _LocalTvLink(this.id, this.client);

  final String id;
  TvLanClient client;
  String? relayId;

  String get tvId => client.peer.id!;
}
