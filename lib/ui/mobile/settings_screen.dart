import 'connect_tv_screen.dart';
import '../../features/television/tv_controller.dart';
import 'package:app_ai_assistant/model_access.dart';
import 'package:app_core/settings_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/localization/app_copy.dart';
import '../../core/localization/app_language.dart';
import '../../core/models/connectivity_status.dart';
import '../../core/platform/android_public_reminders.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/assistant/models/ai_api_config.dart';
import '../../features/assistant/models/ai_model_policy.dart';
import '../../features/assistant/models/assistant_mode.dart';
import '../../features/assistant/state/ai_config_provider.dart';
import '../../features/assistant/state/assistant_model_catalog.dart';
import '../../features/assistant/state/voice_provider.dart';
import '../../features/identity/state/account_runtime.dart';
import '../../features/library/state/service_connectivity_provider.dart';
import '../../features/settings/models/configuration_transfer.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../../features/settings/state/settings_transfer_provider.dart';
import '../../features/skins/state/skin_shop_provider.dart';
import '../shared/account_screen.dart';
import '../shared/library_check_actions.dart';
import '../shared/loading_action_button.dart';
import '../shared/resource_access_summary.dart';
import '../shared/resource_connection_screen.dart';
import '../shared/settings_section_focus.dart';
import '../shared/settings_transfer_screen.dart';
import '../shared/skin_shop_screen.dart';
import '../shared/theme_preview_miniature.dart';
import 'keyboard_first_back.dart';
import 'android_public_reminders_tile.dart';

class MobileSettingsScreen extends ConsumerStatefulWidget {
  const MobileSettingsScreen({
    super.key,
    required this.onOpenAbout,
    this.focusAiSettings = false,
  });

  final bool focusAiSettings;
  final VoidCallback onOpenAbout;

  @override
  ConsumerState<MobileSettingsScreen> createState() =>
      _MobileSettingsScreenState();
}

class _MobileSettingsScreenState extends ConsumerState<MobileSettingsScreen> {
  final _realtimeVoiceInfoKey = GlobalKey<TooltipState>();
  late final Future<String?> _version = _loadVersion();

