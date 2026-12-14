import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:app_core/http_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../app/state/workspace_lifecycle.dart';
import '../../community/services/board_public_sync.dart';
import '../../community/state/game_comments_provider.dart';
import '../../community/state/public_sync_provider.dart';
import '../models/service_configuration.dart';
import '../services/board_personal_store.dart';
import 'account_workspace_bridge.dart';
import 'auth_session_provider.dart';
import 'personal_sync_provider.dart';
import 'service_connection_provider.dart';
import 'user_profile_provider.dart';

typedef AccountStatus = ({
  AccountRuntime actions,
  AuthSessionState session,
  String profile,
  String? syncError,
  bool busy,
  bool ready,
  String? error,
  String key,
  String address,
});

final accountStatusProvider = NotifierProvider<AccountBinding, AccountStatus?>(
  AccountBinding.new,
);

/// Install the platform dependencies before the first sign-in request.
AccountRuntime bindAccount({
  required ProviderContainer providers,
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
}) {
  final runtime = providers.read(accountStatusProvider.notifier).attach();
  runtime._configure(
    savedLoginStorage: savedLoginStorage,
    gatewayFactory: gatewayFactory,
    sessionStoreFactory: sessionStoreFactory,
    httpClientFactory: httpClientFactory,
    publicSyncFactory: publicSyncFactory,
    personalStoreFactory: personalStoreFactory,
    switchScope: switchScope,
    signInSupported: signInSupported,
    browserAccounts: browserAccounts,
    browserOrigin: browserOrigin,
  );
  return runtime;
}

/// Notifier instances survive invalidation. Give every connection a fresh
/// owner so callbacks from a retired installation cannot affect its successor.
final class AccountBinding extends Notifier<AccountStatus?> {
  @override
  AccountStatus? build() => null;

  AccountRuntime attach() {
    if (state != null) throw StateError('Account already attached');
    final runtime = AccountRuntime._(ref, (next) => state = next);
    ref.onDispose(runtime._detach);
    return runtime;
  }
}

