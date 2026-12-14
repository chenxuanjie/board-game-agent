import 'dart:async';
import 'dart:convert';

import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:board_game_agent/features/community/services/board_public_sync.dart';
import 'package:board_game_agent/features/identity/state/account_runtime.dart';
import 'package:board_game_agent/features/identity/state/service_connection_provider.dart';
import 'package:board_game_agent/features/settings/state/app_settings_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/failing_preferences_store.dart';
import 'support/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('a retired account cannot detach the next binding', () {
    final container = createTestProviderContainer();
    final original = bindAccount(providers: container);
    expect(container.read(accountStatusProvider)?.actions, same(original));
    expect(() => bindAccount(providers: container), throwsStateError);

    original.close();
    expect(container.read(accountStatusProvider), isNull);
    final next = bindAccount(providers: container);
    expect(next, isNot(same(original)));
    original.close();
    expect(container.read(accountStatusProvider)?.actions, same(next));
    next.close();
  });

  test(
    'browser origin ignores native settings and cannot be changed',
    () async {
      const key = ServiceConnection.serviceOriginKey;
      SharedPreferences.setMockInitialValues({
        key: 'https://native.example.test',
      });
      final service = bindAccount(
        providers: createTestProviderContainer(),
        browserAccounts: true,
        browserOrigin: Uri.parse('https://web.example.test/subpath'),
        gatewayFactory: (_) async => FixtureGateway(),
        switchScope: (_) async {},
        publicSyncFactory:
            ({
              required client,
              required active,
              required refresh,
              required refreshPublications,
              onStatusChanged,
            }) async => FixturePublicSync(),
      );
      addTearDown(service.close);
      await service.initialize();
      expect(service.connection.serviceAddress, 'https://web.example.test');
      await expectLater(
        service.connection.configureService('https://other.example.test'),
        throwsStateError,
      );
      await expectLater(
        service.connection.clearConfiguration(),
        throwsStateError,
      );
      expect(
        (await SharedPreferences.getInstance()).getString(key),
        'https://native.example.test',
      );
    },
  );
  test(
    'a rejected preference write keeps the published setting and allows a retry',
    () async {
      final store = FailingPreferencesStore()..install();
      final container = createTestProviderContainer();
      final settings = container.read(appSettingsProvider.notifier);
      store.reject = (_) => true;
      await expectLater(settings.setCheckForUpdates(false), throwsStateError);
      expect(container.read(checkForUpdatesProvider), isTrue);
      store.reject = (_) => false;
      await settings.setCheckForUpdates(false);
      expect(container.read(checkForUpdatesProvider), isFalse);
    },
  );
  test(
    'failed drafts block logout until recovery, then repeated logout succeeds',
    () async {
      final store = FailingPreferencesStore()..install();
      final service = bindAccount(
        providers: createTestProviderContainer(),
        gatewayFactory: (_) async => FixtureGateway(),
        savedLoginStorage: MemoryStorage(),
        switchScope: (_) async {},
        publicSyncFactory:
            ({
              required client,
              required active,
              required refresh,
              required refreshPublications,
              onStatusChanged,
            }) async => FixturePublicSync(),
      );
      addTearDown(service.close);
      await service.connection.configureService('https://service.example.test');
      await service.signIn(account: 'alice', password: 'fixture');
      final comments = service.commentController.service!;
      store.reject = (key) => key.contains('.draft.');
      await expectLater(
        comments.saveDraft('cabo', null, {'text': 'Alice draft'}),
        throwsStateError,
      );
      await expectLater(
        service.commentController.drainLocalWrites(),
        throwsStateError,
      );
      await service.signOut();
      expect(service.isSignedIn, isFalse);
      expect(service.dataScopeReady, isFalse);
      await service.restore();
      expect(service.dataScopeReady, isFalse);
      store.reject = (_) => false;
      await service.restore();
      expect(service.dataScopeReady, isTrue);
      expect(service.error, isNull);
      final draftKey = (await store.getAll()).keys.singleWhere(
        (key) => key.contains('.draft.'),
      );
      expect((await store.getAll())[draftKey], contains('Alice draft'));
      await service.signOut();
      await service.commentController.drainLocalWrites();
      expect(service.dataScopeReady, isTrue);
      await service.signIn(account: 'bob', password: 'fixture');
      expect(
        await service.commentController.service!.readDraft('cabo', null),
        isNull,
      );
      await expectLater(
        comments.saveDraft('cabo', null, {'text': 'late'}),
        throwsStateError,
      );
      expect((await store.getAll())[draftKey], contains('Alice draft'));
    },
  );
  test(
    'guest account page stays error-free on startup, resume and after logout',
    () async {
      var restores = 0;
      final service = bindAccount(
        providers: createTestProviderContainer(),
        browserAccounts: true,
        browserOrigin: Uri.parse('https://site.example.test'),
        sessionStoreFactory: (_) => MemoryStorage(),
        switchScope: (_) async {},
        httpClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/bootstrap')) {
            return http.Response(
              jsonEncode({'csrf_token': 'test-csrf', 'authenticated': false}),
              200,
            );
          }
          if (request.url.path.endsWith('/restore')) {
            restores++;
            return http.Response('{"detail":"session_rejected"}', 401);
          }
          if (request.url.path.endsWith('/logout')) {
            return http.Response('{}', 200);
          }
          throw StateError('Unexpected request: ${request.url.path}');
        }),
        publicSyncFactory:
            ({
              required client,
              required active,
              required refresh,
              required refreshPublications,
              onStatusChanged,
            }) async => FixturePublicSync(),
      );
      addTearDown(service.close);
      await service.initialize();
      expect(restores, 1);
      expect(service.isSignedIn, isFalse);
      expect(service.error, isNull);
      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      for (var turn = 0; turn < 20 && service.isBusy; turn++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(restores, 2);
      expect(service.error, isNull);
      await service.signOut();
      await service.restore();
      expect(service.isSignedIn, isFalse);
      expect(service.dataScopeReady, isTrue);
      expect(service.error, isNull);
    },
  );
  test(
    'public subscription failure cannot block account switching or logout',
    () async {
      final subscriptions = <FixturePublicSync>[];
      final refreshes = <Future<void> Function(bool, Set<String>)>[];
      final service = bindAccount(
        providers: createTestProviderContainer(),
        gatewayFactory: (_) async => FixtureGateway(),
        savedLoginStorage: MemoryStorage(),
        switchScope: (_) async {},
        publicSyncFactory:
            ({
              required client,
              required active,
              required refresh,
              required refreshPublications,
              onStatusChanged,
            }) async {
              refreshes.add(refresh);
              final sync = FixturePublicSync();
              subscriptions.add(sync);
              return sync;
            },
      );
      addTearDown(service.close);
      await service.connection.configureService('https://service.example.test');
      await Future<void>.delayed(Duration.zero);
      final guest = subscriptions.last, staleRefresh = refreshes.last;
      await service.signIn(account: 'reader', password: 'fixture');
      expect(guest.closes, 0);
      expect(service.isSignedIn, isTrue);
      expect(service.error, isNull);
      expect(subscriptions, hasLength(1));
      final signedIn = subscriptions.last;
      await service.signOut();
      expect(signedIn.closes, 0);
      await service.connection.clearConfiguration();
      expect(signedIn.closes, 1);
      await expectLater(staleRefresh(true, {}), throwsStateError);
      expect(service.isSignedIn, isFalse);
      expect(service.dataScopeReady, isTrue);
      expect(service.error, isNull);
    },
  );
  test(
    'cancelling an accepted account during scope activation still signs out',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      final service = bindAccount(
        providers: createTestProviderContainer(),
        gatewayFactory: (_) async => FixtureGateway(),
        savedLoginStorage: MemoryStorage(),
        switchScope: (scope) async {
          if (scope != null) {
            entered.complete();
            await release.future;
          }
        },
      );
      addTearDown(service.close);
      await service.connection.configureService('https://service.example.test');
      final attempt = service.signIn(account: 'reader', password: 'fixture');
      await entered.future;
      final cancellation = service.cancelSignIn();
      release.complete();
      await Future.wait([attempt, cancellation]);
      expect(service.user, isNull);
      expect(service.currentAccountScope, isNull);
    },
  );
  test(
    'API selection, account switching and logout use isolated fresh scopes',
    () async {
      final gateway = FixtureGateway(),
          container = createTestProviderContainer();
      final scopes = <String?>[];
      final service = bindAccount(
        providers: container,
        gatewayFactory: (_) async => gateway,
        savedLoginStorage: MemoryStorage(),
        switchScope: (scope) async => scopes.add(scope),
      );
      addTearDown(service.close);
      await service.connection.configureService('https://service.example.test');
      await service.signIn(account: 'first', password: 'fixture');
      final first = service.currentAccountScope;
      expect(service.user?.id, 'first');
      expect(first, isNotNull);

      await service.signOut();
      expect(service.user, isNull);
      expect(scopes.last, isNull);
      await service.signIn(account: 'second', password: 'fixture');
      expect(service.currentAccountScope, isNot(first));
      expect(service.auth.savedLogins.first.username, 'second');
    },
  );
  test('failed scope activation stays covered until retry', () async {
    var fail = true;
    final service = bindAccount(
      providers: createTestProviderContainer(),
      gatewayFactory: (_) async => FixtureGateway(),
      savedLoginStorage: MemoryStorage(),
      switchScope: (_) async {
        if (fail) throw StateError('fixture');
      },
    );
    addTearDown(service.close);
    await service.connection.configureService('https://service.example.test');
    await service.signIn(account: 'first', password: 'fixture');
    expect(service.dataScopeReady, isFalse);
    fail = false;
    await service.restore();
    expect(service.dataScopeReady, isTrue);
  });
  test('OTP and cancelled attempts never publish a late account', () async {
    final gateway = FixtureGateway()..otpRequired = true;
    final service = bindAccount(
      providers: createTestProviderContainer(),
      gatewayFactory: (_) async => gateway,
      savedLoginStorage: MemoryStorage(),
      switchScope: (_) async {},
    );
    addTearDown(service.close);
    await service.connection.configureService('https://service.example.test');
    await service.signIn(account: 'first', password: 'fixture');
    expect(service.needsOtp, isTrue);
    expect(service.user, isNull);
    await service.signIn(account: 'first', password: 'fixture', otp: '123456');
    expect(service.user?.id, 'first');
    await service.signOut();
    gateway.pending = Completer<IdentityUser>();
    final attempt = service.signIn(
      account: 'late',
      password: 'fixture',
      otp: '123456',
    );
    await Future<void>.delayed(Duration.zero);
    await service.cancelSignIn();
    gateway.pending!.complete(const IdentityUser(id: 'late'));
    await attempt;
    expect(service.user, isNull);
  });
}

