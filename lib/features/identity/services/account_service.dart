import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../state/service_connection_provider.dart';
import '../../community/state/game_comments_provider.dart';
import '../../community/state/public_sync_provider.dart';
import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
// Use the existing platform proxy policy instead of an ad-hoc HTTP client.
import 'package:app_core/http_client.dart';
import '../../../app/state/app_controller.dart';
import '../models/service_configuration.dart';
import '../../community/services/board_public_sync.dart';
import 'saved_login_store.dart';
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
  }) : _controller = controller,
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
    connection.bind(
      web: usesWebAccount,
      canChange: () =>
          !isBusy &&
          !isSignedIn &&
          !_disposed &&
          !providers.read(workspaceLifecycleProvider).isPreparingUpdate,
      setBusy: (busy) {
        _initializing = busy;
        if (busy) _setupError = null;
        if (!_disposed) notifyListeners();
      },
      disconnect: _disconnect,
      connect: () => _connect(restoreSession: false),
    );
    _controller.configureAccountReactions(requireAccount: true);
  }

  static const authenticationTimeout = Duration(seconds: 45);
  ProviderContainer get providers => _controller.providers;
  late final connection = providers.read(serviceConnectionProvider.notifier);
  late final commentController = providers.read(
    commentsControllerProvider.notifier,
  );
  late final publicSync = providers.read(publicSyncProvider.notifier);
  ProviderSubscription<bool>? _resumeSwitch;
  final AppController _controller;
  final bool usesWebAccount, supportsSignIn;
  final Uri? _browserOrigin;
  final Future<IdentityGateway> Function(ServiceConfiguration)? _gatewayFactory;
  final RefreshSessionStore Function(ServiceConfiguration)? _storeFactory;
  final http.Client Function() _httpClientFactory;
  final PublicSyncFactory _publicSyncFactory;
  final Future<BoardPersonalStore> Function(String scope, String datasetId)
  _personalStoreFactory;
  final Future<void> Function(String?)? _switchScope;
  final SavedLoginStore _savedLogins;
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
  BoardPersonalStore? get _personalStore =>
      providers.read(activeAccountScopeProvider).personalStore;
  AppJsonClient? _businessClient;
  final _statisticsReaders = <String, ServiceGameStatistics>{};
  final _personalWatchers = <StreamSubscription<dynamic>>[];
  _PersonalRefresh? _personalRefresh;
  bool _personalForeground = true;
  String? get personalSyncError => _personalStore?.syncError;

  AppController get controller => _controller;
  IdentityUser? get user => _identity?.user;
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
      user == null ? null : connection.configuration!.accountScope(user!.id);
  String get nicknameKey => user == null
      ? 'mobile_profile_nickname'
      : 'app_service.profile.$currentAccountScope.nickname';

  Future<String> aiAccessToken() async {
    final gateway = _gateway,
        current = user,
        generation = _scopeGeneration.current;
    if (gateway is! ServiceIdentityGateway ||
        current == null ||
        _scopeChanging ||
        _disposed) {
      throw StateError('请先登录后使用 Loomex');
    }
    final token = await gateway.accessToken(current.id);
    if (_disposed ||
        _scopeChanging ||
        !_scopeGeneration.isCurrent(generation) ||
        user?.id != current.id) {
      throw StateError('账号已切换，请重新发送');
    }
    return token;
  }

  List<SavedLogin> get savedLogins => _savedLogins.entries
      .where((e) => e.environment == connection.configuration?.environmentId)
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
      if (connection.configuration case final config?) {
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
      await connection.restore(_browserOrigin);
      if (!_disposed && connection.isConfigured) await _connect();
      _setupError = null;
      unawaited(loadSavedLogins());
    } catch (_) {
      _setupError = '账号服务连接未完成，请重试';
    } finally {
      _initializing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _connect({bool restoreSession = true}) async {
    final config = connection.configuration!;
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
    final client = _businessClient = AppJsonClient(
      config.origin,
      applicationId: ServiceConfiguration.applicationId,
      client: _httpClientFactory(),
      baseUri: config.origin.resolve(usesWebAccount ? '/api/' : '/'),
      maxResponseBytes: 4 * 1024 * 1024,
      requestTimeout: const Duration(seconds: 20),
    );
    _gateway = gateway;
    _identity = IdentityController(
      gateway: gateway,
      requestTimeout: authenticationTimeout,
      signInTimeout: authenticationTimeout,
      failedSignInCleanupTimeout: const Duration(seconds: 8),
    )..addListener(_identityChanged);
    if (restoreSession) await _identity!.initialize();
    _identityChanged();
    if (commentController.service == null &&
        _requestedScope == null &&
        !_scopeChanging) {
      _queueScope(null);
    }
    await _scopeQueue;
    if (_disposed) return;
    unawaited(
      publicSync.connect(
        client: client,
        factory: _publicSyncFactory,
        refreshLibrary: (revision) =>
            _controller.refreshPublishedLibrary(knownRevision: revision),
        refreshStatistics: _refreshStatistics,
      ),
    );
    _verificationTimer?.cancel();
    _verificationTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_disposed && !isBusy && isSignedIn) unawaited(restore());
    });
  }

  void _identityChanged() {
    if (_disposed) return;
    final target = currentAccountScope;
    final gateway = _gateway;
    final datasetChanged =
        target != null &&
        gateway is ServiceIdentityGateway &&
        gateway.datasetId != null &&
        gateway.datasetId != _personalStore?.datasetId;
    if (target != _requestedScope ||
        (target != _appliedScope || datasetChanged) && !_scopeChanging) {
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
    final config = connection.configuration;
    final selectedUser = user;
    final gateway = _gateway;
    _scopeQueue = _scopeQueue.catchError((Object _) {}).then((_) async {
      if (_disposed || !_scopeGeneration.isCurrent(generation)) return;
      try {
        if (_deferForUpdate()) return;
        _statisticsReaders.clear();
        for (final watcher in _personalWatchers) {
          await watcher.cancel();
        }
        _personalWatchers.clear();
        final client = _businessClient;
        String? dataset;
        Future<String>? access() =>
            gateway is ServiceIdentityGateway && selectedUser != null
            ? gateway.accessToken(selectedUser.id)
            : null;
        if (target != null &&
            gateway is ServiceIdentityGateway &&
            selectedUser != null &&
            client != null) {
          dataset = gateway.datasetId;
          if (dataset == null) {
            final result = await client.request(
              '/v1/datasets',
              get: true,
              token: await access(),
            );
            dataset =
                ((result['datasets'] as List).single as Map)['id'] as String;
          }
        }
        if (_disposed ||
            !_scopeGeneration.isCurrent(generation) ||
            _deferForUpdate()) {
          return;
        }
        if (_switchScope != null) {
          await commentController.drainLocalWrites();
          await _switchScope(target);
        } else {
          final datasetId = dataset;
          await _controller.switchIdentityScope(
            target,
            userId: selectedUser?.id,
            datasetId: datasetId,
            isCurrent: () =>
                !_disposed && _scopeGeneration.isCurrent(generation),
            openStore: datasetId == null
                ? null
                : () => _personalStoreFactory(target!, datasetId),
          );
        }
        if (_disposed || !_scopeGeneration.isCurrent(generation)) return;
        _appliedScope = target;
        _scopeChanging = false;
        if (_switchScope == null) _controller.ai.configureAccountAi(target);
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
          commentController.bind(
            client: client,
            scope: scope,
            userId: selectedUser?.id,
            token: token,
            active: active,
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
            error: () => publicSync.error,
            publicationError: () => personalSyncError,
            recoverRealtime: publicSync.retry,
            provider: (namespace) => _statisticsReaders[namespace]!,
          );
        }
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
      if (!refreshed) {
        refresh.pending = true;
        refresh.conversationsPending |= reloadConversations;
      }
      if (_nickname != nickname) {
        _nickname = nickname;
        notifyListeners();
      }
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

  bool _deferForUpdate() {
    if (!providers.read(workspaceLifecycleProvider).isPreparingUpdate) {
      return false;
    }
    _resumeSwitch ??= providers.listen(
      workspaceLifecycleProvider.select((s) => s.isPreparingUpdate),
      (_, locked) {
        if (locked) return;
        _resumeSwitch?.close();
        _resumeSwitch = null;
        if (!_disposed) _queueScope(_requestedScope);
      },
    );
    return true;
  }

  Future<void> _refreshStatistics() async {
    final generation = _scopeGeneration.current;
    if (!dataScopeReady) throw StateError('Account changing');
    try {
      await Future.wait(
        _statisticsReaders.values.map((reader) => reader.synchronize()),
      );
    } catch (_) {
      if (!_disposed && _scopeGeneration.isCurrent(generation)) {
        _controller.favoriteStatistics.markPublicFailure();
        _controller.gameVotes.markPublicFailure();
      }
      rethrow;
    }
    if (_disposed || !_scopeGeneration.isCurrent(generation)) {
      throw StateError('Account changed');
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
    if (!_disposed && _scopeError == null) _identityChanged();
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
            environment: connection.configuration!.environmentId,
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

  Future<void> saveNickname(String nickname) async {
    if (providers.read(workspaceMutationsBlockedProvider)) {
      throw StateError('正在准备安装更新，请稍后重试');
    }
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

  Future<void> _disconnect() async {
    _stopPersonalRefresh();
    _resumeSwitch?.close();
    _resumeSwitch = null;
    _scopeGeneration.advance();
    final shutdown = Future.wait([
      publicSync.stop(),
      commentController.disconnect(),
    ]);
    shutdown.ignore();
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
    try {
      await shutdown;
      await _scopeQueue;
    } finally {
      _businessClient?.close();
      _businessClient = null;
      _statisticsReaders.clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _personalForeground = true;
      if (_personalRefresh case final refresh?) {
        refresh.pending = true;
        refresh.conversationsPending = true;
        _armPersonalRefresh(refresh);
      }
      unawaited(publicSync.setForeground(true));
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _personalForeground = false;
      _personalRefresh?.timer?.cancel();
      _personalRefresh?.timer = null;
      unawaited(publicSync.setForeground(false));
    }
    if (state == AppLifecycleState.resumed &&
        !isBusy &&
        connection.isConfigured) {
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
        IdentityFailureCode.unsavedChanges => '更改尚未保存，请重试后再切换账号',
        IdentityFailureCode.localCleanupFailed => '退出未完成，请重试后再登录',
        IdentityFailureCode.remoteSignOutUnconfirmed => '已退出本机，请联网确认服务端退出',
        IdentityFailureCode.storage => '无法访问账号安全存储，请重试',
        IdentityFailureCode.unknown => '登录未完成，请重试',
        IdentityFailureCode.unsupportedPlatform => '当前站点账号服务不可用',
      };

  @override
  void dispose() {
    _loginGeneration.advance();
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(
      _disconnect().catchError((Object _) {
        debugPrint('[account] local cleanup failed');
      }),
    );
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
