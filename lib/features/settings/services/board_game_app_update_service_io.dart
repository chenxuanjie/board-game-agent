import 'package:app_update/installer.dart';
import 'package:app_update/android_transfer.dart' as shared;
import 'package:app_update/android_background.dart';
import 'wifi_prefetch.dart';
import 'dart:io';
import 'package:app_update/service.dart';
import 'package:app_update_webdav/app_update_webdav.dart';
import 'package:app_client/app_client.dart';
import 'package:app_client/updates.dart';
import 'package:app_core/http_client.dart';
import 'package:webdav_settings/webdav_settings.dart';
import '../../library/services/board_game_remote_layout.dart';
import 'windows_update_service_io.dart';

AppUpdateTarget? get boardGameUpdateTarget => Platform.isWindows
    ? AppUpdateTarget.windows
    : Platform.isAndroid
    ? AppUpdateTarget.android
    : null;

AppUpdateService createBoardGameUpdateService({
  required Uri Function() originProvider,
  required Future<void> Function() beforeInstall,
  required Future<void> Function() onWindowsInstallerLaunched,
}) {
  List<NativeUpdateEndpoint> connections() {
    final origin = AppJsonClient.parseOrigin('${originProvider()}');
    return [
      NativeUpdateEndpoint(
        key: origin.origin,
        source: (client) => PublicReleaseSource(
          appId: 'board_game_agent',
          origin: origin,
          client: client,
          active: () => originProvider().origin == origin.origin,
        ),
      ),
    ];
  }

  String? failure(Object error, bool downloading) => error is AppClientFailure
      ? switch (error.status) {
          404 => '尚未发布当前平台的更新',
          429 || 503 => '更新服务暂不可用，请稍后重试',
          _ => error.message,
        }
      : null;
  final config = NativeAppUpdateConfig(
    appId: 'board_game_agent',
    target: boardGameUpdateTarget ?? AppUpdateTarget.android,
    architecture: Platform.isWindows ? 'x64' : 'arm64',
    directoryName: 'board_game_agent_public_updates',
  );
  if (Platform.isWindows) {
    late final NativeAppUpdateService service;
    service = NativeAppUpdateService(
      connections: connections,
      config: config,
      clientFactory: createAppHttpClient,
      beforeInstall: beforeInstall,
      failureMessage: failure,
      installer: WindowsUpdateInstaller(
        beforeInstall: () async {},
        beforeLaunch: () async => service.assertInstallationAllowed(),
        onInstallerLaunched: onWindowsInstallerLaunched,
      ),
    );
    return service;
  }
  late final AndroidBackgroundUpdateService service;
  final inner = createNativeAndroidUpdateService(
    connections: connections,
    config: config,
    clientFactory: createAppHttpClient,
    failureMessage: failure,
    beforeInstall: () => service.beforeInstall(beforeInstall),
  );
  service = AndroidBackgroundUpdateService(
    coordinate: Platform.isAndroid,
    readyOrigin: Platform.isAndroid ? originProvider : null,
    inner: inner,
    notifications: createBackgroundTransferNotifications(),
  );
  return service;
}

/// Explicit optional backup; the default factory never falls back to DAV.
AppUpdateService createBoardGameWebDavUpdateService({
  required WebDavSettings Function() settingsProvider,
  required List<WebDavSettings> Function() settingsCandidates,
  required Future<void> Function() beforeInstall,
  required Future<void> Function() onWindowsInstallerLaunched,
}) {
  if (Platform.isWindows) {
    return createWindowsUpdateService(
      settingsProvider: settingsProvider,
      settingsCandidates: settingsCandidates,
      beforeInstall: beforeInstall,
      onInstallerLaunched: onWindowsInstallerLaunched,
    );
  }
  final notifications = createBackgroundTransferNotifications();
  late AndroidBackgroundUpdateService service;
  final inner = createWebDavAndroidUpdateService(
    settingsProvider: settingsProvider,
    settingsCandidates: settingsCandidates,
    beforeInstall: () => service.beforeInstall(beforeInstall),
    clientFactory: createAppHttpClient,
    config: const WebDavAndroidUpdateConfig(
      appId: 'board_game_agent',
      manifestPath: BoardGameRemoteLayout.updateManifestPath,
      fallbackVersion: '',
      fallbackBuild: 0,
      directoryName: 'board_game_agent_updates',
    ),
  );
  service = AndroidBackgroundUpdateService(
    inner: inner,
    notifications: notifications,
  );
  return service;
}

Future<void> downloadAndroidUpdate(
  Uri origin,
  AppUpdateInfo info,
  Future<void> cancel,
  void Function(AppUpdateProgress) progress,
) async {
  await shared.downloadAndroidUpdate(
    origin,
    info,
    cancel,
    progress,
    client: createAppHttpClient(),
    sourceFactory: releaseSource,
    appName: '桌游助手',
  );
}