final class AccountRuntime with WidgetsBindingObserver {
  AccountRuntime._(this.ref, this._publish);
  final Ref ref;
  final ValueChanged<AccountStatus> _publish;
  void _configure({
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
  }) {
    _gatewayFactory = gatewayFactory;
    _storeFactory = sessionStoreFactory;
    _httpClientFactory = httpClientFactory ?? createAppHttpClient;
    _publicSyncFactory = publicSyncFactory ?? BoardPublicSync.open;
    _browserOrigin = browserOrigin;
    usesWebAccount = browserAccounts ?? kIsWeb;
    supportsSignIn = signInSupported ?? true;
    _bridge = AccountWorkspaceBridge(
      providers,
      _changed,
      personalStoreFactory ?? BoardPersonalStore.open,
      switchScope,
    );
    auth.configure(
      web: usesWebAccount,
      supported: supportsSignIn,
      storage: savedLoginStorage,
    );
    ref.listen(authSessionProvider, (_, next) {
      _bridge.reconcile();
      _changed();
    });
    ref.listen(userProfileProvider, (_, _) => _changed());
    ref.listen(personalSyncProvider, (_, _) => _changed());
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
        if (!_disposed) _changed();
      },
      disconnect: _disconnect,
      connect: () => _connect(restoreSession: false),
    );

    _changed();
  }

  ProviderContainer get providers => ref.container;
  late final AccountWorkspaceBridge _bridge;
  late final auth = providers.read(authSessionProvider.notifier);
  late final connection = providers.read(serviceConnectionProvider.notifier);
  PublicSync get publicSync => _bridge.publicSync;
  CommentsController get commentController => _bridge.commentController;
  late final bool usesWebAccount, supportsSignIn;
  late final Uri? _browserOrigin;
  late final Future<IdentityGateway> Function(ServiceConfiguration)?
  _gatewayFactory;
  late final RefreshSessionStore Function(ServiceConfiguration)? _storeFactory;
  late final http.Client Function() _httpClientFactory;
  late final PublicSyncFactory _publicSyncFactory;

  Timer? _verificationTimer;
  bool _disposed = false, _initializing = false, _observing = false;
  String? _setupError;
  void _changed() {
    if (_disposed || !ref.mounted) return;
    _publish((
      actions: this,
      session: auth.snapshot,
      profile: ref.read(userProfileProvider),
      syncError: personalSyncError,
      busy: isBusy,
      ready: dataScopeReady,
      error: error,
      key: nicknameKey,
      address: connection.serviceAddress,
    ));
  }

  IdentityUser? get user => auth.snapshot.user;
  bool get isSignedIn => user != null;
  bool get isOffline =>
      isSignedIn && auth.snapshot.trust == IdentityTrust.cached;
  bool get isBusy => _initializing || _bridge.changing || auth.snapshot.busy;
  bool get dataScopeReady => _bridge.dataScopeReady;
  String? get personalSyncError => providers.read(personalSyncProvider);
  bool get needsOtp => auth.snapshot.needsOtp;
  String? get error => _bridge.error ?? _setupError ?? auth.snapshot.error;
  String get displayName => _bridge.displayName;
  String? get currentAccountScope => auth.snapshot.scopeKey;
  String get nicknameKey => UserProfile.keyFor(currentAccountScope);
  Future<void> saveNickname(String value) async {
    if (!isBusy && isSignedIn) await _bridge.profile.saveNickname(value);
  }

  Future<void> initialize() async {
    if (_initializing || _disposed) return;
    if (auth.connected) {
      await restore();
      return;
    }
    _initializing = true;
    if (!_observing && supportsSignIn) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _changed();
    try {
      await connection.restore(_browserOrigin);
      if (!_disposed && connection.isConfigured) await _connect();
      _setupError = null;
      unawaited(auth.loadSavedLogins());
    } catch (_) {
      _setupError = '账号服务连接未完成，请重试';
    } finally {
      _initializing = false;
      if (!_disposed) _changed();
    }
  }

  Future<void> _connect({bool restoreSession = true}) async {
    final config = connection.configuration!;
    final client = _bridge.client = AppJsonClient(
      config.origin,
      applicationId: ServiceConfiguration.applicationId,
      client: _httpClientFactory(),
      baseUri: config.origin.resolve(usesWebAccount ? '/api/' : '/'),
      maxResponseBytes: 4 * 1024 * 1024,
      requestTimeout: const Duration(seconds: 20),
    );

    await auth.connect(
      config: config,
      restoreSession: restoreSession,
      httpClientFactory: _httpClientFactory,
      gatewayFactory: _gatewayFactory,
      storeFactory: _storeFactory,
    );
    if (_disposed) return;
    _bridge.reconcile(initial: true);
    await _bridge.pending;
    if (_disposed) return;
    unawaited(
      publicSync.connect(
        client: client,
        factory: _publicSyncFactory,
        refreshStatistics: _bridge.refreshStatistics,
      ),
    );
    _verificationTimer?.cancel();
    _verificationTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_disposed && !isBusy && isSignedIn) unawaited(restore());
    });
  }

  Future<void> restore() async {
    if (_disposed || _initializing || auth.snapshot.busy) return;
    _setupError = null;
    if (_bridge.error != null) {
      _bridge.retry();
    } else if (!auth.connected) {
      await initialize();
      return;
    } else {
      await auth.restore();
    }
    await _bridge.pending;
  }

  Future<void> signIn({
    required String account,
    required String password,
    String? otp,
    bool savePassword = false,
  }) async {
    if (_disposed || isBusy) return;
    _setupError = null;
    await auth.signIn(
      account: account,
      password: password,
      otp: otp,
      savePassword: savePassword,
    );
    await _bridge.pending;
  }

  Future<void> signOut() async {
    await auth.signOut();
    await _bridge.pending;
  }

  Future<void> cancelSignIn() async {
    await auth.cancelSignIn();
    await _bridge.pending;
  }

  Future<void> _disconnect() async {
    _verificationTimer?.cancel();
    await Future.wait([
      _bridge.disconnect(dispose: _disposed),
      auth.disconnect(),
    ]);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    final resumed = state == AppLifecycleState.resumed;
    if (resumed ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _bridge.personalSync.setForeground(resumed);
      unawaited(publicSync.setForeground(resumed));
    }
    if (resumed && !isBusy && connection.isConfigured) unawaited(restore());
  }

  void _detach() {
    _disposed = true;
    _verificationTimer?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
  }

  void close() {
    if (_disposed) return;
    _detach();
    unawaited(
      _disconnect().catchError((Object _) {
        debugPrint('[account] local cleanup failed');
      }),
    );
    providers.invalidate(authSessionProvider);
    providers.invalidate(accountStatusProvider);
  }
}
