import 'package:app_ai_client/app_ai_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../app/state/app_controller.dart';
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
import '../../features/identity/services/account_service.dart';
import '../../features/settings/models/configuration_transfer.dart';
import '../../features/settings/services/settings_transfer_service.dart';
import '../shared/account_scope.dart';
import '../shared/account_screen.dart';
import '../shared/library_check_actions.dart';
import '../shared/loading_action_button.dart';
import '../shared/resource_access_summary.dart';
import '../shared/resource_connection_screen.dart';
import '../shared/settings_kit/settings_kit.dart';
import '../shared/settings_section_focus.dart';
import '../shared/settings_transfer_screen.dart';
import '../shared/theme_preview_miniature.dart';
import 'android_public_reminders_tile.dart';

class MobileSettingsScreen extends StatefulWidget {
  const MobileSettingsScreen({
    super.key,
    required this.controller,
    required this.onOpenAbout,
    this.focusAiSettings = false,
    this.transferService,
  });

  final AppController controller;
  final bool focusAiSettings;
  final VoidCallback onOpenAbout;
  final SettingsTransferService? transferService;

  @override
  State<MobileSettingsScreen> createState() => _MobileSettingsScreenState();
}

class _MobileSettingsScreenState extends State<MobileSettingsScreen> {
  late final SettingsTransferService _transfer =
      widget.transferService ??
      SettingsTransferService(controller: widget.controller);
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
        builder: (_) => _MobileAiSettingsPage(
          controller: widget.controller,
          transfer: _transfer,
          revealFocus: false,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openDataConnections() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _MobileDataConnectionsPage(
          controller: widget.controller,
          transfer: _transfer,
          onImported: _importApplied,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _pickLanguage(BuildContext kitContext) async {
    final AppController controller = widget.controller;
    final AppCopy copy = controller.copy;
    final AppLanguage? picked = await showSettingsPickerSheet<AppLanguage>(
      context: kitContext,
      title: copy.languageTitle,
      selectedValue: controller.language,
      options: <SettingsPickerOption<AppLanguage>>[
        for (final AppLanguage language in AppLanguage.values)
          SettingsPickerOption<AppLanguage>(
            value: language,
            label: language.label,
          ),
      ],
    );
    if (picked != null && picked != controller.language) {
      await controller.setLanguage(picked);
    }
  }

  Future<void> _toggleVoiceReply(bool value) async {
    final AppCopy copy = widget.controller.copy;
    try {
      await widget.controller.setVoiceReplyEnabled(value);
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
    final AppCopy copy = widget.controller.copy;
    try {
      await widget.controller.setAssistantMode(
        value ? AssistantMode.realtimeVoice : AssistantMode.textAndDictation,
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

  (String label, SettingsStatusTone tone) _aiBadgeInfo(
    AppController controller,
    AppCopy copy,
  ) {
    final AiApiConfig config = controller.aiApiConfig;
    final bool hasKey =
        config.accountService || config.apiKey.trim().isNotEmpty;
    if (!hasKey) {
      return (copy.localized('未配置', 'Not set'), SettingsStatusTone.neutral);
    }
    return switch (controller.aiConnectivityStatus.state) {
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

  String _aiSummary(AppController controller, AppCopy copy) {
    final AiApiConfig config = controller.aiApiConfig;
    final String provider = switch (config.providerPreset) {
      AiProviderPreset.loomex => 'Loomex',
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
    if (widget.focusAiSettings) {
      return _MobileAiSettingsPage(
        controller: widget.controller,
        transfer: _transfer,
        revealFocus: true,
      );
    }

    return AnimatedBuilder(
      animation: widget.controller,
      builder: (BuildContext context, Widget? _) {
        final AppController controller = widget.controller;
        final AppCopy copy = controller.copy;
        final AppPalette palette = AppPalette.of(context);
        final SettingsKitStyle kitStyle = _mobileSettingsKitStyle(context);
        final AccountService? account = AccountScope.maybeOf(context);
        final (String aiBadgeLabel, SettingsStatusTone aiBadgeTone) =
            _aiBadgeInfo(controller, copy);
        final ConnectivityState accessState =
            controller.assetConnectivityStatus.state;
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
                  service: _transfer,
                  scope: ConfigurationScope.all,
                  onApplied: _importApplied,
                  enabled: !_transfer.isBusy,
                  child: SettingsHeaderActionButton(
                    icon: Icons.import_export_rounded,
                    label: copy.localized('导入 / 导出', 'Import / Export'),
                    enabled: !_transfer.isBusy,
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
                          child: _MobileThemeOptionCard(
                            scheme: const <ColorSchemeOption>[
                              ColorSchemeOption.warmwoodStudy,
                              ColorSchemeOption.spatialCinema,
                            ][index],
                            selected:
                                controller.colorScheme ==
                                const <ColorSchemeOption>[
                                  ColorSchemeOption.warmwoodStudy,
                                  ColorSchemeOption.spatialCinema,
                                ][index],
                            title: copy.colorSchemeName(
                              const <ColorSchemeOption>[
                                ColorSchemeOption.warmwoodStudy,
                                ColorSchemeOption.spatialCinema,
                              ][index],
                            ),
                            activeLabel: copy.localized('使用中', 'Active'),
                            onTap: () => controller.setColorScheme(
                              const <ColorSchemeOption>[
                                ColorSchemeOption.warmwoodStudy,
                                ColorSchemeOption.spatialCinema,
                              ][index],
                            ),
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
                        key: const ValueKey<String>('mobile-settings-ai'),
                        title: copy.aiApiTitle,
                        subtitle: _aiSummary(controller, copy),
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
                            controller,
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
                          controller: controller,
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
                        key: const ValueKey<String>('mobile-settings-language'),
                        title: copy.languageTitle,
                        valueText: controller.language.label,
                        onTap: () => _pickLanguage(kitContext),
                      ),
                      SettingsCompactSwitchRow(
                        key: const ValueKey<String>(
                          'mobile-settings-voice-output',
                        ),
                        title: copy.voiceReplySwitchLabel,
                        subtitle: controller.voiceReplyAvailable
                            ? null
                            : copy.localized(
                                '当前设备暂不支持',
                                'Unavailable on this device',
                              ),
                        value: controller.voiceReplyEnabled,
                        onChanged: controller.voiceReplyAvailable
                            ? _toggleVoiceReply
                            : null,
                      ),
                      SettingsCompactSwitchRow(
                        key: const ValueKey<String>(
                          'mobile-settings-realtime-voice',
                        ),
                        title: copy.assistantRealtimeModeLabel,
                        subtitle: controller.realtimeVoiceAvailable
                            ? null
                            : copy.assistantRealtimeModeHint,
                        value:
                            controller.assistantMode ==
                            AssistantMode.realtimeVoice,
                        onChanged: controller.realtimeVoiceAvailable
                            ? _toggleRealtimeVoice
                            : null,
                      ),
                      if (!kIsWeb)
                        SettingsCompactSwitchRow(
                          key: const ValueKey<String>(
                            'mobile-settings-startup-update-check',
                          ),
                          title: copy.checkForUpdatesTitle,
                          value: controller.checkForUpdates,
                          onChanged: controller.setCheckForUpdates,
                        ),
                      if (AndroidPublicReminders.supported)
                        AndroidPublicRemindersTile(
                          checkUpdates: controller.checkForUpdates,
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

  Widget _buildAccountHero(
    BuildContext context,
    AccountService account,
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
        ? (account.serviceAddress.trim().isNotEmpty
              ? account.serviceAddress.trim()
              : null)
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

class _MobileThemeOptionCard extends StatelessWidget {
  const _MobileThemeOptionCard({
    required this.scheme,
    required this.selected,
    required this.title,
    required this.activeLabel,
    required this.onTap,
  });

  final ColorSchemeOption scheme;
  final bool selected;
  final String title;
  final String activeLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Duration duration = style.duration(context);
    final TextStyle baseTitle =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('mobile-settings-theme-${scheme.code}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: AnimatedContainer(
            duration: duration,
            curve: style.animationCurve,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: selected ? style.selectedSurfaceColor : style.cardColor,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: selected ? style.accentColor : style.strongBorderColor,
                width: selected ? 1.8 : 1,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: style.shadowColor,
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                SizedBox(
                  height: 66,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: ThemePreviewMiniature(scheme: scheme),
                  ),
                ),
                const SizedBox(height: 9),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: AnimatedDefaultTextStyle(
                        duration: duration,
                        curve: style.animationCurve,
                        style: baseTitle.copyWith(
                          fontSize: 13,
                          height: 1.2,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: style.textColor,
                        ),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    AnimatedOpacity(
                      duration: duration,
                      opacity: selected ? 1.0 : 0.0,
                      child: Text(
                        activeLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: style.isDark
                              ? Colors.white
                              : style.accentColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileAiSettingsPage extends StatefulWidget {
  const _MobileAiSettingsPage({
    required this.controller,
    required this.transfer,
    required this.revealFocus,
  });

  final AppController controller;
  final SettingsTransferService transfer;
  final bool revealFocus;

  @override
  State<_MobileAiSettingsPage> createState() => _MobileAiSettingsPageState();
}

class _MobileAiSettingsPageState extends State<_MobileAiSettingsPage> {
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
    final AiApiConfig config = widget.controller.aiApiConfig;
    final List<_AiPresetOption> options = _presetOptions(widget.controller);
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
    final AppController controller = widget.controller;
    final AppCopy copy = controller.copy;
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
        controller.invalidateAiModels();
      }
    } catch (error) {
      modelError = error;
    }

    final AiApiConfig next = _draftConfig();
    try {
      await controller.saveAiApiConfig(next);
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

    final List<_AiPresetOption> options = _presetOptions(controller);
    final _AiPresetOption savedPreset = _presetForConfig(options, next);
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
          controller.aiModelLoadState == AiModelLoadState.empty
          ? copy.aiApiModelsEmpty
          : controller.aiModelLoadError ?? '$modelError';
      resultMessage = copy.aiApiSavedWithModelFailure(detail);
      succeeded = false;
    } else {
      resultMessage = copy.aiApiSavedWithoutModelDiscovery;
      succeeded = false;
    }
    setState(() {
      _selectedPreset = savedPreset;
      _lastTestMessage = resultMessage;
      _lastTestSucceeded = succeeded;
      _isTesting = false;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(resultMessage)));
  }

  Future<void> _resetDefault() async {
    final _AiPresetOption defaultPreset = _presetOptions(widget.controller)
        .firstWhere(
          (_AiPresetOption option) =>
              option.id ==
              (widget.controller.accountAiAvailable
                  ? 'builtin:loomex'
                  : 'builtin:openai'),
        );
    _applyPreset(defaultPreset);
    final AiApiConfig next = _draftConfig();
    await widget.controller.saveAiApiConfig(next);
    if (!mounted) return;
    setState(() {
      _lastTestMessage = null;
      _lastTestSucceeded = null;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(widget.controller.copy.aiApiSaved)));
  }

  AiApiConfig _draftConfig() {
    final AiApiConfig current = widget.controller.aiApiConfig;
    return current.copyWith(
      accountService: _selectedPreset.config.accountService,
      accountContext: _selectedPreset.config.accountService
          ? current.accountContext
          : '',
      name: _selectedPreset.isCustom
          ? _nameController.text.trim()
          : _selectedPreset.config.name,
      baseUrl: _urlController.text.trim(),
      apiKey: _keyController.text.trim(),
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
    widget.controller.invalidateAiModels();
  }

  List<_AiPresetOption> _presetOptions(AppController controller) {
    final AppCopy copy = controller.copy;
    return <_AiPresetOption>[
      _AiPresetOption(
        id: 'builtin:loomex',
        label: 'Loomex',
        config: AiApiConfig.defaultLoomex,
      ),
      _AiPresetOption(
        id: 'builtin:openai',
        label: copy.aiProviderPresetName(AiProviderPreset.openAi),
        config: AiApiConfig.defaultOpenAi,
      ),
      _AiPresetOption(
        id: 'builtin:deepseek',
        label: copy.aiProviderPresetName(AiProviderPreset.deepSeek),
        config: AiApiConfig.defaultDeepSeek,
      ),
      ...controller.customAiPresets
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
    widget.controller.invalidateAiModels();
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
    final List<AiModel> models = await widget.controller.refreshAiModels(
      config: config.copyWith(model: ''),
    );
    if (!mounted) return models;
    setState(() {});
    return models;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (BuildContext context, Widget? _) {
        final AppController controller = widget.controller;
        final AppCopy copy = controller.copy;
        final AppPalette palette = AppPalette.of(context);
        final SettingsKitStyle style = _mobileSettingsKitStyle(context);
        final List<_AiPresetOption> presetOptions = _presetOptions(controller);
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
        final List<AiModel> models =
            managed && controller.availableAiModels.isEmpty
            ? const <AiModel>[
                AiModel(id: AiApiConfig.defaultLoomexModel, ownedBy: 'loomex'),
              ]
            : controller.availableAiModels;
        final List<String> modelIds = models
            .map((AiModel m) => m.id)
            .toList(growable: false);
        final Map<String, String> modelLabels = <String, String>{
          for (final AiModel model in models) model.id: model.label,
        };
        final String modelHint = switch (controller.aiModelLoadState) {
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
            : switch (controller.aiConnectivityStatus.state) {
                ConnectivityState.success => (
                  controller.aiConnectivityStatus.message.isNotEmpty
                      ? controller.aiConnectivityStatus.message
                      : copy.localized('连接正常', 'Connection ready'),
                  SettingsStatusTone.success,
                ),
                ConnectivityState.loading => (
                  controller.aiConnectivityStatus.message,
                  SettingsStatusTone.info,
                ),
                ConnectivityState.warning => (
                  controller.aiConnectivityStatus.message,
                  SettingsStatusTone.warning,
                ),
                ConnectivityState.failure => (
                  controller.aiConnectivityStatus.message,
                  SettingsStatusTone.error,
                ),
                ConnectivityState.unknown => (
                  copy.localized('尚未检测', 'Not checked'),
                  SettingsStatusTone.neutral,
                ),
              };

        final String? modelHelper =
            _selectedModel != null &&
                !AiModelPolicy.allowsModel(_selectedModel!)
            ? copy.aiApiModelNotAllowed
            : controller.aiModelLoadState == AiModelLoadState.empty
            ? copy.aiApiModelsEmpty
            : controller.aiModelLoadState == AiModelLoadState.failure
            ? '${copy.aiApiModelsFailed}: ${controller.aiModelLoadError ?? ''}'
            : null;
        final SettingsStatusTone modelHelperTone =
            controller.aiModelLoadState == AiModelLoadState.failure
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

        return SettingsKitScope(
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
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
                    SettingsFormFieldRow(
                      label: copy.aiApiUrlLabel,
                      helperText: managed
                          ? copy.localized(
                              '由当前登录环境自动分配',
                              'Configured automatically by your signed-in environment',
                            )
                          : null,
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
                                : () => setState(
                                    () => _showApiKey = !_showApiKey,
                                  ),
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
                          'mobile-model-${controller.aiModelLoadState.name}-$_selectedModel-${models.length}',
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
                            controller.aiModelLoadState ==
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
              SettingsSectionLabel(
                copy.localized('推理与速度', 'Speed & Reasoning'),
              ),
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
                        key: const ValueKey<String>(
                          'mobile-settings-ai-reasoning',
                        ),
                        selectedValue:
                            visibleReasoning.contains(_selectedReasoningEffort)
                            ? _selectedReasoningEffort
                            : null,
                        enabled: !_isTesting,
                        expand: true,
                        options: <SettingsSegmentOption<AiReasoningEffort>>[
                          for (final AiReasoningEffort effort
                              in visibleReasoning)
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
      },
    );
  }
}

class _MobileDataConnectionsPage extends StatefulWidget {
  const _MobileDataConnectionsPage({
    required this.controller,
    required this.transfer,
    required this.onImported,
  });

  final AppController controller;
  final SettingsTransferService transfer;
  final VoidCallback onImported;

  @override
  State<_MobileDataConnectionsPage> createState() =>
      _MobileDataConnectionsPageState();
}

class _MobileDataConnectionsPageState
    extends State<_MobileDataConnectionsPage> {
  bool _isTestingAssets = false;

  Future<void> _testAssets() async {
    if (_isTestingAssets) return;
    setState(() => _isTestingAssets = true);
    try {
      await widget.controller.refreshAssetAccessStatus();
      if (!mounted) return;
      final bool available =
          widget.controller.assetConnectivityStatus.state ==
          ConnectivityState.success;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.controller.assetConnectivityStatus.message),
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
    if (widget.transfer.webDav == null ||
        _isTestingAssets ||
        widget.transfer.isBusy) {
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ResourceConnectionScreen(service: widget.transfer),
      ),
    );
    if (mounted) {
      widget.onImported();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (BuildContext context, Widget? _) {
        final AppController controller = widget.controller;
        final AppCopy copy = controller.copy;
        final AppPalette palette = AppPalette.of(context);
        final SettingsKitStyle style = _mobileSettingsKitStyle(context);
        final ConnectivityState accessState =
            controller.assetConnectivityStatus.state;
        final SettingsStatusTone accessTone = switch (accessState) {
          ConnectivityState.success => SettingsStatusTone.success,
          ConnectivityState.loading => SettingsStatusTone.info,
          ConnectivityState.warning => SettingsStatusTone.warning,
          ConnectivityState.failure => SettingsStatusTone.error,
          ConnectivityState.unknown => SettingsStatusTone.neutral,
        };
        final webDav = widget.transfer.webDav;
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
                        controller.assetConnectivityStatus.message.isNotEmpty
                        ? controller.assetConnectivityStatus.message
                        : null,
                    trailingBadge: SettingsStatusBadge(
                      label: ResourceAccessSummary.statusLabel(
                        controller,
                        accessState,
                      ),
                      tone: accessTone,
                      compact: true,
                    ),
                    showChevron: false,
                    onTap: () => ResourceAccessSummary.showDetailsDialog(
                      context,
                      controller,
                    ),
                  ),
                  SettingsNavRow(
                    title: copy.localized(
                      '查看各资源源明细',
                      'Inspect resource sources',
                    ),
                    onTap: () => ResourceAccessSummary.showDetailsDialog(
                      context,
                      controller,
                    ),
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
      },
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
