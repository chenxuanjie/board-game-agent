import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/identity/services/tv_pairing_client.dart';
import 'package:board_game_agent/features/television/tv_controller.dart';
import 'package:board_game_agent/ui/tv/tv_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

class _Account extends Fake implements TvController {
  int starts = 0;
  int cancels = 0;
  @override
  bool get isSignedIn => false;
  @override
  AppCopy get copy => AppCopy(AppLanguage.zhHans);
  @override
  Future<TvPairingTicket> startTvPairing() async {
    starts++;
    return const TvPairingTicket(
      'ABCD2345',
      'hidden',
      TvDeviceKind.web,
      {},
      Duration(seconds: 2),
      'https://example.test',
      discoveryId: '11111111-2222-3333-4444-555555555555',
    );
  }

  @override
  Future<void> cancelTvPairing(TvPairingTicket ticket) async {
    cancels++;
  }
}

void main() {
  testWidgets(
    'TV guest sees QR first even with discovery, can renew and skip for one visit',
    (tester) async {
      final account = _Account();
      final overlays = <bool>[];
      Widget entry(int visit) => ProviderScope(
        overrides: [tvControllerProvider.overrideWithValue(account)],
        child: MaterialApp(
          home: TvEntry(
            key: ValueKey(visit),
            overlayWeb: overlays.add,
            child: const Text('home'),
          ),
        ),
      );
      await tester.pumpWidget(entry(1));
      await tester.pump();
      expect(find.text('home'), findsNothing);
      expect(find.textContaining('ABCD-2345'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(QrImageView), findsNothing);
      expect(account.cancels, 1);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(account.cancels, 2);
      await tester.pumpWidget(entry(2));
      await tester.pump();
      expect(find.byType(QrImageView), findsOneWidget);
      expect(overlays, [true, false, true]);
      await tester.pumpWidget(const SizedBox());
      expect(account.cancels, 3);
    },
  );
}
