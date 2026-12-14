part of '../settings_pane.dart';

class _AiServiceCard extends ConsumerWidget {
  const _AiServiceCard({
    required this.providerOptions,
    required this.selectedProviderId,
    required this.providerController,
    required this.modelController,
    required this.apiKeyController,
    required this.baseUrlController,
    required this.showApiKey,
    required this.saving,
    required this.checkStep,
    required this.reasoningEffort,
    required this.responseSpeed,
    required this.feedback,
    required this.feedbackSucceeded,
    required this.onProviderChanged,
    required this.onAiFieldChanged,
    required this.onModelChanged,
    required this.onReasoningChanged,
    required this.onSpeedChanged,
    required this.onToggleApiKey,
    required this.onSaveAndCheck,
  });

  final List<_DesktopAiProviderOption> providerOptions;
  final String selectedProviderId;
  final TextEditingController providerController;
  final TextEditingController modelController;
  final TextEditingController apiKeyController;
  final TextEditingController baseUrlController;
  final bool showApiKey;
  final bool saving;
  final DesktopAiCheckStep? checkStep;
  final AiReasoningEffort reasoningEffort;
  final AiResponseSpeed responseSpeed;
  final String? feedback;
  final bool? feedbackSucceeded;
  final ValueChanged<String?> onProviderChanged;
  final ValueChanged<String> onAiFieldChanged;
  final ValueChanged<String?> onModelChanged;
  final ValueChanged<AiReasoningEffort> onReasoningChanged;
  final ValueChanged<AiResponseSpeed> onSpeedChanged;
  final VoidCallback onToggleApiKey;
  final VoidCallback onSaveAndCheck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(aiConfigProvider);
    ref.watch(appLanguageProvider);

    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final bool managed = selectedProviderId == 'builtin:loomex';
    final bool hasKey = managed || apiKeyController.text.trim().isNotEmpty;
    final List<AiReasoningEffort> visibleEfforts =
        AiModelPolicy.selectableReasoningEfforts(modelController.text) ??
        const <AiReasoningEffort>[];
    final AiApiConfig savedConfig = ref
        .read(aiConfigProvider.notifier)
        .aiApiConfig;
    final bool draftChanged =
        providerController.text.trim() != savedConfig.name.trim() ||
        modelController.text.trim() != savedConfig.model.trim() ||
        apiKeyController.text.trim() != savedConfig.apiKey.trim() ||
        baseUrlController.text.trim() != savedConfig.baseUrl.trim() ||
        reasoningEffort != savedConfig.reasoningEffort ||
        responseSpeed != savedConfig.responseSpeed;

    final List<AiModel> models =
        managed && ref.read(aiConfigProvider.notifier).availableAiModels.isEmpty
        ? const <AiModel>[
            AiModel(id: AiApiConfig.defaultLoomexModel, ownedBy: 'loomex'),
          ]
        : ref.read(aiConfigProvider.notifier).availableAiModels;
    final String normalizedModel = modelController.text.trim();
    final List<String> modelIds = models
        .map((AiModel model) => model.id)
        .toList(growable: false);
    final Map<String, String> modelLabels = <String, String>{
      for (final AiModel model in models) model.id: model.label,
    };
    final String modelHint = switch (ref
        .read(aiConfigProvider.notifier)
        .aiModelLoadState) {
      AiModelLoadState.loading => copy.localized('正在获取…', 'Loading…'),
      AiModelLoadState.failure => copy.localized('获取失败', 'Load failed'),
      AiModelLoadState.empty => copy.localized('没有可用模型', 'No models'),
      _ => copy.localized('保存并检测后选择', 'Save & check first'),
    };
    final Map<String, String> providerLabels = <String, String>{
      for (final _DesktopAiProviderOption option in providerOptions)
        option.id: option.label,
    };
    final double fieldWidth = style.px(style.rowFieldWidth);

