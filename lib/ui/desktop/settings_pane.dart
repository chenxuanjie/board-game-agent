import 'dart:async';

import 'package:app_ai_assistant/model_access.dart';
import 'package:app_core/settings_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/localization/app_copy.dart';
import '../../core/localization/app_language.dart';
import '../../core/models/connectivity_status.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/assistant/models/ai_api_config.dart';
import '../../features/assistant/models/ai_model_policy.dart';
import '../../features/assistant/state/ai_config_provider.dart';
import '../../features/assistant/state/assistant_model_catalog.dart';
import '../../features/assistant/state/voice_provider.dart';
import '../../features/identity/state/account_runtime.dart';
import '../../features/library/state/service_connectivity_provider.dart';
import '../../features/settings/models/configuration_transfer.dart';
import '../../features/settings/services/desktop_ai_settings_service.dart';
import '../../features/settings/services/settings_transfer_service.dart';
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
import 'desktop_responsive.dart';
import 'theme.dart';

part 'settings/preferences_cards.dart';
part 'settings/ai_service_card.dart';
part 'settings/sync_about_cards.dart';

enum _DesktopSettingsTab { general, ai, data, about }

class DesktopSettingsPane extends ConsumerStatefulWidget {
  const DesktopSettingsPane({
    super.key,
    required this.onOpenAbout,
    this.onCheckUpdates,

    this.focusAiSettings = false,
  });

  final bool focusAiSettings;
  final VoidCallback onOpenAbout;
  final VoidCallback? onCheckUpdates;

  @override
  ConsumerState<DesktopSettingsPane> createState() =>
      _DesktopSettingsPaneState();
}

class _DesktopSettingsPaneState extends ConsumerState<DesktopSettingsPane> {
  SettingsTransferService get _transfer =>
      ref.read(settingsTransferServiceProvider);

  void _importApplied() {
    if (!mounted) return;
    final ai = ref.read(aiConfigProvider.notifier).aiApiConfig;
    setState(() {
      _aiProvider.text = ai.name;
      _aiModel.text = ai.model;
      _aiApiKey.text = ai.apiKey;
      _aiBaseUrl.text = ai.baseUrl;
      _aiReasoningEffort = ai.reasoningEffort;
      _aiResponseSpeed = ai.responseSpeed;
      _aiProviderOptionId = _providerOptionId(ai);
      _aiFeedback = null;
    });
  }

  Widget _transferMenu(ConfigurationScope scope) {
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final bool enabled = !_savingAi && !_checkingSources;
    return SettingsTransferMenu(
      service: _transfer,
      scope: scope,
      onApplied: _importApplied,
      enabled: enabled,
      child: SettingsHeaderActionButton(
        icon: Icons.import_export_rounded,
        label: copy.localized('导入 / 导出配置', 'Import / Export'),
        enabled: enabled && !_transfer.isBusy,
      ),
    );
  }

