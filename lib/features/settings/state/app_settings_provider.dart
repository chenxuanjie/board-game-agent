import '../services/preferences_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/localization/app_language.dart';
import '../../../core/theme/color_scheme_option.dart';
import '../../../core/theme/palette_registry.dart';

typedef AppSettingsState = ({
  AppLanguage language,
  ColorSchemeOption colorScheme,
  bool checkForUpdates,
  bool autoDownloadAppUpdateOnWifi,
});
final initialColorSchemeProvider = Provider((ref) => defaultColorScheme);
final languageEffectsProvider = Provider<Future<void> Function(AppLanguage)>(
  (ref) => (_) async {},
);
final appSettingsProvider = NotifierProvider<AppSettings, AppSettingsState>(
  AppSettings.new,
);
final appLanguageProvider = Provider(
  (ref) => ref.watch(appSettingsProvider.select((s) => s.language)),
);
final appCopyProvider = Provider(
  (ref) => AppCopy(ref.watch(appLanguageProvider)),
);
final colorSchemeProvider = Provider(
  (ref) => ref.watch(appSettingsProvider.select((s) => s.colorScheme)),
);
final appPaletteProvider = Provider(
  (ref) => PaletteRegistry.of(ref.watch(colorSchemeProvider)),
);
final checkForUpdatesProvider = Provider(
  (ref) => ref.watch(appSettingsProvider.select((s) => s.checkForUpdates)),
);

final class AppSettings extends Notifier<AppSettingsState> {
  @override
  AppSettingsState build() {
    final coordinator = ref.read(workspaceLifecycleProvider.notifier);
    ref.onDispose(
      coordinator.registerParticipant(
        DeviceWriteParticipant('settings', drain),
      ),
    );
    return (
      language: AppLanguage.zhHans,
      colorScheme: ref.read(initialColorSchemeProvider),
      checkForUpdates: true,
      autoDownloadAppUpdateOnWifi: true,
    );
  }

  AppLanguage get language => state.language;
  ColorSchemeOption get colorScheme => state.colorScheme;
  bool get checkForUpdates => state.checkForUpdates;
  AppCopy get copy => AppCopy(language);
  PreferencesService get _prefs =>
      ref.read(initialAccountScopeProvider).preferences;
  Future<void>? _tail;
  Future<void> _enqueue(Future<void> Function() action) {
    if (ref.read(workspaceLifecycleProvider).isPreparingUpdate) {
      return Future.error(StateError('正在准备安装更新，请稍后重试'));
    }
    final next = (_tail ?? Future<void>.value()).then((_) => action());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> restore() async {
    final prefs = _prefs;
    state = (
      language: await prefs.loadLanguage(),
      colorScheme: await prefs.loadColorScheme(),
      checkForUpdates: await prefs.loadCheckForUpdates(),
      autoDownloadAppUpdateOnWifi: await prefs.loadAutoDownloadOnWifi(),
    );
  }

  Future<void> setLanguage(AppLanguage next) => _enqueue(() async {
    if (language == next) return;
    await _prefs.saveLanguage(next);
    state = (
      language: next,
      colorScheme: colorScheme,
      checkForUpdates: checkForUpdates,
      autoDownloadAppUpdateOnWifi: state.autoDownloadAppUpdateOnWifi,
    );
    await ref.read(languageEffectsProvider)(next);
  });
  Future<void> setColorScheme(ColorSchemeOption next) => _enqueue(() async {
    if (colorScheme == next) return;
    await _prefs.saveColorScheme(next);
    state = (
      language: language,
      colorScheme: next,
      checkForUpdates: checkForUpdates,
      autoDownloadAppUpdateOnWifi: state.autoDownloadAppUpdateOnWifi,
    );
  });
  Future<void> setCheckForUpdates(bool enabled) => _enqueue(() async {
    if (checkForUpdates == enabled) return;
    await _prefs.saveCheckForUpdates(enabled);
    state = (
      language: language,
      colorScheme: colorScheme,
      checkForUpdates: enabled,
      autoDownloadAppUpdateOnWifi: state.autoDownloadAppUpdateOnWifi,
    );
  });
  Future<void> setAutoDownloadOnWifi(bool value) => _enqueue(() async {
    if (state.autoDownloadAppUpdateOnWifi == value) return;
    await _prefs.saveAutoDownloadOnWifi(value);
    state = (
      language: language,
      colorScheme: colorScheme,
      checkForUpdates: checkForUpdates,
      autoDownloadAppUpdateOnWifi: value,
    );
  });
  Future<void> drain() async {
    await _tail;
  }
}