    final AppPalette palette = AppPalette.of(context);
    final Widget saveCheckAction = LoadingActionButton(
      key: const ValueKey<String>('desktop-settings-ai-save-check'),
      onPressed: saving ? null : onSaveAndCheck,
      loading: saving,
      succeeded:
          feedbackSucceeded == true &&
          ref.read(aiConfigProvider.notifier).aiConnectivityStatus.state ==
              ConnectivityState.success,
      label: copy.localized('保存并检测', 'Save & check'),
      loadingLabel: copy.localized('正在检查', 'Checking'),
      doneLabel: copy.localized('完成', 'Done'),
      background: style.accentColor,
      foreground: style.onAccentColor,
      successBackground: palette.success,
      successForeground: palette.onSuccess,
      borderRadius: style.px(style.controlRadius),
      minHeight: style.px(style.controlHeight),
      padding: EdgeInsets.symmetric(
        horizontal: style.px(18),
        vertical: style.px(10),
      ),
    );

    final Widget statusBadge = _AiStatusBadge(
      status: ref.read(aiConfigProvider.notifier).aiConnectivityStatus,
      hasKey: hasKey,
      copy: copy,
      saving: saving,
      checkStep: checkStep,
      draftChanged: draftChanged,
      feedback: feedback,
      feedbackSucceeded: feedbackSucceeded,
    );