  Future<void> _editResourceConnection() async {
    if (_transfer.webDav == null || _transfer.isBusy || _checkingSources) {
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ResourceConnectionScreen(service: _transfer),
      ),
    );
    if (mounted) _importApplied();
  }

  Future<void> _openSkinShop() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => SkinShopScreen(desktop: true)),
    );
  }

  late _DesktopSettingsTab _activeTab;
  late final Future<String> _version = _loadVersion();
  late final DesktopAiSettingsService _desktopAiSettings;
  late final TextEditingController _aiProvider;
  late final TextEditingController _aiModel;
  late final TextEditingController _aiApiKey;
  late final TextEditingController _aiBaseUrl;
  late String _aiProviderOptionId;
  late AiReasoningEffort _aiReasoningEffort;
  late AiResponseSpeed _aiResponseSpeed;
  DesktopAiCheckStep? _aiCheckStep;
  bool _saving = false;
  bool _savingAi = false;
  bool _checkingSources = false;
  bool _showApiKey = false;
  String? _failure;
  String? _aiFeedback;
  bool? _aiFeedbackSucceeded;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.focusAiSettings
        ? _DesktopSettingsTab.ai
        : _DesktopSettingsTab.general;
    _desktopAiSettings = DesktopAiSettingsService(
      ref.read(aiConfigProvider.notifier),
    );
    final AiApiConfig config = ref.read(aiConfigProvider.notifier).aiApiConfig;
    _aiProvider = TextEditingController(text: config.name);
    _aiModel = TextEditingController(text: config.model);
    _aiApiKey = TextEditingController(text: config.apiKey);
    _aiBaseUrl = TextEditingController(text: config.baseUrl);
    _aiProviderOptionId = _providerOptionId(config);
    _aiReasoningEffort = config.reasoningEffort;
    _aiResponseSpeed = config.responseSpeed;
  }

  @override
  void didUpdateWidget(covariant DesktopSettingsPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusAiSettings && !oldWidget.focusAiSettings) {
      _activeTab = _DesktopSettingsTab.ai;
    }
  }

  @override
  void dispose() {
    _aiProvider.dispose();
    _aiModel.dispose();
    _aiApiKey.dispose();
    _aiBaseUrl.dispose();
    super.dispose();
  }

  Future<String> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      final String build = info.buildNumber.trim();
      return build.isEmpty ? info.version : '${info.version} ($build)';
    } catch (_) {
      return ref
          .read(appSettingsProvider.notifier)
          .copy
          .localized('暂不可读取', 'Unavailable');
    }
  }

  Future<void> _save(Future<void> Function() operation) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failure = null;
    });
    try {
      await operation();
    } catch (_) {
      if (mounted) {
        setState(
          () => _failure = ref
              .read(appSettingsProvider.notifier)
              .copy
              .localized(
                '设置未能保存，请重试。',
                'Could not save the setting. Please try again.',
              ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _checkResourceSources() async {
    if (_checkingSources) return;
    setState(() {
      _checkingSources = true;
      _failure = null;
    });
    try {
      await ref
          .read(serviceConnectivityProvider.notifier)
          .refreshAssetAccessStatus();
    } catch (_) {
      if (mounted) {
        setState(
          () => _failure = ref
              .read(appSettingsProvider.notifier)
              .copy
              .localized(
                '资料源检测失败，请稍后重试。',
                'Could not check resource sources. Please try again later.',
              ),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingSources = false);
    }
  }

  Future<void> _saveAndCheckAi() async {
    if (_savingAi) return;
    setState(() {
      _savingAi = true;
      _aiCheckStep = DesktopAiCheckStep.saving;
      _aiFeedback = null;
      _aiFeedbackSucceeded = null;
    });
    try {
      final DesktopAiSettingsResult result = await _desktopAiSettings
          .saveAndCheck(
            DesktopAiSettingsDraft(
              accountService: _aiProviderOptionId == 'builtin:loomex',
              provider: _aiProvider.text,
              model: _aiModel.text,
              apiKey: _aiApiKey.text,
              baseUrl: _aiBaseUrl.text,
              reasoningEffort: _aiReasoningEffort,
              responseSpeed: _aiResponseSpeed,
            ),
            onProgress: (DesktopAiCheckStep step) {
              if (mounted) setState(() => _aiCheckStep = step);
            },
          );
      if (!mounted) return;
      _aiModel.text = result.config.model;
      setState(() {
        _aiProviderOptionId = _providerOptionId(result.config);
        _aiFeedback = result.message;
        _aiFeedbackSucceeded = result.succeeded;
      });
    } on DesktopAiSettingsException catch (error) {
      if (!mounted) return;
      setState(() {
        _aiFeedback = error.message;
        _aiFeedbackSucceeded = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _aiFeedback = ref
            .read(appSettingsProvider.notifier)
            .copy
            .localized(
              'AI 配置未能保存，请重试。',
              'Could not save the AI configuration. Please try again.',
            );
        _aiFeedbackSucceeded = false;
      });
    } finally {
      if (mounted) {
        setState(() {
          _savingAi = false;
          _aiCheckStep = null;
        });
      }
    }
  }

  String _providerOptionId(AiApiConfig config) =>
      switch (config.providerPreset) {
        AiProviderPreset.loomex => 'builtin:loomex',
        AiProviderPreset.openAi => 'builtin:openai',
        AiProviderPreset.deepSeek => 'builtin:deepseek',
        AiProviderPreset.custom =>
          config.normalizedName.isEmpty
              ? 'custom:new'
              : 'custom:${config.normalizedName}',
      };

  List<_DesktopAiProviderOption> _providerOptions() {
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final List<AiApiConfig> custom = <AiApiConfig>[
      ...ref.read(aiConfigProvider.notifier).customAiPresets,
    ];
    final AiApiConfig current = ref.read(aiConfigProvider.notifier).aiApiConfig;
    if (current.providerPreset == AiProviderPreset.custom &&
        current.normalizedName.isNotEmpty &&
        custom.every(
          (AiApiConfig item) => item.normalizedName != current.normalizedName,
        )) {
      custom.insert(0, current);
    }
    return <_DesktopAiProviderOption>[
      _DesktopAiProviderOption(
        id: 'builtin:loomex',
        label: copy.aiProviderPresetName(AiProviderPreset.loomex),
        config: ref.read(aiConfigProvider.notifier).accountServiceConfig,
      ),
      _DesktopAiProviderOption(
        id: 'builtin:openai',
        label: copy.aiProviderPresetName(AiProviderPreset.openAi),
        config:
            custom
                .where(
                  (AiApiConfig item) =>
                      item.providerPreset == AiProviderPreset.openAi,
                )
                .firstOrNull ??
            AiApiConfig.defaultOpenAi,
      ),
      _DesktopAiProviderOption(
        id: 'builtin:deepseek',
        label: copy.aiProviderPresetName(AiProviderPreset.deepSeek),
        config:
            custom
                .where(
                  (AiApiConfig item) =>
                      item.providerPreset == AiProviderPreset.deepSeek,
                )
                .firstOrNull ??
            AiApiConfig.defaultDeepSeek,
      ),
      ...custom
          .where(
            (AiApiConfig config) =>
                !AiApiConfig.isBuiltInProviderName(config.name),
          )
          .map(
            (AiApiConfig config) => _DesktopAiProviderOption(
              id: 'custom:${config.normalizedName}',
              label: config.name,
              config: config,
            ),
          ),
      _DesktopAiProviderOption(
        id: 'custom:new',
        label: copy.aiProviderPresetName(AiProviderPreset.custom),
        config: AiApiConfig.defaultCustom,
        isNewCustom: true,
      ),
    ];
  }

  void _selectAiProvider(String? id) {
    if (id == null || id == _aiProviderOptionId) return;
    final _DesktopAiProviderOption option = _providerOptions().firstWhere(
      (_DesktopAiProviderOption item) => item.id == id,
    );
    setState(() {
      _aiProviderOptionId = option.id;
      _aiProvider.text = option.isNewCustom ? '' : option.config.name;
      _aiModel.text = option.config.model;
      _aiApiKey.text = option.isNewCustom ? '' : option.config.apiKey;
      _aiBaseUrl.text = option.isNewCustom ? '' : option.config.baseUrl;
      _aiReasoningEffort = option.config.reasoningEffort;
      _aiResponseSpeed = option.config.responseSpeed;
      _aiCheckStep = null;
      _aiFeedback = null;
      _aiFeedbackSucceeded = null;
    });
    ref.read(aiConfigProvider.notifier).invalidateAiModels();
  }

  void _invalidateAiDiscovery(String _) {
    setState(() {
      if (_aiModel.text.isNotEmpty) {
        _aiModel.clear();
        _aiReasoningEffort = AiReasoningEffort.automatic;
      }
      _aiFeedback = null;
      _aiFeedbackSucceeded = null;
    });
    ref.read(aiConfigProvider.notifier).invalidateAiModels();
  }

  void _selectAiModel(String? model) {
    setState(() {
      _aiModel.text = model ?? '';
      final List<AiReasoningEffort>? supported = AiModelPolicy.reasoningEfforts(
        _aiModel.text,
      );
      if (supported != null && !supported.contains(_aiReasoningEffort)) {
        _aiReasoningEffort = AiReasoningEffort.automatic;
      }
      _aiFeedback = null;
      _aiFeedbackSucceeded = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStatusProvider);
    ref.watch(serviceConnectivityProvider);
    ref.watch(voiceControllerProvider);
    ref.watch(appSettingsProvider);
    ref.watch(skinShopProvider);
    ref.listen<AiApiConfig>(aiConfigProvider.select((s) => s.config), (
      previous,
      next,
    ) {
      if (!mounted || _savingAi) return;
      if (_aiProviderOptionId == 'builtin:loomex' && next.accountService) {
        final prevModel = previous?.model.trim() ?? '';
        final draftMatchesPrev =
            _aiModel.text.trim() == prevModel &&
            (previous == null ||
                (_aiReasoningEffort == previous.reasoningEffort &&
                    _aiResponseSpeed == previous.responseSpeed));
        if (draftMatchesPrev &&
            (_aiModel.text.trim() != next.model.trim() ||
                _aiReasoningEffort != next.reasoningEffort ||
                _aiResponseSpeed != next.responseSpeed)) {
          setState(() {
            _aiModel.text = next.model;
            _aiReasoningEffort = next.reasoningEffort;
            _aiResponseSpeed = next.responseSpeed;
          });
        }
      }
    });
    ref.watch(aiConfigProvider);
    final SettingsKitStyle kitStyle = _desktopSettingsKitStyle(context);
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final List<SettingsTabSpec> tabs = <SettingsTabSpec>[
      SettingsTabSpec(
        id: _DesktopSettingsTab.general.name,
        tabKey: const ValueKey<String>('desktop-settings-tab-general'),
        panelKey: const ValueKey<String>('desktop-settings-panel-general'),
        label: copy.localized('常规与外观', 'General & Appearance'),
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (ref.read(accountStatusProvider)?.actions != null) ...<Widget>[
              SettingsGroupCard(
                key: ValueKey<String>(
                  'desktop-settings-card-${copy.localized('账户', 'Account')}',
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: kitStyle.px(24),
                  vertical: kitStyle.px(8),
                ),
                children: <Widget>[
                  AccountEntry(
                    title: copy.localized('个人中心', 'Account details'),
                  ),
                ],
              ),
              SizedBox(height: kitStyle.px(20)),
            ],
            _GeneralCard(
              saving: _saving,
              onLanguage: (AppLanguage language) => unawaited(
                _save(
                  () => ref
                      .read(appSettingsProvider.notifier)
                      .setLanguage(language),
                ),
              ),
              onStartupUpdates: (bool enabled) => unawaited(
                _save(
                  () => ref
                      .read(appSettingsProvider.notifier)
                      .setCheckForUpdates(enabled),
                ),
              ),
              onVoiceReply: (bool enabled) => unawaited(
                _save(
                  () => ref
                      .read(voiceControllerProvider)
                      .setVoiceReplyEnabled(enabled),
                ),
              ),
            ),
            SizedBox(height: kitStyle.px(20)),
            _AppearanceCard(
              saving: _saving,
              onSelectTheme: (ColorSchemeOption scheme) => unawaited(
                _save(
                  () => ref
                      .read(appSettingsProvider.notifier)
                      .setColorScheme(scheme),
                ),
              ),
            ),
            SizedBox(height: kitStyle.px(20)),
            _SkinShopCard(onOpenShop: _openSkinShop),
          ],
        ),
      ),
      SettingsTabSpec(
        id: _DesktopSettingsTab.ai.name,
        tabKey: const ValueKey<String>('desktop-settings-tab-ai'),
        panelKey: const ValueKey<String>('desktop-settings-panel-ai'),
        label: copy.localized('AI 服务', 'AI Service'),
        builder: (context) => SettingsSectionFocus(
          reveal: widget.focusAiSettings,
          child: _AiServiceCard(
            providerOptions: _providerOptions(),
            selectedProviderId: _aiProviderOptionId,
            providerController: _aiProvider,
            modelController: _aiModel,
            apiKeyController: _aiApiKey,
            baseUrlController: _aiBaseUrl,
            showApiKey: _showApiKey,
            saving: _savingAi,
            checkStep: _aiCheckStep,
            reasoningEffort: _aiReasoningEffort,
            responseSpeed: _aiResponseSpeed,
            feedback: _aiFeedback,
            feedbackSucceeded: _aiFeedbackSucceeded,
            onProviderChanged: _selectAiProvider,
            onAiFieldChanged: _invalidateAiDiscovery,
            onModelChanged: _selectAiModel,
            onReasoningChanged: (AiReasoningEffort value) => setState(() {
              _aiReasoningEffort = value;
              _aiFeedback = null;
              _aiFeedbackSucceeded = null;
            }),
            onSpeedChanged: (AiResponseSpeed value) => setState(() {
              _aiResponseSpeed = value;
              _aiFeedback = null;
              _aiFeedbackSucceeded = null;
            }),
            onToggleApiKey: () => setState(() => _showApiKey = !_showApiKey),
            onSaveAndCheck: () => unawaited(_saveAndCheckAi()),
          ),
        ),
      ),
      SettingsTabSpec(
        id: _DesktopSettingsTab.data.name,
        tabKey: const ValueKey<String>('desktop-settings-tab-data'),
        panelKey: const ValueKey<String>('desktop-settings-panel-data'),
        label: copy.localized('资料与连接', 'Library & Connections'),
        builder: (context) => _LibraryConnectionsCard(
          onManageConnections: _transfer.webDav == null
              ? null
              : () => _editResourceConnection(),

          checking: _checkingSources,
          onCheckSources: _checkResourceSources,
        ),
      ),
      SettingsTabSpec(
        id: _DesktopSettingsTab.about.name,
        tabKey: const ValueKey<String>('desktop-settings-tab-about'),
        panelKey: const ValueKey<String>('desktop-settings-panel-about'),
        label: kIsWeb
            ? copy.localized('关于', 'About')
            : copy.localized('关于与更新', 'About & Updates'),
        builder: (context) => _AboutUpdatesCard(
          version: _version,
          onOpenAbout: widget.onOpenAbout,
          onCheckUpdates: widget.onCheckUpdates ?? widget.onOpenAbout,
        ),
      ),
    ];

    return SettingsKitScope(
      style: kitStyle,
      child: SettingsPageScaffold(
        title: copy.localized('设置', 'Settings'),
        tabBarKey: const ValueKey<String>('desktop-settings-tab-bar'),
        tabs: tabs,
        activeTabId: _activeTab.name,
        onSelectTab: (String id) => setState(
          () => _activeTab = _DesktopSettingsTab.values.firstWhere(
            (_DesktopSettingsTab item) => item.name == id,
            orElse: () => _DesktopSettingsTab.general,
          ),
        ),
        headerTrailing: _transferMenu(ConfigurationScope.all),
        saving: _saving,
        errorMessage: _failure,
      ),
    );
  }
}

SettingsKitStyle _desktopSettingsKitStyle(BuildContext context) {
  final DesktopMetrics metrics = DesktopMetricsScope.of(context);
  final DesktopRoleColors colors = desktopColors(context);
  final bool isDark = Theme.of(context).brightness == Brightness.dark;
  final Color success = desktopTone(
    context,
    const Color(0xFF2F7D57),
    DesktopToneRole.success,
  );
  final Color warning = desktopTone(
    context,
    const Color(0xFF9B5D24),
    DesktopToneRole.warning,
  );
  final Color error = desktopTone(
    context,
    const Color(0xFF9F4D5D),
    DesktopToneRole.error,
  );
  return SettingsKitStyle(
    cardColor: colors.card,
    softSurfaceColor: colors.soft,
    textColor: colors.text,
    secondaryTextColor: colors.secondaryText,
    accentColor: colors.orange,
    onAccentColor: Colors.white,
    actionForegroundColor: colors.brown,
    borderColor: desktopTone(
      context,
      const Color(0x18A76D48),
      DesktopToneRole.line,
    ),
    strongBorderColor: desktopTone(
      context,
      const Color(0x2EA76D48),
      DesktopToneRole.line,
    ),
    shadowColor: desktopTone(
      context,
      const Color(0x0D704728),
      DesktopToneRole.shadow,
    ),
    selectedSurfaceColor: desktopTone(
      context,
      const Color(0xFFFFF4ED),
      DesktopToneRole.selected,
    ),
    successColor: success,
    successSurfaceColor: success.withValues(alpha: isDark ? 0.16 : 0.11),
    warningColor: warning,
    warningSurfaceColor: warning.withValues(alpha: isDark ? 0.16 : 0.12),
    errorColor: error,
    errorSurfaceColor: error.withValues(alpha: isDark ? 0.18 : 0.11),
    switchInactiveTrackColor: isDark
        ? const Color(0xFF3A3937)
        : const Color(0xFFE6DDD3),
    isDark: isDark,
    scale: metrics.scale,
    animationDuration: AppMotion.feedback,
    contentAnimationDuration: AppMotion.content,
    animationCurve: AppMotion.curve,
  );
}
