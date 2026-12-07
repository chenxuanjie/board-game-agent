import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../television/tv_lan_client.dart';
import '../../television/tv_lan_protocol.dart';
// Use the existing platform proxy policy instead of an ad-hoc HTTP client.
import '../../../core/network/app_http_client.dart';
import '../../../app/state/app_controller.dart';
import '../models/service_configuration.dart';
import '../../community/services/game_comments_service.dart';
import '../../community/services/board_public_sync.dart';
import '../../community/services/public_publication.dart';
import 'saved_login_store.dart';
import 'tv_pairing_client.dart';
import 'tv_remote_session.dart';
import 'service_identity_gateway.dart';
import 'board_personal_store.dart';
import '../../games/services/service_game_statistics.dart';
import '../../games/models/game_vote_record.dart';

/// Owns the sole app-service identity and the account's local workspace.
/// Resource configuration is independent and never supplies login credentials.
final class AccountService extends ChangeNotifier with WidgetsBindingObserver {
  AccountService({
    required AppController controller,
    IdentitySessionStorage? savedLoginStorage,
    Future<IdentityGateway> Function(ServiceConfiguration)? gatewayFactory,
    RefreshSessionStore Function(ServiceConfiguration)? sessionStoreFactory,
    http.Client Function()? httpClientFactory,
    PublicSyncFactory? publicSyncFactory,
    Future<BoardPersonalStore> Function(String scope, String datasetId)?
    personalStoreFactory,
    Future<void> Function(String?)? switchScope,
    bool? signInSupported,
    bool? browserAccounts,
    Uri? browserOrigin,
    TvLanConnector? tvLanConnector,
  }) : _tvLanConnector = tvLanConnector ?? TvLanClient.open,
       _controller = controller,
       _savedLogins = SavedLoginStore(storage: savedLoginStorage),
       _gatewayFactory = gatewayFactory,
       _storeFactory = sessionStoreFactory,
       _httpClientFactory = httpClientFactory ?? createAppHttpClient,
       _publicSyncFactory = publicSyncFactory ?? BoardPublicSync.open,
       _personalStoreFactory = personalStoreFactory ?? BoardPersonalStore.open,
       _switchScope = switchScope,
       _browserOrigin = browserOrigin,
       usesWebAccount = browserAccounts ?? kIsWeb,
       supportsSignIn = signInSupported ?? true {
    _controller.configureAccountReactions(requireAccount: true);
  }

  static const authenticationTimeout = Duration(seconds: 45);
  static const serviceOriginKey = 'board_game_agent.app_service.origin.v1';
  final AppController _controller;
  final bool usesWebAccount, supportsSignIn;
  final Uri? _browserOrigin;
  final TvLanConnector _tvLanConnector;
  final Future<IdentityGateway> Function(ServiceConfiguration)? _gatewayFactory;
  final RefreshSessionStore Function(ServiceConfiguration)? _storeFactory;
  final http.Client Function() _httpClientFactory;
  final PublicSyncFactory _publicSyncFactory;
  final Future<BoardPersonalStore> Function(String scope, String datasetId)
  _personalStoreFactory;
  final Future<void> Function(String?)? _switchScope;
  final SavedLoginStore _savedLogins;
  ServiceConfiguration? _serviceConfiguration;
  IdentityGateway? _gateway;
  IdentityController? _identity;
  Timer? _verificationTimer;
  bool _disposed = false,
      _initializing = false,
      _signingIn = false,
      _scopeChanging = false,
      _observing = false;
  String? _setupError, _scopeError, _appliedScope, _requestedScope, _nickname;
  final _scopeGeneration = WorkspaceGeneration();
  final _loginGeneration = WorkspaceGeneration();
  Future<void> _scopeQueue = Future.value();
  BoardPersonalStore? _personalStore;
  AppJsonClient? _businessClient;
  GameCommentsService? _comments;
  BoardPublicSync? _publicSync;
  String? _publicSyncError;
  final _publicGeneration = WorkspaceGeneration();
  final _statisticsReaders = <String, ServiceGameStatistics>{};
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

