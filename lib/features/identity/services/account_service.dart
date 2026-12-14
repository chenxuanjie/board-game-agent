import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:app_core/http_client.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../models/service_configuration.dart';
import '../state/account_workspace_bridge.dart';
import '../state/auth_session_provider.dart';
import '../state/service_connection_provider.dart';
import '../state/user_profile_provider.dart';
import '../state/personal_sync_provider.dart';
import '../../community/services/board_public_sync.dart';
import '../../community/state/public_sync_provider.dart';
import '../../community/state/game_comments_provider.dart';
import 'board_personal_store.dart';

/// Temporary application-shell adapter for AccountScope until phase 5.
/// Session, workspace, profile and synchronization each have a single owner.
final class AccountService extends ChangeNotifier with WidgetsBindingObserver {
  AccountService({
    required this.providers,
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
  }) : _gatewayFactory = gatewayFactory,
       _storeFactory = sessionStoreFactory,
       _httpClientFactory = httpClientFactory ?? createAppHttpClient,
       _publicSyncFactory = publicSyncFactory ?? BoardPublicSync.open,
       _browserOrigin = browserOrigin,
       usesWebAccount = browserAccounts ?? kIsWeb,
       supportsSignIn = signInSupported ?? true {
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
    _session = providers.listen(authSessionProvider, (_, next) {
      _bridge.reconcile();
      _changed();
    });
    _profile = providers.listen(userProfileProvider, (_, _) => _changed());
    _sync = providers.listen(personalSyncProvider, (_, _) => _changed());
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
  }

  final ProviderContainer providers;
  late final AccountWorkspaceBridge _bridge;
  late final auth = providers.read(authSessionProvider.notifier);
  late final connection = providers.read(serviceConnectionProvider.notifier);
  PublicSync get publicSync => _bridge.publicSync;
  CommentsController get commentController => _bridge.commentController;
  late final ProviderSubscription<AuthSessionState> _session;
  late final ProviderSubscription<String> _profile;
  late final ProviderSubscription<String?> _sync;
  final bool usesWebAccount, supportsSignIn;
  final Uri? _browserOrigin;
  final Future<IdentityGateway> Function(ServiceConfiguration)? _gatewayFactory;
  final RefreshSessionStore Function(ServiceConfiguration)? _storeFactory;
  final http.Client Function() _httpClientFactory;
  final PublicSyncFactory _publicSyncFactory;

  Timer? _verificationTimer;
  bool _disposed = false, _initializing = false, _observing = false;
  String? _setupError;
  void _changed() {
    if (!_disposed) notifyListeners();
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
      if (connection.configuration case final config?) {
        providers.read(workspacePortsProvider)?.selectOrigin(config.origin);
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
      unawaited(auth.loadSavedLogins());
    } catch (_) {
      _setupError = '账号服务连接未完成，请重试';
    } finally {
      _initializing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _connect({bool restoreSession = true}) async {
    final config = connection.configuration!;
    providers.read(workspacePortsProvider)?.selectOrigin(config.origin);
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
        refreshLibrary: (revision) =>
            providers.read(workspacePortsProvider)?.refreshLibrary(revision) ??
            Future<void>.value(),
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

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _session.close();
    _profile.close();
    _sync.close();
    unawaited(
      _disconnect().catchError((Object _) {
        debugPrint('[account] local cleanup failed');
      }),
    );
    providers.invalidate(authSessionProvider);
    super.dispose();
  }
}
