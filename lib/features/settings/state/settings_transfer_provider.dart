import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webdav_settings/webdav_settings.dart';

import '../../assistant/state/ai_config_provider.dart';
import '../../identity/state/account_runtime.dart';
import '../services/settings_transfer_service.dart';

/// WebDAV is optional. The production entry point installs the secure store.
final webDavSettingsControllerProvider = Provider<WebDavSettingsController?>(
  (ref) => null,
);

final settingsTransferServiceProvider = Provider((ref) {
  final account = ref.watch(
    accountStatusProvider.select((value) => value?.actions),
  );
  return SettingsTransferService(
    aiSettings: ref.read(aiConfigProvider.notifier),
    account: account,
    webDav: ref.watch(webDavSettingsControllerProvider),
  );
});
