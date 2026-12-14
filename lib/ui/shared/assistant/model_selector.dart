import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:board_game_agent/ui/shared/workspace_consumer.dart';
import 'package:board_game_agent/features/assistant/state/ai_config_provider.dart';
import 'package:app_ai_assistant/app_ai_assistant.dart';
import 'assistant_theme.dart';

import 'package:flutter/material.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/ai_api_config.dart';
import '../../../features/assistant/models/ai_model_policy.dart';
import '../../../core/theme/app_motion.dart';

class AssistantModelSelector extends StatefulWidget {
  const AssistantModelSelector({
    super.key,
    required this.controller,
    required this.enabled,
    this.onConfigureAi,
    this.useGlobalMode = false,
    this.compact = false,
    this.iconOnly = false,
    this.workbench = false,
    this.leading,
    this.workbenchBorder,
    this.workbenchFill,
    this.workbenchHover,
    this.iconColor,
    this.onOpenChanged,
  });

  final AppController controller;
  final bool enabled;
  final VoidCallback? onConfigureAi;
  final bool useGlobalMode;
  final bool compact;
  final bool iconOnly;
  final bool workbench;
  final Widget? leading;
  final Color? workbenchBorder;
  final Color? workbenchFill;
  final Color? workbenchHover;
  final Color? iconColor;
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<AssistantModelSelector> createState() => _AssistantModelSelectorState();
}

class _AssistantModelSelectorState extends State<AssistantModelSelector> {
  bool _hovered = false;
  bool _focused = false;
  AppController get controller => widget.controller;

  List<AssistantOption> _models() {
    final selected = controller.ai.aiApiConfig.model.trim();
    final labels = {
      selected: selected,
      for (final model in controller.ai.availableAiModels)
        model.id: model.label,
    };
    return [
      for (final entry in labels.entries)
        if (AiModelPolicy.allowsModel(entry.key))
          AssistantOption(
            entry.key,
            entry.value,
            key: ValueKey('desktop-model-option-${entry.key}'),
          ),
    ];
  }

  Future<List<AssistantOption>> _refresh() async {
    final owner = controller;
    try {
      await owner.ai.refreshAiModels();
    } catch (_) {
      // The catalog exposes a single retryable error for automatic and manual refresh.
    }
    return mounted && owner == controller ? _models() : [];
  }

  AssistantModelSetting _providers() {
    final owner = controller;
    final active = owner.ai.aiApiConfig;
    final copy = owner.copy;
    final services = [
      if (owner.ai.accountAiAvailable) AiApiConfig.defaultLoomex,
      ...owner.ai.customAiPresets.where((p) => p.isConfigured),
    ];
    final selected = services.indexWhere(
      (p) => active.accountService
          ? p.accountService
          : p.toJson() == active.toJson(),
    );
    final unsaved =
        selected < 0 && !active.accountService && active.isConfigured;
    return AssistantModelSetting(
      isProvider: true,
      label: active.name,
      selected: selected < 0 ? null : '$selected',
      options: [
        for (final (i, p) in services.indexed)
          AssistantOption('$i', p.name, description: p.model),
        if (services.isEmpty)
          AssistantOption(
            'empty',
            copy.localized('暂无其他已配置服务', 'No other configured services'),
            enabled: false,
          ),
      ],
      selectionError: (_) => unsaved
          ? copy.localized(
              '当前服务配置尚未保存为独立方案，请先在 AI 设置中处理，再切换服务。',
              'The current service is not saved separately. Manage it in AI settings before switching.',
            )
          : null,
      onSelected: (id) async {
        if (!mounted ||
            owner != controller ||
            owner.ai.aiApiConfig != active ||
            id == '$selected') {
          return null;
        }
        await owner.ai.saveAiApiConfig(
          services[int.parse(id)],
          forNextRun: true,
        );
        if (!mounted || owner != controller) return null;
        return _refresh();
      },
    );
  }