class FixturePublicSync extends Fake implements BoardPublicSync {
  int closes = 0;
  @override
  String? get error => null;
  @override
  Future<void> start() async {}
  @override
  Future<void> close() async {
    closes++;
    throw StateError('Public SQLite close failure');
  }
}

class MemoryStorage implements IdentitySessionStorage, RefreshSessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
  @override
  Future<void> delete() async => value = null;
}

class FixtureGateway implements IdentityGateway, IdentityLocalSessionCleanup {
  IdentityUser? current;
  bool otpRequired = false;
  Completer<IdentityUser>? pending;
  @override
  IdentityUser? get cachedUser => current;
  @override
  Stream<IdentityEvent> get changes => const Stream.empty();
  @override
  Future<IdentityUser> signIn({
    required String account,
    required String password,
    String? otp,
  }) async {
    if (otpRequired && otp == null) {
      throw const IdentityFailure(IdentityFailureCode.otpRequired);
    }
    if (pending != null) return pending!.future;
    return current = IdentityUser(id: account, displayName: account);
  }

  @override
  Future<IdentityUser?> verifyCurrentUser() async => current;
  @override
  Future<void> signOut() => clearLocalSession();
  @override
  Future<void> clearLocalSession() async {
    current = null;
  }

  @override
  void cancelRequests() {}
  @override
  Future<void> dispose() async {}
}