  String? _tvRemoteScope;

  /// The application shell owns native discovery; public sync never installs.
  Future<void> Function(Uri, List<PublicPublication>)? onPublications;
  String? get publicSyncError => _publicSyncError ?? _publicSync?.error;
  final _personalWatchers = <StreamSubscription<dynamic>>[];
  _PersonalRefresh? _personalRefresh;
  bool _personalForeground = true;
  String? get personalSyncError => _personalStore?.syncError;

  AppController get controller => _controller;
  ServiceConfiguration? get serviceConfiguration => _serviceConfiguration;
  String get serviceAddress => _serviceConfiguration?.origin.origin ?? '';
  IdentityUser? get user => _identity?.user;
  bool get isConfigured => _serviceConfiguration != null;
  bool get isSignedIn => user != null;
  bool get isOffline =>
      user != null && _identity?.state.trust == IdentityTrust.cached;
  bool get isBusy =>
      _initializing ||
      _signingIn ||
      _scopeChanging ||
      (_identity?.busy ?? false);
  bool get dataScopeReady => !_scopeChanging && _scopeError == null;
  bool get needsOtp => const {
    IdentityFailureCode.otpRequired,
    IdentityFailureCode.invalidOtp,
  }.contains(_identity?.failure?.code);
  String? get error =>
      _scopeError ?? _setupError ?? _localizedFailure(_identity?.failure);
  String get displayName =>
      _nickname?.isNotEmpty == true ? _nickname! : user?.displayName ?? '账号';
  String? get currentAccountScope =>
      user == null ? null : _serviceConfiguration!.accountScope(user!.id);
  String get nicknameKey => user == null
      ? 'mobile_profile_nickname'
      : 'app_service.profile.$currentAccountScope.nickname';

  // These capabilities are not supplied by authentication. Their old NAS
  // transports are never attached to a new service session.
  GameCommentsService? get comments => _comments;

  Future<String> aiAccessToken() => _verifiedAccessToken(forAi: true);

  Future<String> _verifiedAccessToken({bool forAi = false}) async {
    final gateway = _gateway,
        current = user,
        generation = _scopeGeneration.current;
    if (gateway is! ServiceIdentityGateway ||
        current == null ||
        _scopeChanging ||
        _disposed) {
      throw StateError(forAi ? '请先登录后使用 Loomex' : '请先登录');
    }
    final token = await gateway.accessToken(current.id);
    if (_disposed ||
        _scopeChanging ||
        !_scopeGeneration.isCurrent(generation) ||
        user?.id != current.id) {
      throw StateError(forAi ? '账号已切换，请重新发送' : '账号已切换，请重试');
    }
    return token;
  }

  ServiceIdentityGateway? get _serviceGateway => switch (_gateway) {
    final ServiceIdentityGateway gateway => gateway,
    _ => null,
  };

  ServiceIdentityGateway _requireServiceGateway() =>
      _serviceGateway ?? (throw StateError('应用服务尚未就绪'));

  Future<TvPairingTicket> startTvPairing() =>
      _requireServiceGateway().startTvPairing();

