import 'dart:convert';

import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/community/services/board_public_sync.dart';
import 'package:board_game_agent/features/community/services/public_publication.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/games/state/catalog_provider.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/identity/services/tv_pairing_client.dart';
import 'package:board_game_agent/features/identity/state/account_runtime.dart';
import 'package:board_game_agent/features/television/tv_controller.dart';
import 'package:board_game_agent/ui/tv/tv_host.dart';
import 'package:board_game_agent/ui/tv/tv_pairing_coordinator.dart';
import 'package:board_game_agent/ui/tv/tv_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/riverpod_test_harness.dart';

class _FakeTvAccount extends Fake implements TvController {
  _FakeTvAccount({
    this.signedIn = false,
    this.name = '',
    this.lifetime = const Duration(seconds: 2),
  });

  bool signedIn;
  String name;
  Duration lifetime;
  Object? startFailure;
  bool signInOnStartFailure = false;
  int starts = 0;
  int cancels = 0;
  String nextPollStatus = 'pending';

  @override
  bool get isSignedIn => signedIn;

  @override
  String get displayName => name;

  @override
  AppCopy get copy => AppCopy(AppLanguage.zhHans);

  @override
  Future<TvPairingTicket> startTvPairing() async {
    starts++;
    if (startFailure case final failure?) {
      if (signInOnStartFailure) {
        signedIn = true;
        name = 'Alex';
      }
      throw failure;
    }
    return TvPairingTicket(
      'ABCD2345',
      'hidden',
      TvDeviceKind.web,
      const {},
      lifetime,
      'https://example.test',
      discoveryId: '11111111-2222-3333-4444-555555555555',
    );
  }

  @override
  Future<TvPairingResult> pollTvPairing(
    TvPairingTicket ticket, {
    required bool Function() isCurrent,
    String? confirmationId,
  }) async {
    if (nextPollStatus == 'approved') {
      signedIn = true;
      name = 'Alex';
    }
    return (status: nextPollStatus, request: null);
  }

  @override
  Future<void> cancelTvPairing(TvPairingTicket ticket) async {
    cancels++;
  }
}

