import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:board_game_agent/features/identity/services/tv_remote_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a slow old status cannot replace a newer TV connection', (
    tester,
  ) async {
    final pending = Completer<bool>();
    var calls = 0;
    final session = TvRemoteSession(
      readStatus: (tv, remote) async {
        calls++;
        return tv == 'first' ? pending.future : true;
      },
    );
    session.attach('first', 'old');
    final checking = session.check();
    expect(identical(checking, session.check()), isTrue);
    session.attach('second', 'new');
    pending.completeError(const AppClientFailure('expired', status: 401));
    await checking;
    expect(session.matches('second', 'new'), isTrue);
    expect(session.isConnected, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 2);
    expect(session.isConnected, isTrue);
    session.dispose();
  });

  testWidgets('temporary errors recover and confirmed expiry stops keepalive', (
    tester,
  ) async {
    Object? failure;
    var calls = 0;
    final session = TvRemoteSession(
      readStatus: (_, _) async {
        calls++;
        if (failure != null) throw failure;
        return true;
      },
    );
    session.attach('tv', 'remote');
    failure = const AppClientFailure('network');
    await tester.pump(const Duration(seconds: 2));
    expect(session.isConnected, isFalse);
    expect(session.matches('tv', 'remote'), isTrue);
    failure = null;
    await tester.pump(const Duration(seconds: 2));
    expect(session.isConnected, isTrue);
    failure = const AppClientFailure('missing', status: 404);
    await tester.pump(const Duration(seconds: 2));
    expect(session.connection, isNotNull);
    await tester.pump(const Duration(seconds: 2));
    expect(session.connection, isNull);
    final stopped = calls;
    await tester.pump(const Duration(seconds: 10));
    expect(calls, stopped);
    session.dispose();
  });

  testWidgets('foreground resumes the same session and clear cancels polling', (
    tester,
  ) async {
    var calls = 0;
    final session = TvRemoteSession(
      readStatus: (_, _) async {
        calls++;
        return true;
      },
    );
    session.attach('tv', 'remote');
    session.setForeground(false);
    await tester.pump(const Duration(seconds: 8));
    expect(calls, 0);
    expect(session.matches('tv', 'remote'), isTrue);
    session.setForeground(true);
    await tester.pump();
    expect(calls, 1);
    expect(session.isConnected, isTrue);
    session.clear();
    await tester.pump(const Duration(seconds: 10));
    expect(calls, 1);
    expect(session.connection, isNull);
    session.dispose();
  });
}
