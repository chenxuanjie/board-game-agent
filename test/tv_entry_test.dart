import 'dart:convert';

import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/games/state/catalog_provider.dart';
import 'package:board_game_agent/features/identity/services/tv_pairing_client.dart';
import 'package:board_game_agent/features/television/tv_controller.dart';
import 'package:board_game_agent/ui/tv/tv_host.dart';
import 'package:board_game_agent/ui/tv/tv_pairing_coordinator.dart';
import 'package:board_game_agent/ui/tv/tv_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTvAccount extends Fake implements TvController {
  _FakeTvAccount({
    this.signedIn = false,
    this.name = '',
    this.lifetime = const Duration(seconds: 2),
  });

  bool signedIn;
  String name;
  Duration lifetime;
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
