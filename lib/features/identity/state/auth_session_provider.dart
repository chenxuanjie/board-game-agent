import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:app_identity/app_identity.dart';
import 'package:app_client/app_client.dart';
import 'package:http/http.dart' as http;
import '../services/saved_login_store.dart';
import '../services/service_identity_gateway.dart';
import '../models/service_configuration.dart';
import 'service_connection_provider.dart';

enum AuthStatus { guest, authenticating, otp, signedIn }

typedef AuthSessionState = ({
  AuthStatus status,
  IdentityUser? user,
  IdentityTrust? trust,
  bool needsOtp,
  String? error,
  bool busy,
  String? scopeKey,
  String? datasetId,
  List<SavedLogin> savedLogins,
  String? savedLoginError,
  bool savedLoginNeedsReload,
});

final authSessionProvider = NotifierProvider<AuthSession, AuthSessionState>(
  AuthSession.new,
);

/// Authentication publishes targets. It owns neither stores nor page lifetimes.
final class AuthSession extends Notifier<AuthSessionState> {
  static const authenticationTimeout = Duration(seconds: 45);
  @override
  AuthSessionState build() {
    _disposed = false;
    _signingIn = false;
    _setupError = null;
    _savedLoginError = null;
    _savedLoginNeedsReload = false;
    _savedLogins = SavedLoginStore();
    ref.onDispose(() {
      _disposed = true;
      _loginGeneration.advance();
    });
    return _snapshot();
  }

  AuthSessionState get snapshot => state;
  bool _disposed = false, _signingIn = false;
  bool usesWebAccount = false, supportsSignIn = true;
  String? _setupError;
  final _loginGeneration = WorkspaceGeneration();
  IdentityController? _identity;
  IdentityGateway? _gateway;
  bool get connected => _identity != null;
  ServiceIdentityGateway? get serviceGateway => switch (_gateway) {
    final ServiceIdentityGateway gateway => gateway,
    _ => null,
  };
  bool get hasServiceToken => _gateway is ServiceIdentityGateway;
  late SavedLoginStore _savedLogins;
  ServiceConfiguration? get configuration =>
      ref.read(serviceConnectionProvider);
  void configure({
    required bool web,
    required bool supported,
    IdentitySessionStorage? storage,
  }) {
    usesWebAccount = web;
    supportsSignIn = supported;
    _savedLogins = SavedLoginStore(storage: storage);
  }

  AuthSessionState _snapshot() {
    final gateway = _gateway;
    return (
      status: isSignedIn
          ? AuthStatus.signedIn
          : needsOtp
          ? AuthStatus.otp
          : isBusy
          ? AuthStatus.authenticating
          : AuthStatus.guest,
      user: user,
      trust: _identity?.state.trust,
      needsOtp: needsOtp,
      busy: isBusy,
      error: _setupError ?? _localizedFailure(_identity?.failure),
      scopeKey: user == null ? null : configuration!.accountScope(user!.id),
      datasetId: gateway is ServiceIdentityGateway ? gateway.datasetId : null,
      savedLogins: List<SavedLogin>.unmodifiable(savedLogins),
      savedLoginError: _savedLoginError,
      savedLoginNeedsReload: _savedLoginNeedsReload,
    );
  }

  void _publish() {
    if (!_disposed && ref.mounted) state = _snapshot();
  }

  IdentityUser? get user => _identity?.user;
  bool get isSignedIn => user != null;
  bool get isBusy => _signingIn || (_identity?.busy ?? false);
  bool get needsOtp => const {
    IdentityFailureCode.otpRequired,
    IdentityFailureCode.invalidOtp,
  }.contains(_identity?.failure?.code);

  Future<String> accessToken({String? expectedUser}) async {
    final gateway = _gateway;
    final id = user?.id;
    final generation = _loginGeneration.current;
    if (_disposed ||
        gateway is! ServiceIdentityGateway ||
        id == null ||
        (expectedUser != null && id != expectedUser)) {
      throw StateError('请先登录后使用默认AI服务');
    }
    final token = await gateway.accessToken(id);
    if (_disposed ||
        !identical(gateway, _gateway) ||
        user?.id != id ||
        !_loginGeneration.isCurrent(generation)) {
      throw StateError('账号已切换，请重新发送');
    }
    return token;
  }

  List<SavedLogin> get savedLogins => _savedLogins.entries
      .where((e) => e.environment == configuration?.environmentId)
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
    if (!_disposed) _publish();
  }

  Future<void> forgetSavedLogin(SavedLogin entry) async {
    if (isBusy || _disposed) return;
    try {
      await _savedLogins.forget(entry);
      _savedLoginError = null;
    } catch (_) {
      _savedLoginError = '已保存账号未移除，请重试';
    }
    if (!_disposed) _publish();
  }

  Future<void> connect({
    required ServiceConfiguration config,
    required bool restoreSession,
    required http.Client Function() httpClientFactory,
    Future<IdentityGateway> Function(ServiceConfiguration)? gatewayFactory,
    RefreshSessionStore Function(ServiceConfiguration)? storeFactory,
  }) async {
    final epoch = _loginGeneration.advance();
    _setupError = null;
    IdentityGateway gateway;
    if (gatewayFactory != null) {
      gateway = await gatewayFactory(config);
    } else {
      final key =
          'board_game_agent.app_service.session.v1.${config.environmentId}';
      final client = AppJsonClient(
        config.origin,
        applicationId: ServiceConfiguration.applicationId,
        client: httpClientFactory(),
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
            storeFactory?.call(config) ??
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
    if (_disposed || !_loginGeneration.isCurrent(epoch)) {
      await gateway.dispose();
      return;
    }
    _gateway = gateway;
    _identity = IdentityController(
      gateway: gateway,
      requestTimeout: authenticationTimeout,
      signInTimeout: authenticationTimeout,
      failedSignInCleanupTimeout: const Duration(seconds: 8),
    )..addListener(_publish);
    if (restoreSession) await _identity!.initialize();
    _publish();
  }

  Future<void> restore() async {
    if (_disposed || _signingIn) return;
    _setupError = null;
    await _identity?.restore();
    _publish();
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
      _publish();
      return;
    }
    if (account.trim().isEmpty || password.isEmpty) {
      _setupError = '请输入账号和密码';
      _publish();
      return;
    }
    final generation = _loginGeneration.advance();
    _signingIn = true;
    _setupError = null;
    _publish();
    try {
      await _identity!.signIn(
        account: account.trim(),
        password: password,
        otp: otp,
      );
      if (_disposed || !_loginGeneration.isCurrent(generation) || !isSignedIn) {
        return;
      }
      if (!usesWebAccount) {
        try {
          await _savedLogins.remember(
            environment: configuration!.environmentId,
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
      if (!_disposed) _publish();
    }
  }

  Future<void> cancelSignIn() async {
    _loginGeneration.advance();
    if (isSignedIn) {
      await _identity?.signOut();
    } else {
      await _identity?.cancelSignIn();
    }
  }

  Future<void> signOut() async {
    _loginGeneration.advance();
    await _identity?.signOut();
  }

  Future<void> disconnect() async {
    _loginGeneration.advance();
    _identity?.removeListener(_publish);
    _identity?.dispose();
    _identity = null;
    final gateway = _gateway;
    _gateway = null;
    _publish();
    await gateway?.dispose();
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
}