    final bool isFast = responseSpeed == AiResponseSpeed.fast;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SettingsGroupCard(
          key: ValueKey<String>(
            'desktop-settings-card-${copy.localized('AI 服务', 'AI Service')}',
          ),
          footer: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < style.px(480)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Align(alignment: Alignment.centerLeft, child: statusBadge),
                    SizedBox(height: style.px(12)),
                    Align(
                      alignment: Alignment.centerRight,
                      child: saveCheckAction,
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: statusBadge,
                    ),
                  ),
                  SizedBox(width: style.px(16)),
                  saveCheckAction,
                ],
              );
            },
          ),
          children: <Widget>[
            SettingsRow(
              title: copy.localized('服务供应商', 'Provider'),
              subtitle: copy.localized(
                '选择内置服务或接入兼容 OpenAI 协议的自定义接口',
                'Choose a built-in provider or an OpenAI-compatible custom endpoint',
              ),
              trailing: SettingsDropdownField<String>(
                fieldKey: const ValueKey<String>(
                  'desktop-settings-ai-provider',
                ),
                formFieldKey: ValueKey<String>('provider-$selectedProviderId'),
                value: selectedProviderId,
                items: providerOptions
                    .map((_DesktopAiProviderOption option) => option.id)
                    .toList(growable: false),
                labelOf: (String id) => providerLabels[id] ?? id,
                enabled: !saving,
                width: fieldWidth,
                onChanged: onProviderChanged,
              ),
            ),
            SettingsAnimatedReveal(
              visible: selectedProviderId == 'custom:new',
              child: SettingsRow(
                title: copy.aiApiProviderNameLabel,
                subtitle: copy.localized(
                  '为当前自定义接口命名，方便后续区分与切换',
                  'Name this custom provider for easy identification',
                ),
                trailing: SettingsTextField(
                  fieldKey: const ValueKey<String>(
                    'desktop-settings-ai-custom-provider',
                  ),
                  controller: providerController,
                  enabled: !saving,
                  width: fieldWidth,
                  onChanged: onAiFieldChanged,
                ),
              ),
            ),
            SettingsRow(
              title: copy.localized('接口地址', 'Base URL'),
              subtitle: managed
                  ? copy.localized(
                      '托管服务地址由当前登录环境自动分配',
                      'Managed service endpoint is configured automatically',
                    )
                  : copy.localized(
                      '支持官方端点或兼容 OpenAI 协议的转发地址',
                      'Official endpoint or OpenAI-compatible proxy URL',
                    ),
              trailing: SettingsTextField(
                fieldKey: const ValueKey<String>(
                  'desktop-settings-ai-base-url',
                ),
                controller: baseUrlController,
                enabled: !saving && !managed,
                monospace: true,
                width: fieldWidth,
                onChanged: onAiFieldChanged,
              ),
            ),
            SettingsAnimatedReveal(
              visible: !managed,
              child: SettingsRow(
                title: 'API Key',
                subtitle: copy.localized(
                  '仅保存在本机配置中，用于鉴权与拉取可用模型',
                  'Stored locally for authentication and model discovery',
                ),
                trailing: SettingsTextField(
                  fieldKey: const ValueKey<String>(
                    'desktop-settings-ai-api-key',
                  ),
                  controller: apiKeyController,
                  enabled: !saving,
                  obscureText: !showApiKey,
                  width: fieldWidth,
                  onChanged: onAiFieldChanged,
                  trailing: IconButton(
                    tooltip: showApiKey
                        ? copy.localized('隐藏 API Key', 'Hide API Key')
                        : copy.localized('显示 API Key', 'Show API Key'),
                    onPressed: saving ? null : onToggleApiKey,
                    icon: AnimatedSwitcher(
                      duration: style.duration(context),
                      switchInCurve: style.animationCurve,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, animation) => FadeTransition(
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
                        showApiKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        key: ValueKey<bool>(showApiKey),
                        size: style.px(18),
                        color: style.secondaryTextColor,
                      ),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
            ),
            SettingsRow(
              title: copy.localized('对话模型', 'Model'),
              subtitle: models.isEmpty
                  ? copy.localized(
                      '点击右下角「保存并检测」自动发现可用模型',
                      'Click "Save & check" below to discover available models',
                    )
                  : copy.localized(
                      '选择用于规则问答与桌游分析的默认对话模型',
                      'Choose the default model for rules Q&A and analysis',
                    ),
              trailing: SettingsDropdownField<String>(
                fieldKey: const ValueKey<String>('desktop-settings-ai-model'),
                formFieldKey: ValueKey<String>(
                  'model-${ref.read(aiConfigProvider.notifier).aiModelLoadState.name}-$normalizedModel-${models.length}',
                ),
                value: modelIds.contains(normalizedModel)
                    ? normalizedModel
                    : null,
                items: modelIds,
                labelOf: (String id) => modelLabels[id] ?? id,
                enabled: !saving,
                hintText: modelHint,
                loading:
                    ref.read(aiConfigProvider.notifier).aiModelLoadState ==
                    AiModelLoadState.loading,
                width: fieldWidth,
                onChanged: onModelChanged,
              ),
            ),
          ],
        ),
        SizedBox(height: style.px(20)),
        SettingsGroupCard(
          key: const ValueKey<String>('desktop-settings-card-ai-preferences'),
          children: <Widget>[
            SettingsRow(
              title: copy.aiApiResponseSpeedLabel,
              subtitleWidget: AnimatedSwitcher(
                duration: style.duration(context),
                switchInCurve: style.animationCurve,
                switchOutCurve: Curves.easeIn,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.centerLeft,
                  children: <Widget>[...previousChildren, ?currentChild],
                ),
                child: Text(
                  isFast
                      ? copy.localized(
                          'Fast 可能额外计费，是否生效由服务商决定。',
                          'Fast may cost more; availability depends on the provider.',
                        )
                      : copy.localized(
                          '控制请求响应优先级，可随时一键切换',
                          'Choose request speed tier with one click',
                        ),
                  key: ValueKey<bool>(isFast),
                  style: TextStyle(
                    fontSize: style.font(13),
                    height: 1.35,
                    color: isFast
                        ? style.warningColor
                        : style.secondaryTextColor,
                  ),
                ),
              ),
              trailing: SettingsSegmentedControl<AiResponseSpeed>(
                key: const ValueKey<String>('desktop-settings-ai-speed'),
                selectedValue: responseSpeed,
                enabled: !saving,
                options: <SettingsSegmentOption<AiResponseSpeed>>[
                  for (final AiResponseSpeed speed
                      in AiResponseSpeed.selectableValues)
                    SettingsSegmentOption<AiResponseSpeed>(
                      value: speed,
                      label: copy.aiApiResponseSpeedName(speed),
                      highlightAccent: speed == AiResponseSpeed.fast,
                    ),
                ],
                onChanged: onSpeedChanged,
              ),
            ),
            SettingsAnimatedReveal(
              visible: visibleEfforts.isNotEmpty,
              child: SettingsRow(
                title: copy.aiApiReasoningEffortLabel,
                subtitle: copy.localized(
                  '调节当前推理模型的思考深度与响应耗时',
                  'Adjust thinking depth for the selected reasoning model',
                ),
                trailing: SettingsSegmentedControl<AiReasoningEffort>(
                  key: const ValueKey<String>('desktop-settings-ai-reasoning'),
                  selectedValue: visibleEfforts.contains(reasoningEffort)
                      ? reasoningEffort
                      : null,
                  enabled: !saving,
                  options: <SettingsSegmentOption<AiReasoningEffort>>[
                    for (final AiReasoningEffort effort in visibleEfforts)
                      SettingsSegmentOption<AiReasoningEffort>(
                        value: effort,
                        label: copy.aiApiReasoningEffortName(effort),
                      ),
                  ],
                  onChanged: onReasoningChanged,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AiStatusBadge extends StatelessWidget {
  const _AiStatusBadge({
    required this.status,
    required this.hasKey,
    required this.copy,
    required this.saving,
    required this.checkStep,
    required this.draftChanged,
    required this.feedback,
    required this.feedbackSucceeded,
  });

  final ConnectivityStatus status;
  final bool hasKey;
  final AppCopy copy;
  final bool saving;
  final DesktopAiCheckStep? checkStep;
  final bool draftChanged;
  final String? feedback;
  final bool? feedbackSucceeded;

  @override
  Widget build(BuildContext context) {
    final String message;
    final SettingsStatusTone tone;
    if (saving) {
      message = switch (checkStep) {
        DesktopAiCheckStep.saving => copy.localized(
          '正在保存配置…',
          'Saving configuration…',
        ),
        DesktopAiCheckStep.loadingModels => copy.localized(
          '正在获取 /models（最长 15 秒）…',
          'Fetching /models (up to 15 s)…',
        ),
        DesktopAiCheckStep.probingChat => copy.localized(
          '正在探测 Chat Completions（最长 20 秒；不验证强度与 Fast）…',
          'Probing Chat Completions (up to 20 s; effort and Fast unverified)…',
        ),
        null => copy.localized('正在检测…', 'Checking…'),
      };
      tone = SettingsStatusTone.info;
    } else if (feedback != null) {
      final bool success = feedbackSucceeded == true;
      final String label = success
          ? status.state == ConnectivityState.warning
                ? copy.localized('待选模型', 'Select a model')
                : copy.localized('连接正常', 'Connection ready')
          : copy.localized('检测失败', 'Check failed');
      message = '$label：$feedback';
      tone = success
          ? status.state == ConnectivityState.warning
                ? SettingsStatusTone.warning
                : SettingsStatusTone.success
          : SettingsStatusTone.error;
    } else if (draftChanged) {
      message = copy.localized(
        '配置已修改，请保存并检测',
        'Changes pending; save and check',
      );
      tone = SettingsStatusTone.warning;
    } else if (!hasKey) {
      message = copy.localized(
        '未配置 · 填写密钥后保存并检测',
        'Not configured · add key then save & check',
      );
      tone = SettingsStatusTone.neutral;
    } else {
      switch (status.state) {
        case ConnectivityState.success:
          message =
              '${copy.localized('连接正常', 'Connection ready')}：${status.message}';
          tone = SettingsStatusTone.success;
        case ConnectivityState.loading:
          message = status.message;
          tone = SettingsStatusTone.info;
        case ConnectivityState.warning:
          message = status.message;
          tone = SettingsStatusTone.warning;
        case ConnectivityState.failure:
          message = status.message;
          tone = SettingsStatusTone.error;
        case ConnectivityState.unknown:
          message = copy.localized('尚未检测', 'Not checked');
          tone = SettingsStatusTone.neutral;
      }
    }
    return SettingsStatusBadge(
      label: message,
      tone: tone,
      textKey: const ValueKey<String>('desktop-settings-ai-status'),
      liveRegion: true,
    );
  }
}

class _DesktopAiProviderOption {
  const _DesktopAiProviderOption({
    required this.id,
    required this.label,
    required this.config,
    this.isNewCustom = false,
  });

  final String id;
  final String label;
  final AiApiConfig config;
  final bool isNewCustom;
}