  Future<String?> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      final String version = info.version.trim();
      return version.isEmpty ? null : 'v$version';
    } catch (_) {
      return null;
    }
  }

  void _importApplied() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _openAiSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _MobileAiSettingsPage(revealFocus: false),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openDataConnections() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _MobileDataConnectionsPage(onImported: _importApplied),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openSkinShop() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => SkinShopScreen()));
    if (mounted) setState(() {});
  }

  Future<void> _pickLanguage(BuildContext kitContext) async {
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final AppLanguage? picked = await showSettingsPickerSheet<AppLanguage>(
      context: kitContext,
      title: copy.languageTitle,
      selectedValue: ref.read(appLanguageProvider),
      options: <SettingsPickerOption<AppLanguage>>[
        for (final AppLanguage language in AppLanguage.values)
          SettingsPickerOption<AppLanguage>(
            value: language,
            label: language.label,
          ),
      ],
    );
    if (picked != null && picked != ref.read(appLanguageProvider)) {
      await ref.read(appSettingsProvider.notifier).setLanguage(picked);
    }
  }

  Future<void> _toggleVoiceReply(bool value) async {
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    try {
      await ref.read(voiceControllerProvider).setVoiceReplyEnabled(value);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              copy.localized(
                '设置未保存，请重试',
                'Could not save the setting. Try again.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _toggleRealtimeVoice(bool value) async {
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    try {
      await ref
          .read(voiceControllerProvider)
          .setAssistantMode(
            value
                ? AssistantMode.realtimeVoice
                : AssistantMode.textAndDictation,
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              copy.localized(
                '设置未保存，请重试',
                'Could not save the setting. Try again.',
              ),
            ),
          ),
        );
      }
    }
  }

  (String label, SettingsStatusTone tone) _aiBadgeInfo(AppCopy copy) {
    final AiApiConfig config = ref.read(aiConfigProvider.notifier).aiApiConfig;
    final bool hasKey =
        config.accountService || config.apiKey.trim().isNotEmpty;
    if (!hasKey) {
      return (copy.localized('未配置', 'Not set'), SettingsStatusTone.neutral);
    }
    return switch (ref
        .read(aiConfigProvider.notifier)
        .aiConnectivityStatus
        .state) {
      ConnectivityState.success => (
        copy.localized('已连通', 'Ready'),
        SettingsStatusTone.success,
      ),
      ConnectivityState.loading => (
        copy.localized('检测中', 'Checking'),
        SettingsStatusTone.info,
      ),
      ConnectivityState.warning => (
        copy.localized('待选模型', 'Select model'),
        SettingsStatusTone.warning,
      ),
      ConnectivityState.failure => (
        copy.localized('异常', 'Failed'),
        SettingsStatusTone.error,
      ),
      ConnectivityState.unknown => (
        copy.localized('已配置', 'Configured'),
        SettingsStatusTone.neutral,
      ),
    };
  }

  String _aiSummary(AppCopy copy) {
    final AiApiConfig config = ref.read(aiConfigProvider.notifier).aiApiConfig;
    final String provider = switch (config.providerPreset) {
      AiProviderPreset.loomex => copy.aiProviderPresetName(
        AiProviderPreset.loomex,
      ),
      AiProviderPreset.openAi => copy.aiProviderPresetName(
        AiProviderPreset.openAi,
      ),
      AiProviderPreset.deepSeek => copy.aiProviderPresetName(
        AiProviderPreset.deepSeek,
      ),
      AiProviderPreset.custom =>
        config.name.trim().isNotEmpty
            ? config.name.trim()
            : copy.aiProviderPresetName(AiProviderPreset.custom),
    };
    final String model = config.model.trim();
    if (model.isEmpty) return provider;
    return '$provider · $model';
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStatusProvider);
    ref.watch(aiConfigProvider);
    ref.watch(appLanguageProvider);
    ref.watch(colorSchemeProvider);
    ref.watch(serviceConnectivityProvider);
    ref.watch(skinShopProvider);
    ref.watch(voiceControllerProvider);

    final transfer = ref.watch(settingsTransferServiceProvider);
    if (widget.focusAiSettings) {
      return _MobileAiSettingsPage(revealFocus: true);
    }

    return Consumer(
      builder: (context, ref, _) {
        ref.watch(appSettingsProvider);
        ref.watch(skinShopProvider);
        ref.watch(aiConfigProvider.select((s) => s.config));
        ref.watch(aiConnectivityProvider);

        final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
        final AppPalette palette = AppPalette.of(context);
        final SettingsKitStyle kitStyle = _mobileSettingsKitStyle(context);
        final AccountRuntime? account = ref
            .read(accountStatusProvider)
            ?.actions;
        final (String aiBadgeLabel, SettingsStatusTone aiBadgeTone) =
            _aiBadgeInfo(copy);
        final ConnectivityState accessState = ref
            .read(serviceConnectivityProvider.notifier)
            .assetConnectivityStatus
            .state;
        final SettingsStatusTone accessTone = switch (accessState) {
          ConnectivityState.success => SettingsStatusTone.success,
          ConnectivityState.loading => SettingsStatusTone.info,
          ConnectivityState.warning => SettingsStatusTone.warning,
          ConnectivityState.failure => SettingsStatusTone.error,
          ConnectivityState.unknown => SettingsStatusTone.neutral,
        };

        return SettingsKitScope(
          style: kitStyle,
          child: Builder(
            builder: (BuildContext kitContext) {
              return SettingsMobileScaffold(
                scaffoldKey: const ValueKey<String>('mobile-settings-screen'),
                scrollKey: const ValueKey<String>('mobile-settings-scroll'),
                title: copy.localized('设置', 'Settings'),
                backgroundColor: palette.pageBackground,
                headerTrailing: SettingsTransferMenu(
                  service: transfer,
                  scope: ConfigurationScope.all,
                  onApplied: _importApplied,
                  enabled: !transfer.isBusy,
                  child: SettingsHeaderActionButton(
                    icon: Icons.import_export_rounded,
                    label: copy.localized('导入 / 导出', 'Import / Export'),
                    enabled: !transfer.isBusy,
                  ),
                ),
                children: <Widget>[
                  if (account != null) ...<Widget>[
                    _buildAccountHero(kitContext, account, copy, kitStyle),
                    const SizedBox(height: 6),
                  ],
                  SettingsSectionLabel(
                    copy.colorSchemeTitle,
                    topSpacing: account != null ? 12 : 4,
                  ),
                  Row(
                    key: const ValueKey<String>('mobile-settings-theme-card'),
                    children: <Widget>[
                      for (int index = 0; index < 2; index++) ...<Widget>[
                        if (index > 0) const SizedBox(width: 10),
                        Expanded(
                          child: Builder(
                            builder: (BuildContext _) {
                              final ColorSchemeOption scheme =
                                  const <ColorSchemeOption>[
                                    ColorSchemeOption.warmwoodStudy,
                                    ColorSchemeOption.spatialCinema,
                                  ][index];
                              return SettingsThemeOptionCard(
                                key: ValueKey<String>(
                                  'mobile-settings-theme-${scheme.code}',
                                ),
                                preview: ThemePreviewMiniature(scheme: scheme),
                                selected:
                                    ref.read(colorSchemeProvider) == scheme,
                                title: copy.colorSchemeName(scheme),
                                activeLabel: copy.localized('使用中', 'Active'),
                                onTap: () => ref
                                    .read(appSettingsProvider.notifier)
                                    .setColorScheme(scheme),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                  SettingsSectionLabel(
                    copy.localized('AI 与资料', 'AI & Library'),
                  ),
                  SettingsGroupCard(
                    key: const ValueKey<String>(
                      'mobile-settings-public-library',
                    ),
                    children: <Widget>[
                      SettingsNavRow(
                        title: copy.localized('连接电视', 'Connect TV'),
                        subtitle: copy.localized(
                          '扫码配对、遥控和投送桌游',
                          'Pair, control and cast games',
                        ),
                        onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => ConnectTvScreen(
                              account: ref.read(tvControllerProvider),
                            ),
                          ),
                        ),
                      ),
                      SettingsNavRow(
                        key: const ValueKey<String>('mobile-settings-ai'),
                        title: copy.aiApiTitle,
                        subtitle: _aiSummary(copy),
                        trailingBadge: SettingsStatusBadge(
                          label: aiBadgeLabel,
                          tone: aiBadgeTone,
                          compact: true,
                        ),
                        onTap: _openAiSettings,
                      ),
                      SettingsNavRow(
                        key: const ValueKey<String>(
                          'mobile-settings-data-sources',
                        ),
                        title: copy.localized(
                          '资料源与连接',
                          'Sources & connections',
                        ),
                        trailingBadge: SettingsStatusBadge(
                          label: ResourceAccessSummary.statusLabel(
                            ref,
                            accessState,
                          ),
                          tone: accessTone,
                          compact: true,
                        ),
                        onTap: _openDataConnections,
                      ),
                      SettingsNavRow(
                        title: copy.localized('桌游库检查', 'Library checks'),
                        showChevron: false,
                        trailing: LibraryCheckActions(
                          style: _compactMobileActionStyle(
                            kitContext,
                            kitStyle,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SettingsSectionLabel(
                    copy.localized('偏好与系统', 'Preferences & System'),
                  ),
                  SettingsGroupCard(
                    children: <Widget>[
                      SettingsNavRow(
                        key: const ValueKey<String>(
                          'mobile-settings-skin-shop',
                        ),
                        title: copy.localized('皮肤商店', 'Skin Shop'),
                        trailingBadge: SettingsStatusBadge(
                          label:
                              ref
                                  .read(skinShopProvider.notifier)
                                  .hasActiveSeasonalFreeSkin()
                              ? copy.localized('限时免费', 'Limited free')
                              : ref
                                    .read(skinShopProvider.notifier)
                                    .canClaimFreeSkin
                              ? copy.localized('首款免费', 'Free pick')
                              : copy.localized(
                                  '${ref.read(skinShopProvider.notifier).skinCoins} 金币',
                                  '${ref.read(skinShopProvider.notifier).skinCoins} coins',
                                ),
                          tone:
                              ref
                                      .read(skinShopProvider.notifier)
                                      .hasActiveSeasonalFreeSkin() ||
                                  ref
                                      .read(skinShopProvider.notifier)
                                      .canClaimFreeSkin
                              ? SettingsStatusTone.success
                              : SettingsStatusTone.warning,
                          compact: true,
                        ),
                        onTap: _openSkinShop,
                      ),
                      SettingsNavRow(
                        key: const ValueKey<String>('mobile-settings-language'),
                        title: copy.languageTitle,
                        valueText: ref.read(appLanguageProvider).label,
                        onTap: () => _pickLanguage(kitContext),
                      ),
                      SettingsCompactSwitchRow(
                        key: const ValueKey<String>(
                          'mobile-settings-voice-output',
                        ),
                        title: copy.voiceReplySwitchLabel,
                        subtitle:
                            ref
                                .read(voiceControllerProvider)
                                .voiceReplyAvailable
                            ? null
                            : copy.localized(
                                '当前设备暂不支持',
                                'Unavailable on this device',
                              ),
                        value: ref
                            .read(voiceControllerProvider)
                            .voiceReplyEnabled,
                        onChanged:
                            ref
                                .read(voiceControllerProvider)
                                .voiceReplyAvailable
                            ? _toggleVoiceReply
                            : null,
                      ),
                      _buildRealtimeVoiceRow(copy, kitStyle),
                      if (!kIsWeb)
                        SettingsCompactSwitchRow(
                          key: const ValueKey<String>(
                            'mobile-settings-startup-update-check',
                          ),
                          title: copy.checkForUpdatesTitle,
                          value: ref
                              .read(appSettingsProvider.notifier)
                              .checkForUpdates,
                          onChanged: ref
                              .read(appSettingsProvider.notifier)
                              .setCheckForUpdates,
                        ),
                      if (AndroidPublicReminders.supported)
                        SettingsCompactSwitchRow(
                          key: const ValueKey('mobile-settings-wifi-prefetch'),
                          title: copy.localized(
                            'Wi-Fi 下自动下载更新',
                            'Auto-download updates on Wi-Fi',
                          ),
                          value: ref.watch(
                            appSettingsProvider.select(
                              (s) => s.autoDownloadAppUpdateOnWifi,
                            ),
                          ),
                          onChanged: ref
                              .read(appSettingsProvider.notifier)
                              .setAutoDownloadOnWifi,
                        ),
                      if (AndroidPublicReminders.supported)
                        AndroidPublicRemindersTile(
                          checkUpdates: ref
                              .read(appSettingsProvider.notifier)
                              .checkForUpdates,
                          isChinese: copy.isChinese,
                          compact: true,
                        ),
                      FutureBuilder<String?>(
                        future: _version,
                        builder:
                            (
                              BuildContext context,
                              AsyncSnapshot<String?> snapshot,
                            ) => SettingsNavRow(
                              key: const ValueKey<String>(
                                'mobile-settings-about',
                              ),
                              title: copy.localized(
                                '关于桌游助手',
                                'About Board Game Helper',
                              ),
                              valueText: snapshot.data,
                              onTap: widget.onOpenAbout,
                            ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildRealtimeVoiceRow(AppCopy copy, SettingsKitStyle style) {
    const rowKey = ValueKey<String>('mobile-settings-realtime-voice');
    final selected =
        ref.read(voiceControllerProvider).assistantMode ==
        AssistantMode.realtimeVoice;
    if (ref.read(voiceControllerProvider).realtimeVoiceAvailable) {
      return SettingsCompactSwitchRow(
        key: rowKey,
        title: copy.assistantRealtimeModeLabel,
        value: selected,
        onChanged: _toggleRealtimeVoice,
      );
    }

    return SettingsNavRow(
      key: rowKey,
      title: copy.assistantRealtimeModeLabel,
      showChevron: false,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            key: _realtimeVoiceInfoKey,
            message: copy.assistantRealtimeModeHint,
            triggerMode: TooltipTriggerMode.manual,
            child: IconButton(
              onPressed: () =>
                  _realtimeVoiceInfoKey.currentState?.ensureTooltipVisible(),
              icon: const Icon(Icons.info_outline_rounded, size: 20),
              color: style.secondaryTextColor,
              style: IconButton.styleFrom(minimumSize: const Size.square(48)),
            ),
          ),
          Transform.scale(
            scale: 0.84,
            alignment: Alignment.centerRight,
            child: Switch(value: selected, onChanged: null),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountHero(
    BuildContext context,
    AccountRuntime account,
    AppCopy copy,
    SettingsKitStyle style,
  ) {
    final bool signedIn = account.isSignedIn;
    final String initial = signedIn && account.displayName.trim().isNotEmpty
        ? account.displayName.trim().characters.first.toUpperCase()
        : '';
    final Widget avatar = Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: signedIn ? null : style.softSurfaceColor,
        gradient: signedIn
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  style.accentColor,
                  Color.lerp(style.accentColor, const Color(0xFFFFB067), 0.35)!,
                ],
              )
            : null,
        borderRadius: BorderRadius.circular(13),
        border: signedIn ? null : Border.all(color: style.borderColor),
      ),
      child: signedIn && initial.isNotEmpty
          ? Text(
              initial,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: style.onAccentColor,
              ),
            )
          : Icon(
              Icons.person_outline_rounded,
              size: 22,
              color: style.secondaryTextColor,
            ),
    );

    final String title = signedIn
        ? account.displayName
        : (account.supportsSignIn
              ? copy.localized('登录账户', 'Sign in')
              : copy.localized('访客', 'Guest'));
    final String? subtitle = signedIn
        ? null
        : (account.supportsSignIn
              ? copy.localized('同步偏好与托管服务', 'Sync preferences & services')
              : copy.localized('网页版暂不支持登录', 'Web sign-in unavailable'));
    final String? statusLabel = signedIn
        ? (account.isOffline
              ? copy.localized('离线', 'Offline')
              : copy.localized('已登录', 'Signed in'))
        : null;
    final SettingsStatusTone statusTone = account.isOffline
        ? SettingsStatusTone.warning
        : SettingsStatusTone.success;
    final String? actionLabel = signedIn
        ? copy.localized('管理', 'Manage')
        : (account.supportsSignIn ? copy.localized('立即登录', 'Sign in') : null);

    return SettingsAccountHeroCard(
      key: const ValueKey<String>('account-settings-entry'),
      signedIn: signedIn,
      leading: avatar,
      title: title,
      subtitle: subtitle,
      statusLabel: statusLabel,
      statusTone: statusTone,
      actionLabel: actionLabel,
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const AccountScreen()),
      ),
    );
  }
}

class _MobileAiSettingsPage extends ConsumerStatefulWidget {
  const _MobileAiSettingsPage({required this.revealFocus});

  final bool revealFocus;

  @override
  ConsumerState<_MobileAiSettingsPage> createState() =>
      _MobileAiSettingsPageState();
}

class _MobileAiSettingsPageState extends ConsumerState<_MobileAiSettingsPage> {
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late final TextEditingController _keyController;
  late _AiPresetOption _selectedPreset;
  String? _selectedModel;
  AiReasoningEffort _selectedReasoningEffort = AiReasoningEffort.automatic;
  AiResponseSpeed _selectedResponseSpeed = AiResponseSpeed.standard;
  bool _showApiKey = false;
  bool _isTesting = false;
  String? _lastTestMessage;
  bool? _lastTestSucceeded;

  @override
  void initState() {
    super.initState();
    final AiApiConfig config = ref.read(aiConfigProvider.notifier).aiApiConfig;
    final List<_AiPresetOption> options = _presetOptions();
    _selectedPreset = _presetForConfig(options, config);
    _nameController = TextEditingController(
      text:
          config.providerPreset == AiProviderPreset.custom &&
              !AiApiConfig.isBuiltInProviderName(config.name)
          ? config.name
          : '',
    );
    _urlController = TextEditingController(text: config.baseUrl);
    _keyController = TextEditingController(text: config.apiKey);
    _selectedModel = config.model.trim().isEmpty ? null : config.model.trim();
    _selectedReasoningEffort = config.reasoningEffort;
    _selectedResponseSpeed = config.responseSpeed;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _testAndSaveConfig() async {
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    if (_selectedPreset.isCustom) {
      final String providerName = _nameController.text.trim();
      if (providerName.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(copy.aiApiProviderNameRequired)));
        return;
      }
      if (AiApiConfig.isBuiltInProviderName(providerName)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(copy.aiApiProviderNameReserved)));
        return;
      }
    }
    if (_isTesting) return;

    final AiApiConfig draft = _draftConfig();
    setState(() {
      _isTesting = true;
      _lastTestMessage = null;
      _lastTestSucceeded = null;
    });

    List<AiModel>? models;
    Object? modelError;
    try {
      if (draft.isConfigured) {
        models = await _refreshModels(draft);
      } else {
        ref.read(aiConfigProvider.notifier).invalidateAiModels();
      }
    } catch (error) {
      modelError = error;
    }

    final AiApiConfig next = _draftConfig();
    try {
      await ref.read(aiConfigProvider.notifier).saveAiApiConfig(next);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _lastTestMessage = '$error';
        _lastTestSucceeded = false;
        _isTesting = false;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$error')));
      return;
    }
    if (!mounted) return;

    final List<_AiPresetOption> options = _presetOptions();
    final AiApiConfig persisted = ref
        .read(aiConfigProvider.notifier)
        .aiApiConfig;
    final _AiPresetOption savedPreset = _presetForConfig(options, persisted);
    final String resultMessage;
    final bool succeeded;
    if (models != null && models.isNotEmpty) {
      resultMessage = copy.aiApiModelsSaved(models.length);
      succeeded = true;
    } else if (models != null) {
      resultMessage = copy.aiApiModelsEmpty;
      succeeded = false;
    } else if (modelError != null) {
      final String detail =
          ref.read(aiConfigProvider.notifier).aiModelLoadState ==
              AiModelLoadState.empty
          ? copy.aiApiModelsEmpty
          : ref.read(aiConfigProvider.notifier).aiModelLoadError ??
                '$modelError';
      resultMessage = copy.aiApiSavedWithModelFailure(detail);
      succeeded = false;
    } else {
      resultMessage = copy.aiApiSavedWithoutModelDiscovery;
      succeeded = false;
    }
    setState(() {
      _selectedPreset = savedPreset;
      _selectedModel = persisted.model.trim().isEmpty
          ? null
          : persisted.model.trim();
      _selectedReasoningEffort = persisted.reasoningEffort;
      _selectedResponseSpeed = persisted.responseSpeed;
      _lastTestMessage = resultMessage;
      _lastTestSucceeded = succeeded;
      _isTesting = false;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(resultMessage)));
  }

  Future<void> _resetDefault() async {
    final _AiPresetOption defaultPreset = _presetOptions().firstWhere(
      (_AiPresetOption option) =>
          option.id ==
          (ref.read(aiConfigProvider.notifier).accountAiAvailable
              ? 'builtin:loomex'
              : 'builtin:openai'),
    );
    _applyPreset(defaultPreset);
    final AiApiConfig next = _draftConfig();
    await ref.read(aiConfigProvider.notifier).saveAiApiConfig(next);
    if (!mounted) return;
    setState(() {
      _lastTestMessage = null;
      _lastTestSucceeded = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ref.read(appSettingsProvider.notifier).copy.aiApiSaved),
      ),
    );
  }

  AiApiConfig _draftConfig() {
    final AiApiConfig current = ref.read(aiConfigProvider.notifier).aiApiConfig;
    return current.copyWith(
      accountService: _selectedPreset.config.accountService,
      accountContext: _selectedPreset.config.accountService
          ? current.accountContext
          : '',
      name: _selectedPreset.isCustom
          ? _nameController.text.trim()
          : _selectedPreset.config.name,
      baseUrl: _selectedPreset.config.accountService
          ? ''
          : _urlController.text.trim(),
      apiKey: _selectedPreset.config.accountService
          ? ''
          : _keyController.text.trim(),
      model: _selectedModel ?? '',
      reasoningEffort: _selectedReasoningEffort,
      responseSpeed: _selectedResponseSpeed,
    );
  }

  void _applyPreset(_AiPresetOption? preset) {
    if (preset == null) return;
    final AiApiConfig config = preset.config;
    setState(() {
      _selectedPreset = preset;
      _nameController.text = preset.isNewCustom
          ? ''
          : (preset.isCustom ? config.name : '');
      _urlController.text = preset.isNewCustom ? '' : config.baseUrl;
      _keyController.text = preset.isNewCustom ? '' : config.apiKey;
      _selectedModel = preset.isNewCustom || config.model.trim().isEmpty
          ? null
          : config.model.trim();
      _selectedReasoningEffort = config.reasoningEffort;
      _selectedResponseSpeed = config.responseSpeed;
      _lastTestMessage = null;
      _lastTestSucceeded = null;
    });
    ref.read(aiConfigProvider.notifier).invalidateAiModels();
  }

  List<_AiPresetOption> _presetOptions() {
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    return <_AiPresetOption>[
      _AiPresetOption(
        id: 'builtin:loomex',
        label: copy.aiProviderPresetName(AiProviderPreset.loomex),
        config: ref.read(aiConfigProvider.notifier).accountServiceConfig,
      ),
      _AiPresetOption(
        id: 'builtin:openai',
        label: copy.aiProviderPresetName(AiProviderPreset.openAi),
        config:
            ref
                .read(aiConfigProvider.notifier)
                .customAiPresets
                .where(
                  (AiApiConfig item) =>
                      item.providerPreset == AiProviderPreset.openAi,
                )
                .firstOrNull ??
            AiApiConfig.defaultOpenAi,
      ),
      _AiPresetOption(
        id: 'builtin:deepseek',
        label: copy.aiProviderPresetName(AiProviderPreset.deepSeek),
        config:
            ref
                .read(aiConfigProvider.notifier)
                .customAiPresets
                .where(
                  (AiApiConfig item) =>
                      item.providerPreset == AiProviderPreset.deepSeek,
                )
                .firstOrNull ??
            AiApiConfig.defaultDeepSeek,
      ),
      ...ref
          .read(aiConfigProvider.notifier)
          .customAiPresets
          .where(
            (AiApiConfig config) =>
                !AiApiConfig.isBuiltInProviderName(config.name),
          )
          .map(
            (AiApiConfig config) => _AiPresetOption(
              id: 'custom:${config.normalizedName}',
              label: config.name,
              config: config,
            ),
          ),
      _AiPresetOption(
        id: 'custom:new',
        label: copy.aiProviderPresetName(AiProviderPreset.custom),
        config: AiApiConfig.defaultCustom,
        isNewCustom: true,
      ),
    ];
  }

  _AiPresetOption _presetForConfig(
    List<_AiPresetOption> options,
    AiApiConfig config,
  ) {
    final String id = switch (config.providerPreset) {
      AiProviderPreset.loomex => 'builtin:loomex',
      AiProviderPreset.openAi => 'builtin:openai',
      AiProviderPreset.deepSeek => 'builtin:deepseek',
      AiProviderPreset.custom =>
        config.normalizedName.isEmpty ||
                AiApiConfig.isBuiltInProviderName(config.name)
            ? 'custom:new'
            : 'custom:${config.normalizedName}',
    };
    return _presetForId(options, id);
  }

  _AiPresetOption _presetForId(List<_AiPresetOption> options, String id) {
    return options.firstWhere(
      (_AiPresetOption option) => option.id == id,
      orElse: () => options.last,
    );
  }

  void _handleAiFieldChanged(String _) {
    setState(() {
      if (_selectedModel != null) {
        _selectedModel = null;
        _selectedReasoningEffort = AiReasoningEffort.automatic;
      }
      _lastTestMessage = null;
      _lastTestSucceeded = null;
    });
    ref.read(aiConfigProvider.notifier).invalidateAiModels();
  }

  bool _isCrossOriginWebUrl(String value) {
    if (!kIsWeb) return false;
    final Uri? endpoint = Uri.tryParse(value.trim());
    if (endpoint == null || !endpoint.hasScheme || endpoint.host.isEmpty) {
      return false;
    }
    final Uri page = Uri.base;
    return endpoint.scheme != page.scheme ||
        endpoint.host != page.host ||
        endpoint.port != page.port;
  }

  Future<List<AiModel>> _refreshModels(AiApiConfig config) async {
    final List<AiModel> models = await ref
        .read(aiConfigProvider.notifier)
        .refreshAiModels(config: config.copyWith(model: ''));
    if (!mounted) return models;
    setState(() {});
    return models;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(aiConfigProvider);

    ref.listen<AiApiConfig>(aiConfigProvider.select((s) => s.config), (
      previous,
      next,
    ) {
      if (!mounted || _isTesting) return;
      if (_selectedPreset.id == 'builtin:loomex' && next.accountService) {
        final prevModel = previous?.model.trim();
        final draftMatchesPrev =
            (_selectedModel ?? '') == (prevModel ?? '') &&
            (previous == null ||
                (_selectedReasoningEffort == previous.reasoningEffort &&
                    _selectedResponseSpeed == previous.responseSpeed));
        final nextModel = next.model.trim().isEmpty ? null : next.model.trim();
        if (draftMatchesPrev &&
            (_selectedModel != nextModel ||
                _selectedReasoningEffort != next.reasoningEffort ||
                _selectedResponseSpeed != next.responseSpeed)) {
          setState(() {
            _selectedModel = nextModel;
            _selectedReasoningEffort = next.reasoningEffort;
            _selectedResponseSpeed = next.responseSpeed;
          });
        }
      }
    });
    final AppCopy copy = ref.watch(appCopyProvider);
    final AppPalette palette = AppPalette.of(context);
    final SettingsKitStyle style = _mobileSettingsKitStyle(context);
    final List<_AiPresetOption> presetOptions = _presetOptions();
    final _AiPresetOption selectedPreset = _presetForId(
      presetOptions,
      _selectedPreset.id,
    );
    final bool managed = selectedPreset.config.accountService;
    final List<AiReasoningEffort> supportedReasoning =
        AiModelPolicy.reasoningEfforts(_selectedModel ?? '') ??
        const <AiReasoningEffort>[AiReasoningEffort.automatic];
    final List<AiReasoningEffort> visibleReasoning =
        AiModelPolicy.selectableReasoningEfforts(_selectedModel ?? '') ??
        const <AiReasoningEffort>[];
    final List<AiModel> models = ref
        .read(aiConfigProvider.notifier)
        .availableAiModels;
    final List<String> modelIds = models
        .map((AiModel m) => m.id)
        .toList(growable: false);
    final Map<String, String> modelLabels = <String, String>{
      for (final AiModel model in models) model.id: model.label,
    };
    final String modelHint = switch (ref
        .read(aiConfigProvider.notifier)
        .aiModelLoadState) {
      AiModelLoadState.loading => copy.aiApiModelsLoading,
      AiModelLoadState.failure => copy.aiApiModelsFailed,
      AiModelLoadState.empty => copy.aiApiModelsEmpty,
      _ => copy.aiApiModelSelectHint,
    };
    final bool isFast = _selectedResponseSpeed == AiResponseSpeed.fast;

    final (String badgeText, SettingsStatusTone badgeTone) = _isTesting
        ? (copy.localized('正在保存并检测…', 'Checking…'), SettingsStatusTone.info)
        : _lastTestMessage != null
        ? (
            _lastTestMessage!,
            (_lastTestSucceeded ?? false)
                ? SettingsStatusTone.success
                : SettingsStatusTone.error,
          )
        : !managed && _keyController.text.trim().isEmpty
        ? (
            copy.localized('未配置 · 填写密钥后保存并检测', 'Add API key then save'),
            SettingsStatusTone.neutral,
          )
        : switch (ref
              .read(aiConfigProvider.notifier)
              .aiConnectivityStatus
              .state) {
            ConnectivityState.success => (
              ref
                      .read(aiConfigProvider.notifier)
                      .aiConnectivityStatus
                      .message
                      .isNotEmpty
                  ? ref
                        .read(aiConfigProvider.notifier)
                        .aiConnectivityStatus
                        .message
                  : copy.localized('连接正常', 'Connection ready'),
              SettingsStatusTone.success,
            ),
            ConnectivityState.loading => (
              ref.read(aiConfigProvider.notifier).aiConnectivityStatus.message,
              SettingsStatusTone.info,
            ),
            ConnectivityState.warning => (
              ref.read(aiConfigProvider.notifier).aiConnectivityStatus.message,
              SettingsStatusTone.warning,
            ),
            ConnectivityState.failure => (
              ref.read(aiConfigProvider.notifier).aiConnectivityStatus.message,
              SettingsStatusTone.error,
            ),
            ConnectivityState.unknown => (
              copy.localized('尚未检测', 'Not checked'),
              SettingsStatusTone.neutral,
            ),
          };

    final String? modelHelper =
        _selectedModel != null && !AiModelPolicy.allowsModel(_selectedModel!)
        ? copy.aiApiModelNotAllowed
        : ref.read(aiConfigProvider.notifier).aiModelLoadState ==
              AiModelLoadState.empty
        ? copy.aiApiModelsEmpty
        : ref.read(aiConfigProvider.notifier).aiModelLoadState ==
              AiModelLoadState.failure
        ? '${copy.aiApiModelsFailed}: ${ref.read(aiConfigProvider.notifier).aiModelLoadError ?? ''}'
        : null;
    final SettingsStatusTone modelHelperTone =
        ref.read(aiConfigProvider.notifier).aiModelLoadState ==
            AiModelLoadState.failure
        ? SettingsStatusTone.error
        : SettingsStatusTone.warning;

    final bool showCorsNotice =
        _lastTestSucceeded == false &&
        _lastTestMessage != null &&
        RegExp(
          r'cors|cross.origin|跨域|failed to fetch|xmlhttprequest',
          caseSensitive: false,
        ).hasMatch(_lastTestMessage!) &&
        _isCrossOriginWebUrl(_urlController.text);

    final page = SettingsKitScope(
      style: style,
      child: SettingsSubPageScaffold(
        scaffoldKey: const ValueKey<String>('mobile-settings-ai-page'),
        title: copy.aiApiTitle,
        backgroundColor: palette.pageBackground,
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('mobile-settings-ai-reset'),
            onPressed: _isTesting ? null : _resetDefault,
            style: style.textButtonStyle(context),
            child: Text(copy.aiApiReset),
          ),
          const SizedBox(width: 4),
        ],
        stickyFooter: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Align(
              alignment: Alignment.centerLeft,
              child: SettingsStatusBadge(
                label: badgeText,
                tone: badgeTone,
                liveRegion: true,
              ),
            ),
            const SizedBox(height: 10),
            LoadingActionButton(
              key: const ValueKey<String>('mobile-settings-ai-save-check'),
              onPressed: _isTesting ? null : _testAndSaveConfig,
              loading: _isTesting,
              succeeded: _lastTestSucceeded,
              label: copy.aiApiSave,
              loadingLabel: copy.localized('正在检查', 'Checking'),
              doneLabel: copy.localized('完成', 'Done'),
              background: style.accentColor,
              foreground: style.onAccentColor,
              successBackground: palette.success,
              successForeground: palette.onSuccess,
              borderRadius: style.px(style.controlRadius),
              minHeight: style.px(42),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            ),
          ],
        ),
        children: <Widget>[
          SettingsSectionLabel(
            copy.localized('连接与模型', 'Connection & Model'),
            topSpacing: 6,
          ),
          SettingsSectionFocus(
            reveal: widget.revealFocus,
            child: SettingsGroupCard(
              children: <Widget>[
                SettingsFormFieldRow(
                  label: copy.aiApiPresetLabel,
                  child: SettingsDropdownField<_AiPresetOption>(
                    fieldKey: const ValueKey<String>(
                      'mobile-settings-ai-provider',
                    ),
                    formFieldKey: ValueKey<String>(
                      'mobile-provider-${selectedPreset.id}',
                    ),
                    value: selectedPreset,
                    items: presetOptions,
                    labelOf: (_AiPresetOption option) => option.label,
                    enabled: !_isTesting,
                    onChanged: _applyPreset,
                  ),
                ),
                SettingsAnimatedReveal(
                  visible: selectedPreset.isCustom,
                  child: SettingsFormFieldRow(
                    label: copy.aiApiProviderNameLabel,
                    child: SettingsTextField(
                      fieldKey: const ValueKey<String>(
                        'mobile-settings-ai-custom-provider',
                      ),
                      controller: _nameController,
                      enabled: !_isTesting,
                      hintText: copy.localized(
                        '自定义供应商名称',
                        'Custom provider name',
                      ),
                    ),
                  ),
                ),
                SettingsAnimatedReveal(
                  visible: !managed,
                  child: SettingsFormFieldRow(
                    label: copy.aiApiUrlLabel,
                    child: SettingsTextField(
                      fieldKey: const ValueKey<String>(
                        'mobile-settings-ai-base-url',
                      ),
                      controller: _urlController,
                      enabled: !_isTesting && selectedPreset.isCustom,
                      monospace: true,
                      onChanged: _handleAiFieldChanged,
                    ),
                  ),
                ),
                SettingsAnimatedReveal(
                  visible: !managed,
                  child: SettingsFormFieldRow(
                    label: copy.aiApiKeyLabel,
                    child: SettingsTextField(
                      fieldKey: const ValueKey<String>(
                        'mobile-settings-ai-api-key',
                      ),
                      controller: _keyController,
                      enabled: !_isTesting,
                      obscureText: !_showApiKey,
                      onChanged: _handleAiFieldChanged,
                      trailing: IconButton(
                        tooltip: _showApiKey
                            ? copy.localized('隐藏 API Key', 'Hide API Key')
                            : copy.localized('显示 API Key', 'Show API Key'),
                        onPressed: _isTesting
                            ? null
                            : () => setState(() => _showApiKey = !_showApiKey),
                        icon: AnimatedSwitcher(
                          duration: style.duration(context),
                          switchInCurve: style.animationCurve,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: ScaleTransition(
                                  scale: Tween<double>(
                                    begin: 0.82,
                                    end: 1.0,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                          child: Icon(
                            _showApiKey
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            key: ValueKey<bool>(_showApiKey),
                            size: 18,
                            color: style.secondaryTextColor,
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ),
                ),
                SettingsFormFieldRow(
                  label: copy.aiApiModelLabel,
                  helperText: modelHelper,
                  helperTone: modelHelperTone,
                  child: SettingsDropdownField<String>(
                    fieldKey: const ValueKey<String>(
                      'mobile-settings-ai-model',
                    ),
                    formFieldKey: ValueKey<String>(
                      'mobile-model-${ref.read(aiConfigProvider.notifier).aiModelLoadState.name}-$_selectedModel-${models.length}',
                    ),
                    value:
                        _selectedModel != null &&
                            modelIds.contains(_selectedModel)
                        ? _selectedModel
                        : null,
                    items: modelIds,
                    labelOf: (String id) => modelLabels[id] ?? id,
                    enabled: !_isTesting,
                    hintText: modelHint,
                    loading:
                        ref.read(aiConfigProvider.notifier).aiModelLoadState ==
                        AiModelLoadState.loading,
                    onChanged: (String? model) {
                      setState(() {
                        _selectedModel = model;
                        final List<AiReasoningEffort>? supported =
                            AiModelPolicy.reasoningEfforts(model ?? '');
                        if (supported != null &&
                            !supported.contains(_selectedReasoningEffort)) {
                          _selectedReasoningEffort =
                              AiReasoningEffort.automatic;
                        }
                      });
                    },
                  ),
                ),
              ],
            ),
          ),
          SettingsSectionLabel(copy.localized('推理与速度', 'Speed & Reasoning')),
          SettingsGroupCard(
            children: <Widget>[
              SettingsFormFieldRow(
                label: copy.aiApiResponseSpeedLabel,
                helperWidget: SettingsAnimatedReveal(
                  visible: isFast,
                  includeLeadingDivider: false,
                  child: Tooltip(
                    message: copy.aiApiGenerationCompatibilityHint,
                    child: Text(
                      copy.aiApiResponseSpeedHint,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: style.warningColor,
                      ),
                    ),
                  ),
                ),
                child: SettingsSegmentedControl<AiResponseSpeed>(
                  key: const ValueKey<String>('mobile-settings-ai-speed'),
                  selectedValue: _selectedResponseSpeed,
                  enabled: !_isTesting,
                  expand: true,
                  options: <SettingsSegmentOption<AiResponseSpeed>>[
                    for (final AiResponseSpeed speed
                        in AiResponseSpeed.selectableValues)
                      SettingsSegmentOption<AiResponseSpeed>(
                        value: speed,
                        label: copy.aiApiResponseSpeedName(speed),
                        highlightAccent: speed == AiResponseSpeed.fast,
                      ),
                  ],
                  onChanged: (AiResponseSpeed value) =>
                      setState(() => _selectedResponseSpeed = value),
                ),
              ),
              SettingsAnimatedReveal(
                visible: visibleReasoning.isNotEmpty,
                child: SettingsFormFieldRow(
                  label: copy.aiApiReasoningEffortLabel,
                  helperText:
                      !supportedReasoning.contains(_selectedReasoningEffort)
                      ? copy.aiApiReasoningUnsupported
                      : null,
                  helperTone: SettingsStatusTone.warning,
                  child: SettingsSegmentedControl<AiReasoningEffort>(
                    key: const ValueKey<String>('mobile-settings-ai-reasoning'),
                    selectedValue:
                        visibleReasoning.contains(_selectedReasoningEffort)
                        ? _selectedReasoningEffort
                        : null,
                    enabled: !_isTesting,
                    expand: true,
                    options: <SettingsSegmentOption<AiReasoningEffort>>[
                      for (final AiReasoningEffort effort in visibleReasoning)
                        SettingsSegmentOption<AiReasoningEffort>(
                          value: effort,
                          label: copy.aiApiReasoningEffortName(effort),
                        ),
                    ],
                    onChanged: (AiReasoningEffort value) =>
                        setState(() => _selectedReasoningEffort = value),
                  ),
                ),
              ),
            ],
          ),
          if (showCorsNotice) ...<Widget>[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Tooltip(
                message: copy.localized(
                  '请确认服务商允许浏览器跨域访问，或使用同源代理。',
                  'Check that your provider allows browser cross-origin requests, or use a same-origin proxy.',
                ),
                child: Text(
                  copy.localized(
                    '跨域访问可能受限 ⓘ',
                    'Cross-origin access may be restricted ⓘ',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    color: style.secondaryTextColor,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return KeyboardFirstBack(child: page);
  }
}

class _MobileDataConnectionsPage extends ConsumerStatefulWidget {
  const _MobileDataConnectionsPage({required this.onImported});

  final VoidCallback onImported;

  @override
  ConsumerState<_MobileDataConnectionsPage> createState() =>
      _MobileDataConnectionsPageState();
}

class _MobileDataConnectionsPageState
    extends ConsumerState<_MobileDataConnectionsPage> {
  bool _isTestingAssets = false;

  Future<void> _testAssets() async {
    if (_isTestingAssets) return;
    setState(() => _isTestingAssets = true);
    try {
      await ref
          .read(serviceConnectivityProvider.notifier)
          .refreshAssetAccessStatus();
      if (!mounted) return;
      final bool available =
          ref
              .read(serviceConnectivityProvider.notifier)
              .assetConnectivityStatus
              .state ==
          ConnectivityState.success;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ref
                .read(serviceConnectivityProvider.notifier)
                .assetConnectivityStatus
                .message,
          ),
          backgroundColor: available
              ? AppPalette.of(context).success
              : AppPalette.of(context).error,
        ),
      );
    } finally {
      if (mounted) setState(() => _isTestingAssets = false);
    }
  }

  Future<void> _editResourceConnection() async {
    final transfer = ref.read(settingsTransferServiceProvider);
    if (transfer.webDav == null || _isTestingAssets || transfer.isBusy) {
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ResourceConnectionScreen(service: transfer),
      ),
    );
    if (mounted) {
      widget.onImported();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(serviceConnectivityProvider);

    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final AppPalette palette = AppPalette.of(context);
    final SettingsKitStyle style = _mobileSettingsKitStyle(context);
    final ConnectivityState accessState = ref
        .read(serviceConnectivityProvider.notifier)
        .assetConnectivityStatus
        .state;
    final SettingsStatusTone accessTone = switch (accessState) {
      ConnectivityState.success => SettingsStatusTone.success,
      ConnectivityState.loading => SettingsStatusTone.info,
      ConnectivityState.warning => SettingsStatusTone.warning,
      ConnectivityState.failure => SettingsStatusTone.error,
      ConnectivityState.unknown => SettingsStatusTone.neutral,
    };
    final webDav = ref.watch(settingsTransferServiceProvider).webDav;
    final String? webDavStatus = webDav == null
        ? null
        : webDav.saved.baseUrl.trim().isNotEmpty
        ? copy.localized('已配置', 'Configured')
        : copy.localized('未配置', 'Not set');

    return SettingsKitScope(
      style: style,
      child: SettingsSubPageScaffold(
        scaffoldKey: const ValueKey<String>('mobile-settings-data-page'),
        title: copy.localized('资料源与连接', 'Sources & connections'),
        backgroundColor: palette.pageBackground,
        children: <Widget>[
          SettingsSectionLabel(
            copy.localized('公开资料访问', 'Public resource access'),
            topSpacing: 6,
          ),
          SettingsGroupCard(
            footer: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey<String>('mobile-settings-test-sources'),
                onPressed: _isTestingAssets ? null : _testAssets,
                icon: AnimatedSwitcher(
                  duration: style.duration(context),
                  switchInCurve: style.animationCurve,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.78,
                        end: 1.0,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: _isTestingAssets
                      ? SizedBox.square(
                          key: const ValueKey<String>('mobile-src-loading'),
                          dimension: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: style.accentColor,
                          ),
                        )
                      : const Icon(
                          Icons.refresh_rounded,
                          key: ValueKey<String>('mobile-src-idle'),
                          size: 17,
                        ),
                ),
                label: Text(copy.assetTest),
                style: style.outlinedButtonStyle(context),
              ),
            ),
            children: <Widget>[
              SettingsNavRow(
                key: const ValueKey<String>('resource-access-summary'),
                title: copy.assetStatusTitle,
                subtitle:
                    ref
                        .read(serviceConnectivityProvider.notifier)
                        .assetConnectivityStatus
                        .message
                        .isNotEmpty
                    ? ref
                          .read(serviceConnectivityProvider.notifier)
                          .assetConnectivityStatus
                          .message
                    : null,
                trailingBadge: SettingsStatusBadge(
                  label: ResourceAccessSummary.statusLabel(ref, accessState),
                  tone: accessTone,
                  compact: true,
                ),
                showChevron: false,
                onTap: () => ResourceAccessSummary.showDetailsDialog(context),
              ),
              SettingsNavRow(
                title: copy.localized('查看各资源源明细', 'Inspect resource sources'),
                onTap: () => ResourceAccessSummary.showDetailsDialog(context),
              ),
            ],
          ),
          if (webDav != null) ...<Widget>[
            SettingsSectionLabel(
              copy.localized('私有备用连接', 'Private backup connection'),
            ),
            SettingsGroupCard(
              children: <Widget>[
                SettingsNavRow(
                  key: const ValueKey<String>(
                    'mobile-settings-webdav-connection',
                  ),
                  title: copy.localized(
                    'WebDAV 备用连接',
                    'WebDAV backup connection',
                  ),
                  valueText: webDavStatus,
                  onTap: _editResourceConnection,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AiPresetOption {
  const _AiPresetOption({
    required this.id,
    required this.label,
    required this.config,
    this.isNewCustom = false,
  });

  final String id;
  final String label;
  final AiApiConfig config;
  final bool isNewCustom;

  bool get isCustom =>
      isNewCustom || config.providerPreset == AiProviderPreset.custom;

  @override
  bool operator ==(Object other) => other is _AiPresetOption && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

ButtonStyle _compactMobileActionStyle(
  BuildContext context,
  SettingsKitStyle style,
) => OutlinedButton.styleFrom(
  minimumSize: const Size(0, 34),
  maximumSize: const Size(double.infinity, 34),
  foregroundColor: style.actionForegroundColor,
  backgroundColor: style.cardColor,
  side: BorderSide(color: style.strongBorderColor),
  padding: const EdgeInsets.symmetric(horizontal: 12),
  textStyle: Theme.of(
    context,
  ).textTheme.labelLarge?.copyWith(fontSize: 12.5, fontWeight: FontWeight.w500),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
);

SettingsKitStyle _mobileSettingsKitStyle(BuildContext context) {
  final AppPalette palette = AppPalette.of(context);
  final bool isDark = Theme.of(context).brightness == Brightness.dark;
  return SettingsKitStyle(
    cardColor: palette.surface,
    softSurfaceColor: isDark ? palette.inputSurface : const Color(0xFFF5EFE8),
    textColor: palette.textPrimary,
    secondaryTextColor: palette.textSecondary,
    accentColor: palette.primary,
    onAccentColor: Colors.white,
    actionForegroundColor: palette.textPrimary,
    borderColor: palette.outline.withValues(alpha: isDark ? 0.24 : 0.45),
    strongBorderColor: palette.outline.withValues(alpha: isDark ? 0.38 : 0.72),
    shadowColor: palette.shadow.withValues(alpha: isDark ? 0.28 : 0.05),
    selectedSurfaceColor: isDark
        ? palette.primary.withValues(alpha: 0.16)
        : const Color(0xFFFFF4ED),
    successColor: palette.success,
    successSurfaceColor: palette.success.withValues(
      alpha: isDark ? 0.16 : 0.12,
    ),
    warningColor: palette.warning,
    warningSurfaceColor: palette.warning.withValues(
      alpha: isDark ? 0.16 : 0.12,
    ),
    errorColor: palette.error,
    errorSurfaceColor: palette.error.withValues(alpha: isDark ? 0.18 : 0.12),
    switchInactiveTrackColor: isDark
        ? const Color(0xFF3A3937)
        : const Color(0xFFE6DDD3),
    isDark: isDark,
    animationDuration: AppMotion.feedback,
    contentAnimationDuration: AppMotion.content,
    animationCurve: AppMotion.curve,
  );
}
