import 'dart:async';

import 'package:app_ai_client/app_ai_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../core/theme/app_motion.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:webdav_settings/webdav_settings.dart';

import '../../features/assistant/models/ai_api_config.dart';
import '../../features/assistant/models/ai_model_policy.dart';
import '../../core/localization/app_language.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../core/models/connectivity_status.dart';
import '../../features/settings/services/desktop_ai_settings_service.dart';
import '../../app/state/app_controller.dart';
import '../../core/theme/app_palette.dart';

import '../shared/resource_access_summary.dart';
import '../shared/account_scope.dart';
import '../shared/account_screen.dart';
import '../shared/resource_connection_screen.dart';
import '../shared/settings_section_focus.dart';
import '../shared/settings_transfer_screen.dart';
import '../shared/library_check_actions.dart';
import '../shared/loading_action_button.dart';
import '../../features/settings/models/configuration_transfer.dart';
import '../../features/settings/services/settings_transfer_service.dart';

import '../../core/theme/palette_registry.dart';
import '../../core/localization/app_copy.dart';
import 'desktop_responsive.dart';
import 'theme.dart';

part 'settings/preferences_cards.dart';
part 'settings/ai_service_card.dart';
part 'settings/sync_about_cards.dart';

enum _DesktopSettingsTab { general, ai, data, about }

class DesktopSettingsPane extends StatefulWidget {
  const DesktopSettingsPane({
    super.key,
    required this.controller,
    required this.onOpenAbout,
    this.onCheckUpdates,
    this.webDavSettingsController,
    this.focusAiSettings = false,
    this.transferService,
  });

  final AppController controller;
  final bool focusAiSettings;
  final VoidCallback onOpenAbout;
  final VoidCallback? onCheckUpdates;
  final WebDavSettingsController? webDavSettingsController;
  final SettingsTransferService? transferService;

  @override
  State<DesktopSettingsPane> createState() => _DesktopSettingsPaneState();
}

class _DesktopSettingsPaneState extends State<DesktopSettingsPane> {
  late final SettingsTransferService _transfer =
      widget.transferService ??
      SettingsTransferService(
        controller: widget.controller,
        webDav: widget.webDavSettingsController,
      );