  @override
  Widget build(BuildContext context) => WorkspaceConsumer(
    container: controller.providers,
    listenable: controller,
    builder: (context, ref, _) {
      final config = ref.watch(aiConfigProvider.select((s) => s.config));
      final catalog = ref.watch(aiModelCatalogProvider);
      ref.watch(aiConfigProvider.select((s) => (s.account, s.presets)));
      final copy = controller.copy;
      final model = config.model.trim();
      final models = _models();
      final efforts = AiModelPolicy.selectableReasoningEfforts(model);
      final loading = catalog.status == AiModelLoadState.loading;
      return AssistantModelMenu(
        selected: model,
        copy: copy.assistantCopy,
        isRunning: controller.runs.isSendingForContext(
          useGlobalMode: widget.useGlobalMode,
        ),
        onOpenChanged: (open) {
          widget.onOpenChanged?.call(open);
          if (open &&
              config.isConfigured &&
              (controller.ai.aiModelLoadState == AiModelLoadState.idle ||
                  controller.ai.aiModelLoadState == AiModelLoadState.failure)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted &&
                  controller.ai.aiApiConfig == config &&
                  (controller.ai.aiModelLoadState == AiModelLoadState.idle ||
                      controller.ai.aiModelLoadState ==
                          AiModelLoadState.failure)) {
                unawaited(_refresh());
              }
            });
          }
        },
        onSelected: (_) {},
        triggerBuilder: (context, open, isOpen) => _trigger(
          context,
          open,
          isOpen,
          models.where((m) => m.id == model).firstOrNull?.label ??
              copy.desktopModel,
        ),
        useRootTheme: true,
        options: AssistantPageOptions(
          models: models,
          saveModel: controller.ai.setAiModel,
          refreshModels: config.isConfigured ? _refresh : null,
          modelsLoading: loading,
          modelsPlaceholderOnly: !controller.ai.hasLoadedAiModelCatalog,
          modelsError:
              controller.ai.aiModelLoadState == AiModelLoadState.failure
              ? copy.aiApiModelsFailed
              : null,
          emptyModelsLabel: !config.isConfigured
              ? copy.localized(
                  '请先在设置中配置 AI 服务',
                  'Configure the AI service in Settings',
                )
              : null,
          onConfigureModels: widget.onConfigureAi == null
              ? null
              : (_) => widget.onConfigureAi!(),
          modelSettings: [
            _providers(),
            if (efforts != null)
              AssistantModelSetting(
                label: copy.aiApiReasoningEffortLabel,
                selected: config.reasoningEffort.storageValue,
                useOutlinedButtons: true,
                options: [
                  for (final effort in efforts)
                    AssistantOption(
                      effort.storageValue,
                      copy.aiApiReasoningEffortName(effort),
                      key: ValueKey(
                        'desktop-reasoning-option-${effort.storageValue}',
                      ),
                      description: effort.requestValue == null
                          ? copy.localized(
                              '使用服务默认强度',
                              'Use the service default',
                            )
                          : copy.localized(
                              '请求推理强度：${copy.aiApiReasoningEffortName(effort)}',
                              'Requested reasoning effort: ${copy.aiApiReasoningEffortName(effort)}',
                            ),
                    ),
                ],
                onSelected: (id) async {
                  await controller.ai.setAiReasoningEffort(
                    efforts.firstWhere((e) => e.storageValue == id),
                  );
                  return null;
                },
              ),
            if (AiModelPolicy.allowsModel(model))
              AssistantModelSetting(
                label: copy.aiApiResponseSpeedLabel,
                selected: config.responseSpeed.name,
                options: [
                  for (final tier in AiResponseSpeed.selectableValues)
                    AssistantOption(
                      tier.name,
                      copy.aiApiResponseSpeedName(tier),
                      key: ValueKey('assistant-service-tier-${tier.name}'),
                    ),
                ],
                onSelected: (id) async {
                  final tier = AiResponseSpeed.selectableValues.firstWhere(
                    (tier) => tier.name == id,
                  );
                  if (controller.ai.aiApiConfig.responseSpeed != tier) {
                    await controller.ai.saveAiApiConfig(
                      controller.ai.aiApiConfig.copyWith(responseSpeed: tier),
                      forNextRun: true,
                    );
                  }
                  return null;
                },
              ),
          ],
          modelSettingsHint: config.responseSpeed == AiResponseSpeed.fast
              ? copy.aiApiResponseSpeedHint
              : null,
        ),
      );
    },
  );

  Widget _trigger(
    BuildContext context,
    VoidCallback open,
    bool isOpen,
    String modelLabel,
  ) {
    final AppPalette palette = AppPalette.of(context);
    final AppCopy copy = widget.controller.copy;
    final String model = widget.controller.ai.aiApiConfig.model.trim();
    final loading =
        widget.controller.ai.aiModelLoadState == AiModelLoadState.loading &&
        !widget.controller.ai.hasLoadedAiModelCatalog;
    final AiReasoningEffort effort =
        widget.controller.ai.aiApiConfig.reasoningEffort;
    final String effortLabel =
        AiModelPolicy.selectableReasoningEfforts(model)?.contains(effort) ==
            true
        ? copy.aiApiReasoningEffortName(effort)
        : copy.aiApiReasoningEffortLabel;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label:
          '${copy.desktopModel}: $modelLabel, '
          '${copy.aiApiReasoningEffortLabel}: $effortLabel'
          '${loading ? copy.localized(', 正在加载模型', ', Loading models') : ''}',
      child: Tooltip(
        message: widget.workbench ? modelLabel : '',
        excludeFromSemantics: true,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey<String>('desktop-model-selector'),
            onTap: widget.enabled ? open : null,
            onHover: (bool value) => setState(() => _hovered = value),
            onFocusChange: (bool value) => setState(() => _focused = value),
            borderRadius: BorderRadius.circular(widget.workbench ? 16 : 10),
            child: AnimatedContainer(
              duration: AppMotion.duration(context),
              curve: AppMotion.curve,
              constraints: widget.iconOnly
                  ? const BoxConstraints.tightFor(width: 48, height: 48)
                  : BoxConstraints(
                      maxWidth: 310,
                      minHeight: widget.workbench
                          ? 34
                          : widget.compact
                          ? 48
                          : 36,
                    ),
              padding: widget.workbench
                  ? const EdgeInsets.symmetric(horizontal: 11, vertical: 6)
                  : const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: !widget.iconOnly && (isOpen || _hovered || _focused)
                    ? (widget.workbenchHover ??
                          palette.primaryContainer.withValues(
                            alpha: widget.workbench ? 0.9 : 0.45,
                          ))
                    : widget.workbench
                    ? (widget.workbenchFill ??
                          (MediaQuery.highContrastOf(context)
                              ? Colors.transparent
                              : palette.surfaceContainer))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(
                  widget.iconOnly
                      ? 24
                      : widget.workbench
                      ? 17
                      : 10,
                ),
                border: Border.all(
                  color: _focused || (!widget.iconOnly && isOpen)
                      ? palette.primary.withValues(alpha: 0.5)
                      : widget.workbench &&
                            widget.workbenchFill == null &&
                            MediaQuery.highContrastOf(context)
                      ? palette.outline
                      : (widget.workbenchBorder ?? Colors.transparent),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (widget.iconOnly && loading)
                    const AssistantSkeletonBar(
                      width: 20,
                      height: 20,
                      radius: 10,
                    )
                  else if (widget.iconOnly)
                    Icon(
                      Icons.tune_rounded,
                      size: 22,
                      color: widget.iconColor ?? palette.textPrimary,
                    )
                  else ...[
                    if (widget.leading != null) ...[
                      widget.leading!,
                      const SizedBox(width: 6),
                    ],
                    if (loading)
                      Flexible(
                        child: AssistantModelTriggerSkeleton(
                          label: model.isEmpty ? null : modelLabel,
                          height: 18,
                        ),
                      )
                    else
                      Flexible(
                        child: Text(
                          modelLabel,
                          maxLines: widget.compact ? 1 : 2,
                          overflow: widget.compact
                              ? TextOverflow.ellipsis
                              : TextOverflow.clip,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                fontSize: widget.workbench ? 13.5 : 14,
                                color: widget.iconColor ?? palette.textPrimary,
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                      ),
                    const SizedBox(width: 5),
                    AnimatedRotation(
                      turns: isOpen ? 0.5 : 0,
                      duration: AppMotion.duration(context),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: widget.workbench ? 17 : 16,
                        color: widget.iconColor ?? palette.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
