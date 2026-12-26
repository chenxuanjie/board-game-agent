import 'dart:async';
import 'dart:convert';
import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/service_configuration.dart';
import 'tv_pairing_client.dart';

/// Browser storage contains a logout marker only, never session credentials.
final class BrowserLogoutStore implements RefreshSessionStore {
  BrowserLogoutStore(this.key);
  final String key;
  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(key);
  @override
  Future<void> write(String value) async {
    if (!await (await SharedPreferences.getInstance()).setString(key, value)) {
      throw const IdentityFailure(IdentityFailureCode.storage);
    }
  }

  @override
  Future<void> delete() async {
    if (!await (await SharedPreferences.getInstance()).remove(key)) {
      throw const IdentityFailure(IdentityFailureCode.storage);
    }
  }
}

/// The app-service protocol is the only authentication provider. No DSM SID,
/// NAS password, old cookie or old vault is inspected or converted here.
final class ServiceIdentityGateway
    implements
        IdentityGateway,
        IdentityVerifiedSignInGateway,
        IdentityLocalSessionCleanup {
  ServiceIdentityGateway({
    required this.configuration,
    required AppJsonClient client,
    required this.store,
    required this.browser,
  }) : session = ServiceSession(client, browser: browser) {
    if (client.applicationId != ServiceConfiguration.applicationId ||
        client.origin.origin != configuration.origin.origin) {
      throw ArgumentError('Scoped application client required');
    }
  }
  final ServiceConfiguration configuration;
  final RefreshSessionStore store;
  final bool browser;
  final ServiceSession session;
  late final tvPairing = TvPairingClient(session.client, browser: browser);

  Future<TvPairingTicket> startTvPairing() async {
    await initialize();
    if (_user != null || _authenticating) {
      throw const IdentityFailure(IdentityFailureCode.sessionRejected);
    }
    if (_pendingLogout) await _finishLogout();
    return tvPairing.start();
  }

  /// Clears a stuck guest browser cookie so a fresh TV pairing ticket can
  /// bootstrap once without revoking a signed-in user session.
  Future<void> resetStaleBrowserPairingSession() async {
    await initialize();
    if (!browser || _user != null || _authenticating) {
      throw const IdentityFailure(IdentityFailureCode.sessionRejected);
    }
    if (_pendingLogout) {
      await _finishLogout();
      return;
    }
    try {
      await session.logout(null);
    } on AppClientFailure catch (error) {
      if (error.status != 401) rethrow;
    }
  }

  Future<IdentityUser> acceptTvPairing(Map<String, dynamic> data) {
    if (_user != null || _authenticating || _pendingLogout) {
      throw const IdentityFailure(IdentityFailureCode.sessionRejected);
    }
    return _signInUsing(() async => data);
  }

  final _events = StreamController<IdentityEvent>.broadcast();
  IdentityUser? _user;
  String? _refresh;
  bool _pendingLogout = false, _disposed = false, _loaded = false;
  bool _authenticating = false, _cancelSaveFailed = false;
  Future<void>? _cancelSave;
  final _generation = WorkspaceGeneration();
  Future<void> _writes = Future.value();
  Future<IdentityUser?>? _verification;
  String? _access, _datasetId;
  DateTime _accessExpires = DateTime.fromMillisecondsSinceEpoch(0);
  String? get datasetId => _datasetId;

  void _acceptAccess(Map<String, dynamic> data) {
    final token = data['access_token'] as String;
    _access = token;
    _accessExpires = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      final payload =
          jsonDecode(
                utf8.decode(
                  base64Url.decode(base64Url.normalize(token.split('.')[1])),
                ),
              )
              as Map;
      _accessExpires = DateTime.fromMillisecondsSinceEpoch(
        (payload['exp'] as num).toInt() * 1000,
      );
    } catch (_) {
      /* Scheduling hint only. The service validates the token. */
    }
    _datasetId = data['dataset_id'] as String? ?? _datasetId;
  }

  Future<String> accessToken(String expectedUser) async {
    final generation = _generation.current;
    if (_user?.id != expectedUser || _pendingLogout || _disposed) {
      throw const IdentityFailure(IdentityFailureCode.sessionRejected);
    }
    if (_access == null ||
        _accessExpires.isBefore(
          DateTime.now().add(const Duration(seconds: 30)),
        )) {
      await verifyCurrentUser();
    }
    _check(generation);
    if (_user?.id != expectedUser ||
        _access == null ||
        _pendingLogout ||
        _disposed) {
      throw const IdentityFailure(IdentityFailureCode.sessionRejected);
    }
    return _access!;
  }

  @override
  IdentityUser? get cachedUser => _user;
  @override
  Stream<IdentityEvent> get changes => _events.stream;

  void _check(int generation) {
    if (_disposed || !_generation.isCurrent(generation)) {
      throw const IdentityFailure(IdentityFailureCode.cancelled);
    }
  }

  Future<void> _persist(String? value) {
    final work = _writes.then(
      (_) => value == null ? store.delete() : store.write(value),
    );
    _writes = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work.timeout(const Duration(seconds: 10)).catchError((Object _) {
      throw const IdentityFailure(IdentityFailureCode.storage);
    });
  }

  String _record({required bool logout}) => jsonEncode({
    'version': 1,
    'app_id': ServiceConfiguration.applicationId,
    'origin': configuration.origin.origin,
    'logout_pending': logout,
    if (!browser) ...{
      'refresh_token': _refresh,
      if (_user != null) 'user_id': _user!.id,
      if (_user != null) 'display_name': _user!.displayName,
      if (_datasetId != null) 'dataset_id': _datasetId,
    },
  });

  Future<void> initialize() async {
    if (_loaded) return;
    final generation = _generation.current;
    try {
      final raw = await store.read().timeout(const Duration(seconds: 10));
      _check(generation);
      if (raw != null) {
        if (raw.length > 32768) throw const FormatException();
        final data = jsonDecode(raw) as Map<String, dynamic>;
        if (data['version'] != 1 ||
            data['app_id'] != ServiceConfiguration.applicationId ||
            data['origin'] != configuration.origin.origin) {
          throw const FormatException();
        }
        _pendingLogout = data['logout_pending'] == true;
        if (!browser) {
          final refresh = data['refresh_token'];
          if (refresh != null && (refresh is! String || refresh.isEmpty)) {
            throw const FormatException();
          }
          if (!_pendingLogout && refresh == null) throw const FormatException();
          _refresh = refresh as String?;
          if (!_pendingLogout) _user = _identity(data);
          _datasetId = data['dataset_id'] as String?;
        }
      }
      _loaded = true;
    } on IdentityFailure {
      rethrow;
    } catch (_) {
      throw const IdentityFailure(IdentityFailureCode.storage);
    }
  }

  IdentityUser _identity(Map<String, dynamic> result) {
    final id = result['user_id'];
    final name = result['display_name'];
    if (id is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(id) ||
        name != null && (name is! String || name.length > 200)) {
      throw const IdentityFailure(IdentityFailureCode.sessionRejected);
    }
    return IdentityUser(id: id, displayName: name as String?);
  }

  void _validate(Map<String, dynamic> data, {String? expected}) {
    final identity = _identity(data);
    if (data['app_id'] != ServiceConfiguration.applicationId ||
        data['access_token'] is! String ||
        (data['access_token'] as String).isEmpty ||
        expected != null && identity.id != expected) {
      throw const IdentityFailure(IdentityFailureCode.sessionRejected);
    }
  }

  @override
  Future<IdentityUser> signIn({
    required String account,
    required String password,
    String? otp,
  }) async {
    await initialize();
    if (_user != null) await signOut();
    if (_pendingLogout) await _finishLogout();
    return _signInUsing(() => session.login(account, password, otp ?? ''));
  }

  Future<IdentityUser> _signInUsing(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    final generation = _generation.current;
    _authenticating = true;
    try {
      final data = await request();
      _check(generation);
      _validate(data);
      if (!browser) {
        final refresh = data['refresh_token'];
        if (refresh is! String || refresh.isEmpty) {
          throw const IdentityFailure(IdentityFailureCode.sessionRejected);
        }
        _refresh = refresh;
      }
      _user = _identity(data);
      _acceptAccess(data);
      // Persist before publishing success; cancellation queues a tombstone after
      // this write, so a late secure-store completion cannot revive the session.
      await _persist(browser ? null : _record(logout: false));
      _check(generation);
      _events.add(IdentityEvent(type: IdentityEventType.signedIn, user: _user));
      return _user!;
    } catch (error) {
      if (_generation.isCurrent(generation) &&
          (_user != null || _refresh != null)) {
        try {
          await signOut();
        } catch (_) {
          /* Tombstone remains retryable. */
        }
      }
      throw _failure(error);
    } finally {
      _authenticating = false;
    }
  }

  @override
  Future<IdentityUser?> verifyCurrentUser() {
    final generation = _generation.current;
    return _verification ??= _verify(generation).whenComplete(() {
      if (_generation.isCurrent(generation)) _verification = null;
    });
  }

  Future<IdentityUser?> _verify(int generation) async {
    await initialize();
    _check(generation);
    if (_pendingLogout) {
      await _finishLogout();
      _check(generation);
      return null;
    }
    if (!browser && _refresh == null) return null;
    final expected = _user?.id;
    try {
      final data = await session.refresh(_refresh);
      _check(generation);
      _validate(data, expected: expected);
      _acceptAccess(data);
      final identity = _identity(data);
      _user = IdentityUser(
        id: identity.id,
        displayName: identity.displayName ?? _user?.displayName,
      );
      _events.add(
        IdentityEvent(type: IdentityEventType.tokenRefreshed, user: _user),
      );
      return _user;
    } catch (error) {
      final failure = _failure(error);
      if (_generation.isCurrent(generation) &&
          failure.code == IdentityFailureCode.sessionRejected) {
        _user = null;
        _refresh = null;
        _access = null;
        _datasetId = null;
        await _persist(null);
        _check(generation);
        // Browsers must probe HttpOnly cookies even for a fresh guest. The
        // service's missing-session response is normal in that case, rather
        // than evidence that a known login expired. Keep protocol/identity
        // mismatches and rejection of a previously accepted user visible.
        if (browser &&
            expected == null &&
            error is AppClientFailure &&
            error.status == 401 &&
            error.code == 'session_rejected') {
          return null;
        }
      }
      throw failure;
    }
  }

  @override
  void cancelRequests() {
    _generation.advance();
    _verification = null;
    _access = null;
    session.client.cancelRequests();
    if (_authenticating) {
      _pendingLogout = true;
      final tombstone = _record(logout: true);
      _user = null;
      _cancelSave = _persist(tombstone).catchError((Object _) {
        _cancelSaveFailed = true;
      });
    }
  }

  @override
  Future<void> clearLocalSession() async {
    cancelRequests();
    _pendingLogout = true;
    final tombstone = _record(logout: true);
    _user = null;
    _access = null;
    if (!_disposed) {
      _events.add(const IdentityEvent(type: IdentityEventType.signedOut));
    }
    await _persist(tombstone);
    _cancelSaveFailed = false;
  }

  Future<void> _finishLogout() async {
    await _cancelSave;
    if (_cancelSaveFailed) {
      throw const IdentityFailure(IdentityFailureCode.storage);
    }
    try {
      await session.logout(_refresh);
    } on AppClientFailure catch (error) {
      if (error.status != 401) throw _failure(error);
    }
    await _persist(null);
    _pendingLogout = false;
    _refresh = null;
  }

  @override
  Future<void> signOut() async {
    try {
      await clearLocalSession();
    } catch (_) {
      // A failed vault write must not prevent an independent server revocation
      // attempt. Keep reporting storage failure; never pretend local cleanup
      // succeeded or reuse this credential for another login.
      try {
        await session.logout(_refresh);
      } catch (_) {
        /* The caller must retry local cleanup; no credential is published. */
      }
      throw const IdentityFailure(IdentityFailureCode.storage);
    }
    try {
      await _finishLogout();
    } catch (_) {
      throw const IdentityFailure(IdentityFailureCode.remoteSignOutUnconfirmed);
    }
  }

  static IdentityFailure _failure(Object error) {
    if (error is IdentityFailure) return error;
    if (error is TimeoutException) {
      return const IdentityFailure(IdentityFailureCode.timeout);
    }
    if (error is! AppClientFailure) {
      return const IdentityFailure(IdentityFailureCode.unknown);
    }
    return IdentityFailure(switch (error.code) {
      'otp_required' => IdentityFailureCode.otpRequired,
      'invalid_otp' => IdentityFailureCode.invalidOtp,
      'invalid_credentials' => IdentityFailureCode.invalidCredentials,
      'account_denied' => IdentityFailureCode.accountDenied,
      'password_change_required' => IdentityFailureCode.passwordChangeRequired,
      'cancelled' => IdentityFailureCode.cancelled,
      'timeout' => IdentityFailureCode.timeout,
      'provider_timeout' => IdentityFailureCode.timeout,
      'network' => IdentityFailureCode.network,
      'storage' => IdentityFailureCode.storage,
      _ => switch (error.status) {
        401 => IdentityFailureCode.sessionRejected,
        403 => IdentityFailureCode.accountDenied,
        429 => IdentityFailureCode.rateLimited,
        int value when value >= 500 => IdentityFailureCode.providerUnavailable,
        _ => IdentityFailureCode.unknown,
      },
    });
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    cancelRequests();
    _disposed = true;
    session.client.close();
    await _events.close();
  }
}
