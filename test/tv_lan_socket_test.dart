import 'package:board_game_agent/features/television/tv_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:board_game_agent/features/identity/services/tv_pairing_client.dart';
import 'package:board_game_agent/features/television/tv_lan_client.dart';
import 'package:board_game_agent/features/television/tv_lan_protocol.dart';
import 'package:board_game_agent/features/television/tv_lan_receiver_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _device = 'bcdc524f-a5f7-467e-b50a-d7c4b459bfe4';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'published JSON-RPC examples match the real receiver over a socket',
    () async {
      final examples =
          jsonDecode(
                File(
                  'docs/protocols/tv-lan-v1.examples.json',
                ).readAsStringSync(),
              )
              as Map;
      final server = await TvLanReceiver.start(
        deviceId: _device,
        name: 'Fixture TV',
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        dispatch: (_) async {},
      );
      addTearDown(server.close);
      final socket = await WebSocket.connect(server.peer!.endpoint.toString());
      addTearDown(() => socket.close());
      final output = StreamIterator(socket);
      addTearDown(output.cancel);
      for (final name in ['hello', 'invalidCode']) {
        final example = examples[name] as Map;
        socket.add(jsonEncode(example['request']));
        expect(await output.moveNext(), isTrue);
        expect(jsonDecode(output.current as String), example['response']);
      }
      socket.add(jsonEncode((examples['open'] as Map)['request']));
      expect(await output.moveNext(), isTrue);
      expect(
        tvRpcObject(output.current)['error']['code'],
        TvLanFault.pairingRequired,
      );
    },
  );

  test(
    'offline pairing is single-use, reconnectable and supports ordered clients',
    () async {
      final dispatched = <TvRemoteCommand>[];
      late final TvLanReceiver server;
      server = await TvLanReceiver.start(
        deviceId: _device,
        name: 'Fixture TV',
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        dispatch: (command) async {
          dispatched.add(command);
          if (command.launch case final launch?) {
            server.updateState('detail', gameId: launch.gameId);
          }
        },
      );
      addTearDown(server.close);
      final peer = server.peer!;
      final pin = server.newCode();
      expect(
        TvLanPairing.parse(
          TvLanPairing(
            TvLanPeer(host: '192.168.1.50', id: _device),
            pin,
          ).link(),
        )?.code,
        pin,
      );
      expect(() => TvLanPeer.manual('8.8.8.8:8765'), throwsFormatException);
      final client = await TvLanClient.open(peer, code: pin);
      addTearDown(client.close);
      // The same credential also authorizes a later socket without NAS.
      final second = await TvLanClient.open(peer);
      addTearDown(second.close);
      final opened = await client.call('tv.open', {
        'gameId': 'sample-1',
        'target': 'detail',
      });
      expect(opened, {'accepted': true, 'revision': 1});
      expect(await second.call('tv.state'), {
        'screen': 'detail',
        'revision': 1,
        'gameId': 'sample-1',
        'page': null,
      });
      expect(second.state.value?.gameId, 'sample-1');
      await second.call('tv.key', {'key': 'right'});
      expect(dispatched[0].launch?.gameId, 'sample-1');
      expect(dispatched[1].key, TvRemoteKey.right);
      SharedPreferences.setMockInitialValues({});
      await expectLater(
        TvLanClient.open(peer, code: pin),
        throwsA(
          isA<TvLanFault>().having(
            (error) => error.code,
            'code',
            TvLanFault.invalidCode,
          ),
        ),
      );
      await server.revokeAll();
      await expectLater(
        TvLanClient.open(peer),
        throwsA(
          isA<TvLanFault>().having(
            (error) => error.code,
            'code',
            TvLanFault.pairingRequired,
          ),
        ),
      );
    },
  );

  test('wrong device identity is detected before pairing', () async {
    final server = await TvLanReceiver.start(
      deviceId: _device,
      name: 'Fixture TV',
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      dispatch: (_) async {},
    );
    addTearDown(server.close);
    final wrong = TvLanPeer(
      host: server.peer!.host,
      port: server.peer!.port,
      id: 'bcdc524f-a5f7-467e-b50a-d7c4b459bfe5',
      allowLoopback: true,
    );
    await expectLater(
      TvLanClient.open(
        wrong,
        requestCode: () async {
          fail('Must verify the TV before asking for a PIN');
        },
      ),
      throwsA(
        isA<TvLanFault>().having(
          (error) => error.code,
          'code',
          TvLanFault.wrongDevice,
        ),
      ),
    );
  });
  test(
    'phone controller pairs once, sends keys and casts both targets',
    () async {
      final received = <TvRemoteCommand>[];
      var pairCount = 0;
      final server = await TvLanReceiver.start(
        deviceId: _device,
        name: 'Android TV',
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        dispatch: (command) async {
          received.add(command);
        },
      );
      addTearDown(server.close);
      server.onPaired = () => pairCount++;
      final providers = ProviderContainer();
      addTearDown(providers.dispose);
      final phone = providers.read(tvControllerProvider);
      final old = server.newCode();
      server.cancelCode();
      await expectLater(
        phone.connectLocalTv(server.peer!, code: old, active: () => true),
        throwsA(isA<TvLanFault>()),
      );
      await phone.connectLocalTv(
        server.peer!,
        code: server.newCode(),
        active: () => true,
      );
      final link = phone.tvRemote.connection!;
      expect(pairCount, 1);
      await phone.sendTvRemoteKey(link.tvId, link.remoteId, TvRemoteKey.select);
      for (final target in TvLaunchTarget.values) {
        await phone.sendTvLaunch(
          link.tvId,
          link.remoteId,
          TvLaunchRequest('cabo', target),
        );
      }
      expect(received.first.key, TvRemoteKey.select);
      expect(
        received.skip(1).map((c) => c.launch?.target),
        TvLaunchTarget.values,
      );
      await phone.disconnectTvRemote(link.tvId, link.remoteId);
      expect(phone.tvRemote.connection, isNull);
      await phone.connectLocalTv(server.peer!, active: () => true);
      expect(pairCount, 1);
      phone.accountChanged();
      expect(phone.tvRemote.connection, isNull);
    },
  );
  final chrome = Platform.environment['BOARD_TV_CHROME_TEST'];
  final probeAddress = Platform.environment['BOARD_TV_TEST_ADDRESS'];
  test(
    'Chrome LNA denied and allowed against the real native receiver',
    () async {
      final commands = <TvRemoteCommand>[];
      final server = await TvLanReceiver.start(
        deviceId: _device,
        name: 'Fixture TV',
        port: 0,
        bindAddress: InternetAddress(probeAddress!),
        origins: const {'https://127.0.0.1:18443'},
        dispatch: (command) async => commands.add(command),
      );
      addTearDown(server.close);
      final result = await Process.run('node', [
        'test/support/tv_lan_chrome_probe.mjs',
        chrome!,
        server.peer!.endpoint.toString(),
        server.newCode(),
      ]).timeout(const Duration(seconds: 35));
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(commands.map((command) => command.key), [TvRemoteKey.right]);
    },
    skip: chrome == null || probeAddress == null,
  );
}