  Future<TvPairingResult> pollTvPairing(
    TvPairingTicket ticket, {
    required bool Function() isCurrent,
    String? confirmationId,
  }) async {
    final gateway = _requireServiceGateway();
    final identity = _identity!;
    final response = await gateway.tvPairing.poll(
      ticket,
      confirmationId: confirmationId,
    );
    final status = response['status'] as String;
    if (status != 'approved') {
      final request = status == 'confirmation_required'
          ? TvLoginRequest(
              response['confirmation_id'] as String,
              response['account_name'] as String,
            )
          : null;
      return (status: status, request: request);
    }
    if (_disposed ||
        !isCurrent() ||
        isSignedIn ||
        isBusy ||
        !identical(gateway, _gateway)) {
      await gateway.tvPairing.cancel(ticket);
      return (status: 'cancelled', request: null);
    }
    final generation = _loginGeneration.advance();
    _signingIn = true;
    notifyListeners();
    try {
      await gateway.acceptTvPairing(response);
      if (_disposed || !_loginGeneration.isCurrent(generation)) {
        return (status: 'cancelled', request: null);
      }
      if (!isCurrent()) {
        await gateway.signOut();
        return (status: 'cancelled', request: null);
      }
      await identity.restore();
      await _scopeQueue;
      if (_disposed || !_loginGeneration.isCurrent(generation)) {
        return (status: 'cancelled', request: null);
      }
      if (!isSignedIn) throw StateError('电视会话验证失败');
      return (status: 'approved', request: null);
    } finally {
      _signingIn = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> cancelTvPairing(TvPairingTicket ticket) async {
    await _serviceGateway?.tvPairing.cancel(ticket);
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

  List<SavedLogin> get savedLogins => _savedLogins.entries
      .where((e) => e.environment == _serviceConfiguration?.environmentId)
      .toList(growable: false);
  String? _savedLoginError;
  String? get savedLoginError => _savedLoginError;
  bool _savedLoginNeedsReload = false;
  bool get savedLoginNeedsReload => _savedLoginNeedsReload;
  Future<void> loadSavedLogins() async {
    if (usesWebAccount || _disposed) return;
    try {
      await _savedLogins.load();
      _savedLoginError = null;
      _savedLoginNeedsReload = false;
    } catch (_) {
      _savedLoginError = '无法读取已保存账号，请重试';
      _savedLoginNeedsReload = true;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> forgetSavedLogin(SavedLogin entry) async {
    if (isBusy || _disposed) return;
    try {
      await _savedLogins.forget(entry);
      _savedLoginError = null;
    } catch (_) {
      _savedLoginError = '已保存账号未移除，请重试';
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    if (_initializing || _disposed) return;
    if (_identity != null) {
      if (_serviceConfiguration case final config?) {
        _controller.configureApplicationLibrary(config.origin);
      }
      await restore();
      return;
    }
    _initializing = true;
    if (!_observing && supportsSignIn) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final address = usesWebAccount
          ? (_browserOrigin ?? Uri.base).origin
          : prefs.getString(serviceOriginKey) ??
                ServiceConfiguration.defaultUpdateOrigin;
      if (address.isNotEmpty) {
        _serviceConfiguration = ServiceConfiguration(Uri.parse(address));
        await _connect();
      }
      _setupError = null;
      unawaited(loadSavedLogins());
    } catch (_) {
      _setupError = '账号服务连接未完成，请重试';
    } finally {
      _initializing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> configureService(String address) async {
    if (usesWebAccount) throw StateError('账号服务由当前站点管理');
    if (isBusy || isSignedIn || _disposed) throw StateError('请先退出账号');
    final next = ServiceConfiguration(Uri.parse(address.trim()));
    _initializing = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(serviceOriginKey, next.origin.origin)) {
        throw StateError('Service configuration could not be saved');
      }
      await _disconnect();
      _serviceConfiguration = next;
      _setupError = null;
      await _connect(restoreSession: false);
    } finally {
      _initializing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _connect({bool restoreSession = true}) async {
    final config = _serviceConfiguration!;
    _controller.configureApplicationLibrary(config.origin);
    IdentityGateway gateway;
    if (_gatewayFactory != null) {
      gateway = await _gatewayFactory(config);
    } else {
      final key =
          'board_game_agent.app_service.session.v1.${config.environmentId}';
      final client = AppJsonClient(
        config.origin,
        applicationId: ServiceConfiguration.applicationId,
        client: _httpClientFactory(),
        baseUri: usesWebAccount
            ? config.origin.resolve('/api/')
            : config.origin.resolve('/'),
        requestTimeout: const Duration(seconds: 40),
      );
      final adapter = ServiceIdentityGateway(
        configuration: config,
        client: client,
        browser: usesWebAccount,
        store:
            _storeFactory?.call(config) ??
            (usesWebAccount
                ? BrowserLogoutStore(key)
                : NativeSessionStore(key: key)),
      );
      try {
        await adapter.initialize();
      } catch (_) {
        await adapter.dispose();
        rethrow;
      }
      gateway = adapter;
    }
    if (_disposed) {
      await gateway.dispose();
      return;
    }
    _gateway = gateway;
    _identity = IdentityController(
      gateway: gateway,
      requestTimeout: authenticationTimeout,
      signInTimeout: authenticationTimeout,
      failedSignInCleanupTimeout: const Duration(seconds: 8),
    )..addListener(_identityChanged);
    if (restoreSession) await _identity!.initialize();
    _identityChanged();
    if (_comments == null && _requestedScope == null) _queueScope(null);
    await _scopeQueue;
    _verificationTimer?.cancel();
    _verificationTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_disposed && !isBusy && isSignedIn) unawaited(restore());
    });
  }

  void _identityChanged() {
    if (_disposed) return;
    final target = currentAccountScope;
    if (_tvRemoteScope != target) {
      _tvRemoteScope = target;
      if (tvRemote.transport != TvRemoteTransport.lan) tvRemote.clear();
    }
    if (target != _requestedScope ||
        target != _appliedScope && !_scopeChanging) {
      _requestedScope = target;
      _queueScope(target);
    }
    notifyListeners();
  }

  void _queueScope(String? target) {
    final generation = _scopeGeneration.advance();
    _stopPersonalRefresh();
    _scopeChanging = true;
    _scopeError = null;
    _nickname = null;
    _controller.configureAccountReactions(requireAccount: true);
    final config = _serviceConfiguration;
    final selectedUser = user;
    final gateway = _gateway;
    _scopeQueue = _scopeQueue.catchError((Object _) {}).then((_) async {
      if (_disposed || !_scopeGeneration.isCurrent(generation)) return;
      BoardPersonalStore? nextStore;
      try {
        final oldStore = _personalStore;
        await _stopPublicSync();
        _statisticsReaders.clear();
        await _comments?.drain();
        _comments?.dispose();
        _comments = null;
        _businessClient?.close();
        _businessClient = null;
        for (final watcher in _personalWatchers) {
          await watcher.cancel();
        }
        _personalWatchers.clear();
        await oldStore?.database.disconnect();
        final client = config == null
            ? null
            : AppJsonClient(
                config.origin,
                applicationId: ServiceConfiguration.applicationId,
                client: _httpClientFactory(),
                baseUri: config.origin.resolve(usesWebAccount ? '/api/' : '/'),
                maxResponseBytes: 4 * 1024 * 1024,
                requestTimeout: const Duration(seconds: 20),
              );
        _businessClient = client;
        Future<String>? access() =>
            gateway is ServiceIdentityGateway && selectedUser != null
            ? gateway.accessToken(selectedUser.id)
            : null;
        if (target != null &&
            gateway is ServiceIdentityGateway &&
            selectedUser != null &&
            client != null) {
          var dataset = gateway.datasetId;
          if (dataset == null) {
            final result = await client.request(
              '/v1/datasets',
              get: true,
              token: await access(),
            );
            dataset =
                ((result['datasets'] as List).single as Map)['id'] as String;
          }
          nextStore = await _personalStoreFactory(target, dataset);
        }
        if (_disposed || !_scopeGeneration.isCurrent(generation)) {
          await nextStore?.close();
          nextStore = null;
          return;
        }
        if (_switchScope != null) {
          await _switchScope(target);
        } else {
          await _controller.switchIdentityScope(
            target,
            personalStore: nextStore,
          );
        }
        _personalStore = nextStore;
        _controller.configureAccountAi(target);
        nextStore = null;
        await oldStore?.close();
        _appliedScope = target;
        if (_disposed || !_scopeGeneration.isCurrent(generation)) return;
        _scopeChanging = false;
        bool active() =>
            !_disposed &&
            _scopeGeneration.isCurrent(generation) &&
            currentAccountScope == target &&
            !_scopeChanging;
        final token =
            target != null &&
                gateway is ServiceIdentityGateway &&
                selectedUser != null
            ? () => gateway.accessToken(selectedUser.id)
            : null;
        if (client != null && config != null) {
          final scope = target ?? 'public-${config.environmentId}';
          _comments = GameCommentsService(
            client: client,
            scope: scope,
            token: token,
            uid: selectedUser == null
                ? ''
                : sha256
                      .convert(
                        utf8.encode(
                          'board_game_agent.public.v1|${selectedUser.id}',
                        ),
                      )
                      .toString(),
            isActive: active,
            displayName: () => displayName,
          );
          for (final namespace in [
            GameVoteBallot.favoritesNamespace,
            GameVoteBallot.campaign,
          ]) {
            _statisticsReaders[namespace] = ServiceGameStatistics(
              client: client,
              scope: scope,
              namespace: namespace,
              token: token,
              store: _personalStore,
              active: active,
              target: () => namespace == GameVoteBallot.favoritesNamespace
                  ? _controller.favoriteStatistics
                  : _controller.gameVotes,
            );
          }
          _controller.configureAccountReactions(
            scope: scope,
            error: () => publicSyncError,
            publicationError: () => personalSyncError,
            recoverRealtime: retryPublicSync,
            provider: (namespace) => _statisticsReaders[namespace]!,
          );
        }
        if (client != null) unawaited(_startPublicSync(client, active));
        if (_personalStore case final store?) {
          store.addListener(() {
            if (active() && identical(_personalStore, store)) notifyListeners();
          });
          _nickname = (await store.preferences())['nickname'] as String;
          _personalWatchers.add(
            store.watchPersonalChanges().listen(
              (tables) {
                if (active()) {
                  _schedulePersonalRefresh(
                    store,
                    active,
                    conversationsChanged: tables.any(
                      const {
                        'conversations',
                        'messages',
                        'run_checkpoints',
                      }.contains,
                    ),
                  );
                }
              },
              onError: (Object _) {
                /* SDK keeps the database and pending queue. */
              },
            ),
          );
          // First network synchronization never blocks successful local login.
          unawaited(
            store
                .connect(
                  BoardSyncConnector(
                    client: client!,
                    store: store,
                    token: token!,
                    active: active,
                    userId: selectedUser!.id,
                  ),
                )
                .catchError((Object _) {
                  if (active()) {
                    store.syncError = '个人数据已保存在本机，同步未完成';
                    notifyListeners();
                  }
                }),
          );
        }
      } catch (_) {
        await nextStore?.close();
        if (!_disposed && _scopeGeneration.isCurrent(generation)) {
          _scopeError = '账号数据切换未完成，请重试';
        }
      }
      if (!_disposed) notifyListeners();
    });
  }

  void _schedulePersonalRefresh(
    BoardPersonalStore store,
    bool Function() active, {
    required bool conversationsChanged,
  }) {
    if (_disposed || !active() || !identical(_personalStore, store)) return;
    var refresh = _personalRefresh;
    if (refresh == null || !identical(refresh.store, store)) {
      _stopPersonalRefresh();
      refresh = _PersonalRefresh(store, active);
      _personalRefresh = refresh;
    }
    // Keep the intent even if a projection is in flight or the app is paused.
    refresh.pending = true;
    refresh.conversationsPending |= conversationsChanged;
    _armPersonalRefresh(refresh);
  }

  bool _personalRefreshActive(_PersonalRefresh refresh) =>
      !_disposed &&
      identical(_personalRefresh, refresh) &&
      identical(_personalStore, refresh.store) &&
      refresh.active();

  void _armPersonalRefresh(_PersonalRefresh refresh) {
    if (!_personalRefreshActive(refresh) ||
        !_personalForeground ||
        refresh.running ||
        refresh.timer != null ||
        !refresh.pending) {
      return;
    }
    // Coalesce without postponing an existing deadline: sustained changes must
    // not starve the projection. Each follow-up yields through a new timer.
    refresh.timer = Timer(const Duration(milliseconds: 250), () {
      refresh.timer = null;
      unawaited(_refreshPersonalState(refresh));
    });
  }

  Future<void> _refreshPersonalState(_PersonalRefresh refresh) async {
    if (!_personalRefreshActive(refresh) || !_personalForeground) return;
    refresh.pending = false;
    final reloadConversations = refresh.conversationsPending;
    refresh.conversationsPending = false;
    refresh.running = true;
    try {
      final refreshed = await _controller.reloadServicePersonalState(
        reloadConversations: reloadConversations,
      );
      if (!_personalRefreshActive(refresh)) return;
      final nickname =
          (await refresh.store.preferences())['nickname'] as String;
      if (!_personalRefreshActive(refresh)) return;
      _nickname = nickname;
      if (!refreshed) {
        refresh.pending = true;
        refresh.conversationsPending |= reloadConversations;
      }
      notifyListeners();
    } catch (_) {
      if (_personalRefreshActive(refresh)) {
        refresh.pending = true;
        refresh.conversationsPending |= reloadConversations;
      }
    } finally {
      // This state belongs to one scope. An obsolete finally must not clear a
      // new account's busy/pending state or install its own retry there.
      refresh.running = false;
      _armPersonalRefresh(refresh);
    }
  }

  void _stopPersonalRefresh() {
    _personalRefresh?.timer?.cancel();
    _personalRefresh = null;
  }

  Future<void> _startPublicSync(
    AppJsonClient client,
    bool Function() active,
  ) async {
    final generation = _publicGeneration.advance();
    bool valid() =>
        !_disposed &&
        _publicGeneration.isCurrent(generation) &&
        active() &&
        identical(_businessClient, client);
    BoardPublicSync? next;
    try {
      next = await _publicSyncFactory(
        client: client,
        active: valid,
        onStatusChanged: () {
          if (valid()) notifyListeners();
        },
        refreshPublications: (publications) async {
          if (!valid()) throw StateError('Public service changed');
          int? revision;
          for (final item in publications.where(
            (item) => item.topic == 'catalog',
          )) {
            if (revision == null || item.revision > revision) {
              revision = item.revision;
            }
          }
          await Future.wait<void>([
            if (publications.isEmpty || revision != null)
              _controller.refreshPublishedLibrary(knownRevision: revision),
            if (onPublications case final handler?)
              handler(client.origin, publications),
          ]);
          if (!valid()) throw StateError('Public service changed');
        },
        refresh: (statistics, games) async {
          if (!valid()) throw StateError('Account changed');
          if (statistics) {
            try {
              await Future.wait(
                _statisticsReaders.values.map((reader) => reader.synchronize()),
              );
            } catch (_) {
              if (valid()) {
                _controller.favoriteStatistics.markPublicFailure();
                _controller.gameVotes.markPublicFailure();
              }
              rethrow;
            }
            if (!valid()) throw StateError('Public statistics unavailable');
          }
          final comments = _comments;
          if (comments != null) {
            await comments.initialize();
            if (!valid()) throw StateError('Account changed');
            if (comments.pending || comments.error != null) {
              await comments.synchronize();
            } else if (games.any(comments.watchedGames.contains)) {
              await comments.refreshGames(games);
            }
            if (!valid() || comments.error != null) {
              throw StateError('Comments unavailable');
            }
          }
        },
      );
      if (!valid()) {
        await next.close();
        return;
      }
      _publicSyncError = null;
      _publicSync = next;
      await next.start();
    } catch (_) {
      await next?.close().catchError((Object _) {});
      if (valid()) {
        if (identical(_publicSync, next)) _publicSync = null;
        _publicSyncError = '公共数据实时更新未完成，请重试';
        notifyListeners();
      }
    }
  }

  Future<void> retryPublicSync() async {
    if (_disposed || _scopeChanging) return;
    final sync = _publicSync;
    if (sync != null) {
      try {
        _publicSyncError = null;
        notifyListeners();
        await sync.setForeground(true);
      } catch (_) {
        _publicSyncError = '公共数据实时更新未完成，请重试';
        if (!_disposed) notifyListeners();
      }
    } else if (_businessClient case final client?) {
      final generation = _scopeGeneration.current;
      await _startPublicSync(
        client,
        () =>
            !_disposed &&
            _scopeGeneration.isCurrent(generation) &&
            !_scopeChanging,
      );
    }
  }

  Future<void> restore() async {
    if (_disposed || _initializing || _signingIn) return;
    _setupError = null;
    if (_scopeError != null) {
      _queueScope(_requestedScope);
      await _scopeQueue;
      return;
    }
    if (_identity == null) {
      await initialize();
      return;
    }
    await _identity!.restore();
    await _scopeQueue;
  }

  Future<void> signIn({
    required String account,
    required String password,
    String? otp,
    bool savePassword = false,
  }) async {
    if (_disposed || isBusy || isSignedIn || !supportsSignIn) return;
    if (_identity == null) {
      _setupError = '请先配置应用服务地址';
      notifyListeners();
      return;
    }
    if (account.trim().isEmpty || password.isEmpty) {
      _setupError = '请输入账号和密码';
      notifyListeners();
      return;
    }
    final generation = _loginGeneration.advance();
    _signingIn = true;
    _setupError = null;
    notifyListeners();
    try {
      await _identity!.signIn(
        account: account.trim(),
        password: password,
        otp: otp,
      );
      await _scopeQueue;
      if (_disposed || !_loginGeneration.isCurrent(generation) || !isSignedIn) {
        return;
      }
      if (!usesWebAccount) {
        try {
          await _savedLogins.remember(
            environment: _serviceConfiguration!.environmentId,
            username: account,
            password: password,
            savePassword: savePassword,
          );
          _savedLoginError = null;
        } catch (_) {
          _savedLoginError = '已登录，登录信息未保存';
        }
      }
    } finally {
      _signingIn = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> cancelSignIn() async {
    _loginGeneration.advance();
    if (isSignedIn) {
      await _identity?.signOut();
    } else {
      await _identity?.cancelSignIn();
    }
    await _scopeQueue;
  }

  Future<void> signOut() async {
    _loginGeneration.advance();
    await _identity?.signOut();
    await _scopeQueue;
  }

  /// Confirm only local comment durability; an offline upload is not required.
  Future<void> drainLocalWrites() async {
    final generation = _scopeGeneration.current;
    if (_scopeChanging || _disposed) throw StateError('账号数据正在切换，请稍后重试');
    await _comments?.drain();
    if (_scopeChanging ||
        _disposed ||
        !_scopeGeneration.isCurrent(generation)) {
      throw StateError('账号数据正在切换，请稍后重试');
    }
  }

  Future<void> saveNickname(String nickname) async {
    if (user == null || isBusy || nickname.trim().length > 80) return;
    final key = nicknameKey;
    final store = _personalStore;
    if (store == null) throw StateError('个人数据尚未准备好');
    await store.setPreference('nickname', nickname.trim());
    if (key == nicknameKey) {
      _nickname = nickname.trim();
      notifyListeners();
    }
  }

  Future<void> clearConfiguration() async {
    if (isBusy || isSignedIn) throw StateError('请先退出账号');
    await _disconnect();
    if (!await (await SharedPreferences.getInstance()).remove(
      serviceOriginKey,
    )) {
      throw StateError('连接清除失败');
    }
    _serviceConfiguration = null;
    _setupError = null;
    notifyListeners();
  }

  Future<void> _disconnect() async {
    if (tvRemote.transport != TvRemoteTransport.lan) tvRemote.clear();
    _stopPersonalRefresh();
    await _stopPublicSync();
    _verificationTimer?.cancel();
    _identity?.removeListener(_identityChanged);
    _identity?.dispose();
    _identity = null;
    final gateway = _gateway;
    _gateway = null;
    await gateway?.dispose();
    for (final watcher in _personalWatchers) {
      await watcher.cancel();
    }
    _personalWatchers.clear();
    await _comments?.drain();
    _comments?.dispose();
    _comments = null;
    _businessClient?.close();
    _businessClient = null;
    await _scopeQueue;
    await _personalStore?.close();
    _personalStore = null;
  }

  Future<void> _stopPublicSync() async {
    _publicGeneration.advance();
    final sync = _publicSync;
    _publicSync = null;
    _publicSyncError = null;
    // Invalidated callbacks can no longer write. A failed public database close
    // must not strand identity cleanup or turn login into a public-sync error.
    await sync?.close().catchError((Object _) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    tvRemote.setForeground(
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive,
    );
    if (state == AppLifecycleState.resumed) {
      _personalForeground = true;
      if (_personalRefresh case final refresh?) {
        refresh.pending = true;
        refresh.conversationsPending = true;
        _armPersonalRefresh(refresh);
      }
      final sync = _publicSync;
      if (sync != null) {
        unawaited(sync.setForeground(true).catchError((Object _) {}));
      } else if (_businessClient case final client?
          when !_scopeChanging && !_disposed) {
        final generation = _scopeGeneration.current;
        unawaited(
          _startPublicSync(
            client,
            () =>
                !_disposed &&
                _scopeGeneration.isCurrent(generation) &&
                !_scopeChanging,
          ),
        );
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _personalForeground = false;
      _personalRefresh?.timer?.cancel();
      _personalRefresh?.timer = null;
      unawaited(_publicSync?.setForeground(false).catchError((Object _) {}));
    }
    if (state == AppLifecycleState.resumed && !isBusy && isConfigured) {
      unawaited(restore());
    }
  }

  static String? _localizedFailure(IdentityFailure? failure) =>
      switch (failure?.code) {
        null => null,
        IdentityFailureCode.network => '无法连接账号服务，请检查网络后重试',
        IdentityFailureCode.timeout => '请求超时，请重试',
        IdentityFailureCode.sessionRejected => '登录已过期，请重新登录',
        IdentityFailureCode.rateLimited => '尝试过于频繁，请稍后重试',
        IdentityFailureCode.providerUnavailable => '账号服务暂不可用，请稍后重试',
        IdentityFailureCode.invalidCredentials => '账号或密码不正确',
        IdentityFailureCode.otpRequired => '请输入双重验证的验证码',
        IdentityFailureCode.invalidOtp => '验证码不正确，请重新输入',
        IdentityFailureCode.accountDenied => '此账号暂不能使用登录服务',
        IdentityFailureCode.passwordChangeRequired => '请先在群晖 DSM 中更新密码，再登录',
        IdentityFailureCode.cancelled => null,
        IdentityFailureCode.localCleanupFailed => '退出未完成，请重试后再登录',
        IdentityFailureCode.remoteSignOutUnconfirmed => '已退出本机，请联网确认服务端退出',
        IdentityFailureCode.storage => '无法访问账号安全存储，请重试',
        IdentityFailureCode.unsavedChanges => '更改尚未保存，请重试后再切换账号',
        IdentityFailureCode.unknown => '登录未完成，请重试',
        IdentityFailureCode.unsupportedPlatform => '当前站点账号服务不可用',
      };

  @override
  void dispose() {
    _loginGeneration.advance();
    _disposed = true;
    final local = _localTv;
    _localTv = null;
    if (local != null) unawaited(local.client.close());
    tvRemote.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_disconnect());
    super.dispose();
  }
}

/// Projection scheduling state is owned by one immutable account database.
final class _PersonalRefresh {
  _PersonalRefresh(this.store, this.active);
  final BoardPersonalStore store;
  final bool Function() active;
  Timer? timer;
  bool pending = false, conversationsPending = false, running = false;
}

class _LocalTvLink {
  _LocalTvLink(this.id, this.client);

  final String id;
  TvLanClient client;
  String? relayId;

  String get tvId => client.peer.id!;
}
