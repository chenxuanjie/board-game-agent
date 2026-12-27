import 'dart:io';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:app_client/updates.dart';
import 'package:app_update/installer.dart';
import 'package:http/http.dart' as http;

const _worker = MethodChannel('board_game_agent/wifi_worker');

/// Each request is opened on the validated Android Network. Reading one block
/// per demand keeps the native/Dart queues bounded when storage is slow.
class WifiClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method != 'GET') throw StateError('Expected GET');
    final response = await _worker
        .invokeMapMethod<String, dynamic>('open', {
          'url': request.url.toString(),
          'headers': request.headers,
        })
        .timeout(const Duration(seconds: 30));
    final headers = Map<String, String>.from(response!['headers'] as Map);
    final id = response['id'] as int;
    Stream<List<int>> bytes() async* {
      try {
        while (true) {
          final chunk = await _worker
              .invokeMethod<Uint8List>('read', id)
              .timeout(const Duration(seconds: 30));
          if (chunk == null || chunk.isEmpty) break;
          yield chunk;
        }
      } finally {
        await _worker
            .invokeMethod<void>('close', id)
            .timeout(const Duration(seconds: 3));
      }
    }

    return http.StreamedResponse(
      bytes(),
      response['status'] as int,
      request: request,
      headers: headers,
      contentLength: int.tryParse(headers['content-length'] ?? ''),
    );
  }
}

Future<void> runWifiPrefetch({Directory? directory}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final client = WifiClient();
  final result = <String, Object>{};
  try {
    final config = (await _worker
        .invokeMapMethod<String, dynamic>('config')
        .timeout(const Duration(seconds: 5)))!;
    int previous = -1;
    final token = UpdateCancellationToken();
    final deadline = Timer(const Duration(minutes: 9), () {
      token.cancel();
      client.close();
    });
    try {
      result.addAll(
        await downloadVerifiedApk(
          client,
          config,
          directory: directory,
          cancellation: token,
          begin: (details) async =>
              await _worker
                  .invokeMethod<bool>('begin', details)
                  .timeout(const Duration(seconds: 5)) ==
              true,
          onProgress: (s) {
            if (s is! UpdateDownloading) return;
            final percent = (s.progress * 100).floor();
            if (percent == previous) return;
            previous = percent;
            unawaited(
              _worker
                  .invokeMethod<void>('progress', percent)
                  .catchError((Object _) {}),
            );
          },
        ),
      );
    } finally {
      deadline.cancel();
    }
  } catch (error) {
    debugPrint('[prefetch] ${error.runtimeType}');
    result['retry'] = true;
  } finally {
    client.close();
    await _worker
        .invokeMethod<void>('done', result)
        .timeout(const Duration(seconds: 5));
  }
}

/// The Wi-Fi job and explicit download share storage, verification and the
/// final manifest check. Neither path launches an installer.
Future<Map<String, Object>> downloadVerifiedApk(
  http.Client client,
  Map config, {
  required Future<bool> Function(Map<String, Object>) begin,
  required void Function(RemoteUpdateState) onProgress,
  Directory? directory,
  UpdateCancellationToken? cancellation,
}) async {
  RemoteUpdater? updater;
  StreamSubscription<RemoteUpdateState>? progress;
  try {
    final origin = Uri.parse(config['origin'] as String);
    final arch = config['arch'] as String;
    const app = 'board_game_agent';
    final source = PublicReleaseSource(
      appId: app,
      origin: origin,
      client: client,
    );
    updater = directory != null
        ? RemoteUpdater(source: source, downloadDirectory: directory)
        : await RemoteUpdater.create(
            source: source,
            directoryName: 'board_game_agent_public_updates',
          );
    final request = UpdateRequest(
      appId: app,
      platform: 'android',
      architecture: arch,
      channel: 'stable',
    );
    final installed = InstalledAppVersion(
      appId: app,
      platform: 'android',
      architecture: arch,
      channel: 'stable',
      versionName: config['version'] as String,
      buildNumber: config['installed'] as int,
    );
    final candidate = await updater.checkForUpdate(
      request: request,
      installedVersion: installed,
    );
    if (candidate == null) return {};
    final build = candidate.manifest.buildNumber;
    if (!candidate.artifact.path.toLowerCase().endsWith('.apk') ||
        build < (config['requested'] as int)) {
      return {};
    }
    if (!await begin({
      'build': build,
      'size': candidate.artifact.size,
      'version': candidate.manifest.versionName,
    })) {
      return {};
    }
    progress = updater.states.listen(onProgress);
    final downloaded = await updater.download(
      candidate,
      cancellationToken: cancellation,
    );
    final latest = await source.fetchManifest(request);
    final artifact = latest.artifactFor(
      platform: 'android',
      architecture: arch,
    );
    if (latest.buildNumber != build ||
        artifact?.sha256 != downloaded.sha256 ||
        artifact?.size != downloaded.size) {
      return {'retry': true};
    }
    return {
      'path': downloaded.filePath,
      'size': downloaded.size,
      'sha': downloaded.sha256,
      'build': build,
      'version': latest.versionName,
    };
  } finally {
    await progress?.cancel();
    await updater?.close();
  }
}
