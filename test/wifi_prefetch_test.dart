import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:board_game_agent/features/settings/services/wifi_prefetch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app_update/wifi_worker');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bytes = [80, 75, 3, 4, 1, 2, 3];
  final digest = sha256.convert(bytes).toString();
  late Directory directory;
  late Map result;
  late int downloads, manifests;
  late bool corrupt, stale, allowed;
  String? range;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('wifi_test');
    downloads = manifests = 0;
    corrupt = stale = false;
    allowed = true;
    range = null;
    Uint8List? data;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'config':
          return {
            'origin': 'https://api.test',
            'appId': 'board_game_agent',
            'channel': 'stable',
            'directory': 'board_game_agent_public_updates',
            'arch': 'arm64',
            'version': '1.0',
            'installed': 1,
            'requested': 2,
          };
        case 'begin':
          return allowed;
        case 'open':
          final args = call.arguments as Map;
          final url = Uri.parse(args['url'] as String);
          final headers = <String, String>{};
          var status = 200;
          if (url.path.endsWith('/manifest')) {
            manifests++;
            data = Uint8List.fromList(
              utf8.encode(
                jsonEncode({
                  'schemaVersion': 1,
                  'appId': 'board_game_agent',
                  'channel': 'stable',
                  'versionName': '2.0.0',
                  'buildNumber': stale && manifests > 1 ? 3 : 2,
                  'minimumSupportedBuild': 0,
                  'forceUpdate': false,
                  'releaseNotes': {
                    'zh-CN': ['公开升级'],
                  },
                  'artifacts': [
                    {
                      'platform': 'android',
                      'architecture': 'arm64',
                      'path': '$digest.apk',
                      'size': bytes.length,
                      'sha256': digest,
                      'mimeType': 'application/vnd.android.package-archive',
                    },
                  ],
                }),
              ),
            );
          } else {
            downloads++;
            for (final e in (args['headers'] as Map).entries) {
              if (e.key.toString().toLowerCase() == 'range') {
                range = e.value as String;
              }
            }
            if (range != null) {
              status = 206;
              headers['content-range'] = 'bytes 3-6/7';
            }
            data = Uint8List.fromList(
              (corrupt ? [...bytes.take(6), 0] : bytes)
                  .skip(range == null ? 0 : 3)
                  .toList(),
            );
          }
          headers['content-length'] = data!.length.toString();
          return {'id': 1, 'status': status, 'headers': headers};
        case 'read':
          final chunk = data;
          data = null;
          return chunk;
        case 'done':
          result = call.arguments as Map;
      }
      return null;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });
  test('Wi-Fi resumes a partial APK and reuses a verified download', () async {
    await File(
      '${directory.path}/$digest.apk.$digest.part',
    ).writeAsBytes(bytes.take(3).toList());
    await runWifiPrefetch(directory: directory);
    expect(range, 'bytes=3-');
    expect(result['sha'], digest);
    await runWifiPrefetch(directory: directory);
    expect(result['build'], 2);
    expect(downloads, 1);
  });
  test('storage refusal does not start an APK request', () async {
    allowed = false;
    await runWifiPrefetch(directory: directory);
    expect(result, isEmpty);
    expect(downloads, 0);
  });
  test('checksum failure never publishes readiness', () async {
    corrupt = true;
    await runWifiPrefetch(directory: directory);
    expect(downloads, 1);
    expect(result, {'retry': true});
  });
  test('superseded release is not reported as ready', () async {
    stale = true;
    await runWifiPrefetch(directory: directory);
    expect(manifests, 2);
    expect(result, {'retry': true});
  });
}