void main() {
  testWidgets('TV reports start errors and permits one retry at a time', (
    tester,
  ) async {
    final account = _FakeTvAccount()
      ..startFailure = const AppClientFailure('session_busy', status: 409);
    final pairing = TvPairingCoordinator(account: account, isWeb: true);
    addTearDown(pairing.dispose);
    Map<String, Object?> snapshot() =>
        pairing.toPayload(initialView: 'pairing')['accountPairing']
            as Map<String, Object?>;
    pairing.openPairing();
    pairing.refresh();
    await tester.pump();
    expect(account.starts, 1);
    expect(snapshot()['qrMatrix'], isNull);
    expect(snapshot()['notice'], contains('登录会话冲突'));
    account.startFailure = null;
    pairing.refresh();
    await tester.pump();
    expect(account.starts, 2);
    expect(snapshot()['notice'], isNull);
    expect(snapshot()['qrMatrix'], isNotEmpty);
    pairing.closePairing();
  });

  testWidgets(
    'TV coordinator maps invalid_origin, StateError, 5xx and adopts signed-in recovery',
    (tester) async {
      final account = _FakeTvAccount();
      final pairing = TvPairingCoordinator(account: account, isWeb: true);
      addTearDown(pairing.dispose);
      Map<String, Object?> snapshot() =>
          pairing.toPayload(initialView: 'pairing')['accountPairing']
              as Map<String, Object?>;

      pairing.openPairing();
      await tester.pump();

      for (final (Object failure, String expectedText) in [
        (
          const AppClientFailure('bad origin', code: 'invalid_origin'),
          'HTTPS 或本机地址',
        ),
        (StateError('应用服务尚未就绪'), '账号服务尚未就绪'),
        (const AppClientFailure('unavailable', status: 503), '暂时不可用'),
        (
          const IdentityFailure(IdentityFailureCode.sessionRejected),
          '账号状态同步中',
        ),
      ]) {
        account.startFailure = failure;
        pairing.refresh();
        await tester.pump();
        expect(snapshot()['qrMatrix'], isNull);
        expect(snapshot()['notice'], contains(expectedText));
      }

      // If start fails because restore adopted an existing login, clear error.
      account
        ..startFailure = const IdentityFailure(
          IdentityFailureCode.sessionRejected,
        )
        ..signInOnStartFailure = true;
      pairing.refresh();
      await tester.pump();
      expect(pairing.toPayload(initialView: 'pairing')['signedIn'], isTrue);
      expect(snapshot()['notice'], isNull);
      expect(snapshot()['loading'], isFalse);
      pairing.closePairing();
    },
  );

  test(
    'TvController recovers from stale guest 409 by resetting browser session once',
    () async {
      SharedPreferences.setMockInitialValues({});
      const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final calls = <String>[];
      var starts = 0;
      var loggedOut = false;
      final container = createTestProviderContainer();
      final account = bindAccount(
        providers: container,
        browserAccounts: true,
        browserOrigin: Uri.parse('https://games.test'),
        httpClientFactory: () => MockClient((request) async {
          final action = request.url.pathSegments.last;
          calls.add(action);
          return switch (action) {
            'bootstrap' => http.Response(
              jsonEncode({
                'csrf_token': loggedOut ? 'fresh-csrf' : 'stale-csrf',
                'authenticated': false,
              }),
              200,
            ),
            'restore' => http.Response(
              jsonEncode({'detail': 'session_rejected'}),
              401,
            ),
            'logout' => () {
              loggedOut = true;
              return http.Response(jsonEncode({'revoked': true}), 200);
            }(),
            'start' => () {
              starts++;
              if (!loggedOut) {
                return http.Response(
                  jsonEncode({'detail': 'session_busy'}),
                  409,
                );
              }
              return http.Response(
                jsonEncode({
                  'code': 'ABCD2345',
                  'device_key': key,
                  'expires_in': 180,
                }),
                200,
              );
            }(),
            _ => http.Response('{}', 200),
          };
        }),
        sessionStoreFactory: (_) => _MemoryRefreshStore(),
        personalStoreFactory: (scope, dataset) async =>
            _NullPersonalStore(scope, dataset),
        switchScope: (_) async {},
        publicSyncFactory: _noopPublicSync,
      );
      addTearDown(account.close);
      await account.initialize();
      calls.clear();

      final controller = container.read(tvControllerProvider);
      final ticket = await controller.startTvPairing();
      expect(ticket.code, 'ABCD2345');
      expect(ticket.headers['X-CSRF-Token'], 'fresh-csrf');
      expect(starts, 2);
      expect(calls, [
        'bootstrap',
        'start',
        'bootstrap',
        'restore',
        'bootstrap',
        'logout',
        'bootstrap',
        'start',
      ]);
    },
  );

  test(
    'TvController adopts active signed-in cookie on 409 without logging out',
    () async {
      SharedPreferences.setMockInitialValues({});
      final calls = <String>[];
      var signedInOnServer = false;
      final container = createTestProviderContainer();
      final account = bindAccount(
        providers: container,
        browserAccounts: true,
        browserOrigin: Uri.parse('https://games.test'),
        httpClientFactory: () => MockClient((request) async {
          final action = request.url.pathSegments.last;
          calls.add(action);
          return switch (action) {
            'bootstrap' => http.Response(
              jsonEncode({
                'csrf_token': 'server-csrf',
                'authenticated': signedInOnServer,
              }),
              200,
            ),
            'restore' =>
              signedInOnServer
                  ? http.Response(
                      jsonEncode({
                        'app_id': 'board_game_agent',
                        'user_id': 'a' * 64,
                        'display_name': 'Alex',
                        'access_token': 'token-1',
                      }),
                      200,
                    )
                  : http.Response(
                      jsonEncode({'detail': 'session_rejected'}),
                      401,
                    ),
            'start' => http.Response(
              jsonEncode({'detail': 'session_busy'}),
              409,
            ),
            _ => http.Response('{}', 200),
          };
        }),
        sessionStoreFactory: (_) => _MemoryRefreshStore(),
        personalStoreFactory: (scope, dataset) async =>
            _NullPersonalStore(scope, dataset),
        switchScope: (_) async {},
        publicSyncFactory: _noopPublicSync,
      );
      addTearDown(account.close);
      await account.initialize();
      expect(account.isSignedIn, isFalse);

      // Simulate another tab signing in before TV pairing starts.
      signedInOnServer = true;
      calls.clear();

      final controller = container.read(tvControllerProvider);
      await expectLater(
        controller.startTvPairing(),
        throwsA(isA<IdentityFailure>()),
      );
      expect(account.isSignedIn, isTrue);
      expect(controller.isSignedIn, isTrue);
      expect(calls, isNot(contains('logout')));
    },
  );

  test(
    'TvController initializes account service on demand when gateway is null',
    () async {
      SharedPreferences.setMockInitialValues({});
      const key = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      final container = createTestProviderContainer();
      final account = bindAccount(
        providers: container,
        browserAccounts: true,
        browserOrigin: Uri.parse('https://games.test'),
        httpClientFactory: () => MockClient((request) async {
          final action = request.url.pathSegments.last;
          return switch (action) {
            'bootstrap' => http.Response(
              jsonEncode({'csrf_token': 'lazy-csrf', 'authenticated': false}),
              200,
            ),
            'restore' => http.Response(
              jsonEncode({'detail': 'session_rejected'}),
              401,
            ),
            'start' => http.Response(
              jsonEncode({
                'code': 'WXYZ6789',
                'device_key': key,
                'expires_in': 180,
              }),
              200,
            ),
            _ => http.Response('{}', 200),
          };
        }),
        sessionStoreFactory: (_) => _MemoryRefreshStore(),
        personalStoreFactory: (scope, dataset) async =>
            _NullPersonalStore(scope, dataset),
        switchScope: (_) async {},
        publicSyncFactory: _noopPublicSync,
      );
      addTearDown(account.close);

      // Deliberately skip account.initialize() to simulate failed startup init.
      final controller = container.read(tvControllerProvider);
      final ticket = await controller.startTvPairing();
      expect(ticket.code, 'WXYZ6789');
    },
  );

  test('encodeTvQrMatrix produces square ECC-H bitstring', () {
    final encoded = encodeTvQrMatrix('board-game-agent:tv:ABCD2345');
    expect(encoded.size, greaterThanOrEqualTo(25));
    expect(encoded.matrix.length, encoded.size * encoded.size);
    expect(RegExp(r'^[01]+$').hasMatch(encoded.matrix), isTrue);
  });

  testWidgets(
    'TV guest starts on unified pairing view with QR matrix, expires, refreshes, skips and re-opens cleanly',
    (tester) async {
      final account = _FakeTvAccount();
      final sent = <Map<String, dynamic>>[];
      final overlays = <bool>[];
      final hostKey = GlobalKey<TvHostState>();

      Map<String, dynamic> latestSession() =>
          sent.lastWhere((m) => m['method'] == 'tv.session')['params']
              as Map<String, dynamic>;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tvControllerProvider.overrideWithValue(account),
            catalogSnapshotProvider.overrideWithValue(const <GameInfo>[]),
          ],
          child: MaterialApp(
            home: TvHost(
              key: hostKey,
              sendWeb: (raw) =>
                  sent.add(jsonDecode(raw) as Map<String, dynamic>),
              overlayWeb: overlays.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(overlays, [false]);
      expect(account.starts, 1);
      final first = latestSession();
      expect(first['initialView'], 'pairing');
      final pairing1 = first['accountPairing'] as Map<String, dynamic>;
      expect(pairing1['active'], isTrue);
      expect(pairing1['displayCode'], 'ABCD-2345');
      expect(pairing1['discoveryLabel'], '5555');
      final qrSize = pairing1['qrSize'] as int;
      final qrMatrix = pairing1['qrMatrix'] as String;
      expect(qrMatrix.length, qrSize * qrSize);

      // Ticket expires after 2 seconds and cancels remotely
      await tester.pump(const Duration(seconds: 2));
      expect(account.cancels, 1);
      final expired = latestSession()['accountPairing'] as Map<String, dynamic>;
      expect(expired['qrMatrix'], isNull);
      expect(expired['notice'], isNotNull);

      // Refresh from tv-web starts a fresh ticket
      hostKey.currentState!.receive(jsonEncode({'type': 'pairing.refresh'}));
      await tester.pump();
      expect(account.starts, 2);
      final refreshed =
          latestSession()['accountPairing'] as Map<String, dynamic>;
      expect(refreshed['qrMatrix'], isNotNull);

      // Skipping pairing cancels active ticket immediately without blocking
      hostKey.currentState!.receive(jsonEncode({'type': 'pairing.close'}));
      await tester.pump();
      expect(account.cancels, 2);
      final closed = latestSession()['accountPairing'] as Map<String, dynamic>;
      expect(closed['active'], isFalse);

      // Re-opening pairing from header pill starts a fresh ticket; dispose cancels it
      hostKey.currentState!.receive(jsonEncode({'type': 'pairing.open'}));
      await tester.pump();
      expect(account.starts, 3);

      await tester.pumpWidget(const SizedBox());
      expect(account.cancels, 3);
    },
  );

  testWidgets(
    'Signed-in TV user opens directly on home without starting pairing',
    (tester) async {
      final account = _FakeTvAccount(signedIn: true, name: 'Alex');
      final sent = <Map<String, dynamic>>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tvControllerProvider.overrideWithValue(account),
            catalogSnapshotProvider.overrideWithValue(const <GameInfo>[]),
          ],
          child: MaterialApp(
            home: TvHost(
              sendWeb: (raw) =>
                  sent.add(jsonDecode(raw) as Map<String, dynamic>),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(account.starts, 0);
      final session =
          sent.lastWhere((m) => m['method'] == 'tv.session')['params']
              as Map<String, dynamic>;
      expect(session['initialView'], 'home');
      expect(session['signedIn'], isTrue);
      expect(session['displayName'], 'Alex');
    },
  );

  testWidgets(
    'Approved pairing pushes signed-in state without canceling ticket',
    (tester) async {
      final account = _FakeTvAccount(lifetime: const Duration(seconds: 10))
        ..nextPollStatus = 'approved';
      final sent = <Map<String, dynamic>>[];
      final hostKey = GlobalKey<TvHostState>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tvControllerProvider.overrideWithValue(account),
            catalogSnapshotProvider.overrideWithValue(const <GameInfo>[]),
          ],
          child: MaterialApp(
            home: TvHost(
              key: hostKey,
              sendWeb: (raw) =>
                  sent.add(jsonDecode(raw) as Map<String, dynamic>),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();

      final approved =
          sent.lastWhere((m) => m['method'] == 'tv.session')['params']
              as Map<String, dynamic>;
      expect(approved['signedIn'], isTrue);
      expect(approved['displayName'], 'Alex');
      expect((approved['accountPairing'] as Map)['approved'], isTrue);

      hostKey.currentState!.receive(jsonEncode({'type': 'pairing.close'}));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      expect(account.cancels, 0);
    },
  );

  testWidgets(
    'TvReader enforces Twilight Amber darkroom theme over light app',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData.light(),
            home: TvReader(
              game: GameInfo.empty(),
              scope: null,
              onBack: () {},
              onPage: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, tvDarkroomPalette.pageBackground);
      final theme = Theme.of(tester.element(find.byType(Scaffold)));
      expect(theme.brightness, Brightness.dark);
    },
  );
}

class _MemoryRefreshStore implements RefreshSessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
  @override
  Future<void> delete() async => value = null;
}

class _NullPersonalStore extends Fake implements BoardPersonalStore {
  _NullPersonalStore(this.scope, this.dataset);
  final String scope;
  final String dataset;
  @override
  Future<void> close() async {}
}

class _NoopPublicSync extends Fake implements BoardPublicSync {
  @override
  String? get error => null;
  @override
  Future<void> start() async {}
  @override
  Future<void> close() async {}
}

Future<BoardPublicSync> _noopPublicSync({
  required AppJsonClient client,
  required bool Function() active,
  required Future<void> Function(bool statistics, Set<String> games) refresh,
  required Future<void> Function(List<PublicPublication>) refreshPublications,
  void Function()? onStatusChanged,
}) async => _NoopPublicSync();
