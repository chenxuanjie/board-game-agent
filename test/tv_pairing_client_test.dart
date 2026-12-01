import 'dart:convert';

import 'package:app_client/app_client.dart';
import 'package:board_game_agent/features/identity/services/tv_pairing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('accepts the visible code and application QR payload', () {
    expect(parseTvPairingCode('abcd-2345'), 'ABCD2345');
    expect(parseTvPairingCode('board-game-agent:tv:ABCD2345'), 'ABCD2345');
    expect(parseTvPairingCode('https://elsewhere.test/ABCD2345'), isNull);
    expect(parseTvPairingCode('ABCD0125'), isNull);
  });

  test(
    'web pairs with same-origin CSRF and keeps the key out of the QR',
    () async {
      final calls = <http.Request>[];
      const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final transport = _client(
        MockClient((request) async {
          calls.add(request);
          final action = request.url.pathSegments.last;
          return http.Response(
            jsonEncode(switch (action) {
              'bootstrap' => {'csrf_token': 'server-csrf'},
              'start' => {
                'code': 'ABCD2345',
                'device_key': key,
                'expires_in': 180,
              },
              _ => {'status': 'pending'},
            }),
            200,
          );
        }),
      );
      addTearDown(transport.close);
      final client = TvPairingClient(transport, browser: true);
      final ticket = await client.start();
      expect(ticket.displayCode, 'ABCD-2345');
      expect(ticket.qrData, 'board-game-agent:tv:ABCD2345');
      expect(ticket.qrData, isNot(contains(ticket.key)));
      expect((await client.poll(ticket))['status'], 'pending');
      await client.cancel(ticket);
      expect(calls.map((request) => request.url.path), [
        '/api/v1/apps/board_game_agent/auth/browser/bootstrap',
        '/api/v1/apps/board_game_agent/tv/start',
        '/api/v1/apps/board_game_agent/tv/poll',
        '/api/v1/apps/board_game_agent/tv/cancel',
      ]);
      for (final call in calls.skip(1)) {
        expect(call.headers['x-csrf-token'], 'server-csrf');
        expect((jsonDecode(call.body) as Map)['kind'], 'web');
      }
      expect((jsonDecode(calls.last.body) as Map)['device_key'], key);
    },
  );

  test('phone approves and revokes with its authenticated session', () async {
    final calls = <http.Request>[];
    final transport = _client(
      MockClient((request) async {
        calls.add(request);
        return http.Response('{"kind":"android","revoked":true}', 200);
      }),
    );
    addTearDown(transport.close);
    final pairing = TvPairingClient(transport, browser: false);
    expect(
      await pairing.inspect('ABCD2345', 'phone-token'),
      TvDeviceKind.android,
    );
    await pairing.approve('ABCD2345', 'phone-token');
    await pairing.revoke('3e9169fb-384c-464f-a896-722db5bf1de5', 'phone-token');
    expect(calls.map((request) => request.url.pathSegments.last), [
      'inspect',
      'approve',
      'revoke',
    ]);
    expect(
      calls.map((request) => request.headers['authorization']),
      everyElement('Bearer phone-token'),
    );
  });

  test('phone discovers and requests the selected TV without a code', () async {
    const id = '3e9169fb-384c-464f-a896-722db5bf1de5';
    final calls = <http.Request>[];
    final transport = _client(
      MockClient((request) async {
        calls.add(request);
        return http.Response(
          request.method == 'GET'
              ? '{"devices":[{"kind":"web","id":"$id"}]}'
              : '{"status":"requested"}',
          200,
        );
      }),
    );
    addTearDown(transport.close);
    final client = TvPairingClient(transport, browser: false);
    final tv = (await client.nearby('phone-token')).single;
    expect(tv.kind, TvDeviceKind.web);
    expect(NearbyTv.label(tv.id), '1DE5');
    await client.requestNearby(tv, 'phone-token');
    expect(calls.first.url.path, endsWith('/tv/nearby'));
    expect(calls.last.url.path, endsWith('/tv/nearby/$id/request'));
    expect(jsonDecode(calls.last.body), isEmpty);
    expect(
      calls.map((call) => call.headers['authorization']),
      everyElement('Bearer phone-token'),
    );
  });
}

AppJsonClient _client(http.Client transport) => AppJsonClient(
  Uri.parse('https://games.test'),
  applicationId: 'board_game_agent',
  baseUri: Uri.parse('https://games.test/api/'),
  client: transport,
);