  void _importApplied() {
    if (!mounted) return;
    final ai = widget.controller.aiApiConfig;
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
    final AppCopy copy = widget.controller.copy;
    final bool isAll = scope == ConfigurationScope.all;
    final bool enabled = !_savingAi && !_checkingSources;
    return SettingsTransferMenu(
      service: _transfer,
      scope: scope,
      onApplied: _importApplied,
      enabled: enabled,
      child: _SettingsTransferButton(
        icon: isAll ? Icons.import_export_rounded : null,
        label: isAll
            ? copy.localized('导入导出全部配置', 'Import / Export all')
            : copy.localized('导入 / 导出配置', 'Import / Export'),
        compact: !isAll,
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
    _desktopAiSettings = DesktopAiSettingsService(widget.controller);
    final AiApiConfig config = widget.controller.aiApiConfig;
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
      return widget.controller.copy.localized('暂不可读取', 'Unavailable');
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
          () => _failure = widget.controller.copy.localized(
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
      await widget.controller.refreshAssetAccessStatus();
    } catch (_) {
      if (mounted) {
        setState(
          () => _failure = widget.controller.copy.localized(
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
        _aiFeedback = widget.controller.copy.localized(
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
    final AppCopy copy = widget.controller.copy;
    final List<AiApiConfig> custom = <AiApiConfig>[
      ...widget.controller.customAiPresets,
    ];
    final AiApiConfig current = widget.controller.aiApiConfig;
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
        label: 'Loomex',
        config: AiApiConfig.defaultLoomex,
      ),
      _DesktopAiProviderOption(
        id: 'builtin:openai',
        label: copy.aiProviderPresetName(AiProviderPreset.openAi),
        config: AiApiConfig.defaultOpenAi,
      ),
      _DesktopAiProviderOption(
        id: 'builtin:deepseek',
        label: copy.aiProviderPresetName(AiProviderPreset.deepSeek),
        config: AiApiConfig.defaultDeepSeek,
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
    widget.controller.invalidateAiModels();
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
    widget.controller.invalidateAiModels();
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final DesktopMetrics metrics = DesktopMetricsScope.of(context);
      final AppCopy copy = widget.controller.copy;
      final Widget activeContent = switch (_activeTab) {
        _DesktopSettingsTab.general => Column(
          key: const ValueKey<String>('desktop-settings-panel-general'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (AccountScope.maybeOf(context) != null) ...<Widget>[
              _SettingsGroupSurface(
                cardKey: ValueKey<String>(
                  'desktop-settings-card-${copy.localized('账户', 'Account')}',
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: metrics.px(24),
                    vertical: metrics.px(8),
                  ),
                  child: AccountEntry(
                    title: copy.localized('个人中心', 'Account details'),
                  ),
                ),
              ),
              SizedBox(height: metrics.px(22)),
            ],
            _GeneralCard(
              controller: widget.controller,
              saving: _saving,
              onLanguage: (AppLanguage language) => unawaited(
                _save(() => widget.controller.setLanguage(language)),
              ),
              onStartupUpdates: (bool enabled) => unawaited(
                _save(() => widget.controller.setCheckForUpdates(enabled)),
              ),
              onVoiceReply: (bool enabled) => unawaited(
                _save(() => widget.controller.setVoiceReplyEnabled(enabled)),
              ),
            ),
            SizedBox(height: metrics.px(22)),
            _AppearanceCard(
              controller: widget.controller,
              saving: _saving,
              onSelectTheme: (ColorSchemeOption scheme) => unawaited(
                _save(() => widget.controller.setColorScheme(scheme)),
              ),
            ),
          ],
        ),
        _DesktopSettingsTab.ai => KeyedSubtree(
          key: const ValueKey<String>('desktop-settings-panel-ai'),
          child: SettingsSectionFocus(
            reveal: widget.focusAiSettings,
            child: _AiServiceCard(
              transferMenu: _transferMenu(ConfigurationScope.ai),
              controller: widget.controller,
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
        _DesktopSettingsTab.data => KeyedSubtree(
          key: const ValueKey<String>('desktop-settings-panel-data'),
          child: _LibraryConnectionsCard(
            onManageConnections: _transfer.webDav == null
                ? null
                : () => _editResourceConnection(),
            transferMenu: _transferMenu(ConfigurationScope.webDav),
            controller: widget.controller,
            settingsController: widget.webDavSettingsController,
            checking: _checkingSources,
            onCheckSources: _checkResourceSources,
          ),
        ),
        _DesktopSettingsTab.about => KeyedSubtree(
          key: const ValueKey<String>('desktop-settings-panel-about'),
          child: _AboutUpdatesCard(
            controller: widget.controller,
            version: _version,
            onOpenAbout: widget.onOpenAbout,
            onCheckUpdates: widget.onCheckUpdates ?? widget.onOpenAbout,
          ),
        ),
      };

      return Padding(
        padding: metrics.insets(const EdgeInsets.only(top: 28, bottom: 36)),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: metrics.px(780)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        copy.localized('设置', 'Settings'),
                        style: TextStyle(
                          fontSize: metrics.font(30),
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: desktopColors(context).text,
                        ),
                      ),
                    ),
                    if (_saving) ...<Widget>[
                      SizedBox(
                        width: metrics.px(18),
                        height: metrics.px(18),
                        child: CircularProgressIndicator(
                          strokeWidth: metrics.px(2),
                          color: desktopColors(context).orange,
                        ),
                      ),
                      SizedBox(width: metrics.px(12)),
                    ],
                    _transferMenu(ConfigurationScope.all),
                  ],
                ),
                SizedBox(height: metrics.px(24)),
                _SettingsTabBar(
                  activeTab: _activeTab,
                  copy: copy,
                  onSelect: (_DesktopSettingsTab tab) =>
                      setState(() => _activeTab = tab),
                ),
                SizedBox(height: metrics.px(24)),
                activeContent,
                if (_failure != null) ...<Widget>[
                  SizedBox(height: metrics.px(14)),
                  Text(
                    _failure!,
                    style: TextStyle(
                      fontSize: metrics.font(12.5),
                      color: desktopTone(
                        context,
                        const Color(0xFF9F4D5D),
                        DesktopToneRole.error,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _SettingsTransferButton extends StatefulWidget {
  const _SettingsTransferButton({
    this.icon,
    required this.label,
    required this.compact,
    required this.enabled,
  });

  final IconData? icon;
  final String label;
  final bool compact;
  final bool enabled;

  @override
  State<_SettingsTransferButton> createState() =>
      _SettingsTransferButtonState();
}

class _SettingsTransferButtonState extends State<_SettingsTransferButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = DesktopMetricsScope.of(context);
    final Color foreground = widget.enabled
        ? (_hovered
              ? desktopColors(context).text
              : desktopColors(context).secondaryText)
        : desktopColors(context).secondaryText.withValues(alpha: 0.5);
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.feedback),
        curve: AppMotion.curve,
        padding: EdgeInsets.symmetric(
          horizontal: metrics.px(widget.compact ? 12 : 14),
          vertical: metrics.px(widget.compact ? 7 : 9),
        ),
        decoration: BoxDecoration(
          color: _hovered && widget.enabled
              ? desktopColors(context).soft
              : desktopColors(context).card,
          borderRadius: BorderRadius.circular(
            metrics.radius(widget.compact ? 8 : 10),
          ),
          border: Border.all(
            color: desktopTone(
              context,
              const Color(0x24A76D48),
              DesktopToneRole.line,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (widget.icon != null) ...<Widget>[
              Icon(widget.icon, size: metrics.px(16), color: foreground),
              SizedBox(width: metrics.px(7)),
            ],
            Text(
              widget.label,
              style: TextStyle(
                fontSize: metrics.font(widget.compact ? 12.5 : 13),
                height: 1.15,
                fontWeight: FontWeight.w500,
                color: foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsTabBar extends StatelessWidget {
  const _SettingsTabBar({
    required this.activeTab,
    required this.copy,
    required this.onSelect,
  });

  final _DesktopSettingsTab activeTab;
  final AppCopy copy;
  final ValueChanged<_DesktopSettingsTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = DesktopMetricsScope.of(context);
    final List<({_DesktopSettingsTab tab, String keyName, String label})> tabs =
        [
          (
            tab: _DesktopSettingsTab.general,
            keyName: 'desktop-settings-tab-general',
            label: copy.localized('常规与外观', 'General & Appearance'),
          ),
          (
            tab: _DesktopSettingsTab.ai,
            keyName: 'desktop-settings-tab-ai',
            label: copy.localized('AI 服务', 'AI Service'),
          ),
          (
            tab: _DesktopSettingsTab.data,
            keyName: 'desktop-settings-tab-data',
            label: copy.localized('资料与连接', 'Library & Connections'),
          ),
          (
            tab: _DesktopSettingsTab.about,
            keyName: 'desktop-settings-tab-about',
            label: kIsWeb
                ? copy.localized('关于', 'About')
                : copy.localized('关于与更新', 'About & Updates'),
          ),
        ];

    return Container(
      key: const ValueKey<String>('desktop-settings-tab-bar'),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: desktopTone(
              context,
              const Color(0x1FA76D48),
              DesktopToneRole.line,
            ),
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (int index = 0; index < tabs.length; index++) ...<Widget>[
              if (index > 0) SizedBox(width: metrics.px(8)),
              _SettingsTabItem(
                key: ValueKey<String>(tabs[index].keyName),
                label: tabs[index].label,
                selected: activeTab == tabs[index].tab,
                onTap: () => onSelect(tabs[index].tab),
                metrics: metrics,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SettingsTabItem extends StatefulWidget {
  const _SettingsTabItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.metrics,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final DesktopMetrics metrics;

  @override
  State<_SettingsTabItem> createState() => _SettingsTabItemState();
}

class _SettingsTabItemState extends State<_SettingsTabItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = widget.metrics;
    final Color activeColor = desktopColors(context).orange;
    final Color labelColor = widget.selected
        ? activeColor
        : _hovered
        ? desktopColors(context).text
        : desktopColors(context).secondaryText;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(metrics.radius(8)),
          ),
          child: AnimatedContainer(
            duration: AppMotion.duration(context, AppMotion.feedback),
            curve: AppMotion.curve,
            padding: EdgeInsets.fromLTRB(
              metrics.px(16),
              metrics.px(10),
              metrics.px(16),
              metrics.px(13),
            ),
            decoration: BoxDecoration(
              color: _hovered && !widget.selected
                  ? desktopColors(context).soft.withValues(alpha: 0.5)
                  : Colors.transparent,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(metrics.radius(8)),
              ),
              border: Border(
                bottom: BorderSide(
                  color: widget.selected ? activeColor : Colors.transparent,
                  width: metrics.px(2.5),
                ),
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: metrics.font(15.5),
                height: 1.2,
                fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
                color: labelColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsGroupSurface extends StatelessWidget {
  const _SettingsGroupSurface({this.cardKey, required this.child});

  final Key? cardKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = DesktopMetricsScope.of(context);
    return Container(
      key: cardKey,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: desktopColors(context).card,
        borderRadius: BorderRadius.circular(metrics.radius(14)),
        border: Border.all(
          color: desktopTone(
            context,
            const Color(0x1AA76D48),
            DesktopToneRole.line,
          ),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: desktopTone(
              context,
              const Color(0x0A704728),
              DesktopToneRole.shadow,
            ),
            blurRadius: metrics.px(12),
            offset: Offset(0, metrics.px(3)),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _SettingsUtilityBar extends StatelessWidget {
  const _SettingsUtilityBar({required this.summary, this.trailing});

  final String summary;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = DesktopMetricsScope.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: metrics.px(24),
        vertical: metrics.px(14),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              summary,
              style: TextStyle(
                fontSize: metrics.font(13),
                height: 1.35,
                color: desktopColors(context).secondaryText,
              ),
            ),
          ),
          if (trailing != null) ...<Widget>[
            SizedBox(width: metrics.px(16)),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class _SettingsGroupDivider extends StatelessWidget {
  const _SettingsGroupDivider();

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 1,
    color: desktopTone(context, const Color(0x14A76D48), DesktopToneRole.line),
  );
}

class _SettingsActionRow extends StatelessWidget {
  const _SettingsActionRow({
    required this.title,
    this.subtitle = '',
    required this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = DesktopMetricsScope.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool stack =
            constraints.maxWidth < 460 ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        final Widget labelColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              style: TextStyle(
                fontSize: metrics.font(15.5),
                height: 1.25,
                fontWeight: FontWeight.w600,
                color: desktopColors(context).text,
              ),
            ),
            if (subtitle.isNotEmpty) ...<Widget>[
              SizedBox(height: metrics.px(4)),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: metrics.font(13),
                  height: 1.35,
                  color: desktopColors(context).secondaryText,
                ),
              ),
            ],
          ],
        );

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: metrics.px(24),
            vertical: metrics.px(20),
          ),
          child: stack
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    labelColumn,
                    SizedBox(height: metrics.px(14)),
                    trailing,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(child: labelColumn),
                    SizedBox(width: metrics.px(24)),
                    trailing,
                  ],
                ),
        );
      },
    );
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => _SettingsActionRow(
    title: title,
    subtitle: subtitle,
    trailing: Transform.scale(
      scale: 0.9,
      alignment: Alignment.centerRight,
      child: Switch.adaptive(
        value: value,
        onChanged: onChanged,
        activeThumbColor: desktopColors(context).orange,
      ),
    ),
  );
}

InputDecoration _fieldDecoration(BuildContext context) => InputDecoration(
  isDense: true,
  contentPadding: EdgeInsets.symmetric(
    horizontal: _px(context, 10),
    vertical: _px(context, 10),
  ),
);

ThemeData _dropdownTheme(BuildContext context) =>
    Theme.of(context).copyWith(focusColor: Colors.transparent);

Widget _dropdownOption(
  BuildContext context,
  String label, {
  required bool selected,
}) => _DesktopDropdownOption(
  label: label,
  selected: selected,
  metrics: DesktopMetricsScope.of(context),
);

class _DesktopDropdownOption extends StatefulWidget {
  const _DesktopDropdownOption({
    required this.label,
    required this.selected,
    required this.metrics,
  });

  final String label;
  final bool selected;
  final DesktopMetrics metrics;

  @override
  State<_DesktopDropdownOption> createState() => _DesktopDropdownOptionState();
}

class _DesktopDropdownOptionState extends State<_DesktopDropdownOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bool focused = Focus.maybeOf(context)?.hasFocus ?? false;
    final metrics = widget.metrics;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.feedback),
        curve: AppMotion.curve,
        height: metrics.px(40),
        alignment: Alignment.centerLeft,
        margin: EdgeInsets.symmetric(
          horizontal: metrics.px(4),
          vertical: metrics.px(3),
        ),
        padding: EdgeInsets.symmetric(horizontal: metrics.px(9)),
        decoration: BoxDecoration(
          color: widget.selected
              ? desktopTone(
                  context,
                  Color(0xFFFFE8DF),
                  DesktopToneRole.selected,
                )
              : focused || _hovered
              ? desktopColors(context).soft
              : Colors.transparent,
          borderRadius: BorderRadius.circular(metrics.px(8)),
        ),
        child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

ButtonStyle _settingsButtonStyle(BuildContext context) =>
    OutlinedButton.styleFrom(
      minimumSize: Size(0, _px(context, 40)),
      foregroundColor: desktopColors(context).brown,
      side: BorderSide(
        color: desktopTone(
          context,
          const Color(0x26A76D48),
          DesktopToneRole.line,
        ),
      ),
      padding: EdgeInsets.symmetric(horizontal: _px(context, 14)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_px(context, 10)),
      ),
    );

ButtonStyle _settingsPrimaryButtonStyle(BuildContext context) =>
    FilledButton.styleFrom(
      minimumSize: Size(0, _px(context, 40)),
      backgroundColor: desktopColors(context).orange,
      foregroundColor: Colors.white,
      padding: EdgeInsets.symmetric(horizontal: _px(context, 16)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_px(context, 10)),
      ),
    );

double _px(BuildContext context, double value) =>
    DesktopMetricsScope.of(context).px(value);

double _font(BuildContext context, double value) =>
    DesktopMetricsScope.of(context).font(value);
