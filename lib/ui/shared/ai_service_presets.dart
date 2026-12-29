import 'package:app_core/settings_ui.dart';
import 'package:flutter/material.dart';
import 'package:app_ai_assistant/ai_service.dart'
    show accountAiProvider, newAiProvider;
import '../../core/localization/app_copy.dart';
import '../../features/assistant/models/ai_api_config.dart';
import '../../features/assistant/state/ai_config_provider.dart';

class AiPresetOption {
  const AiPresetOption({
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
  bool operator ==(Object other) => other is AiPresetOption && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

List<AiPresetOption> aiServicePresets(AiConfig ai, AppCopy copy) {
  final List<AiApiConfig> custom = <AiApiConfig>[...ai.customAiPresets];
  final AiApiConfig current = ai.aiApiConfig;
  if (current.providerPreset == AiProviderPreset.custom &&
      current.normalizedName.isNotEmpty &&
      custom.every(
        (AiApiConfig item) => item.normalizedName != current.normalizedName,
      )) {
    custom.insert(0, current);
  }
  return <AiPresetOption>[
    AiPresetOption(
      id: accountAiProvider,
      label: copy.aiProviderPresetName(AiProviderPreset.loomex),
      config: ai.accountServiceConfig,
    ),
    AiPresetOption(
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
    AiPresetOption(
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
          (AiApiConfig config) => AiPresetOption(
            id: 'custom:${config.normalizedName}',
            label: config.name,
            config: config,
          ),
        ),
    AiPresetOption(
      id: newAiProvider,
      label: copy.aiProviderPresetName(AiProviderPreset.custom),
      config: AiApiConfig.defaultCustom,
      isNewCustom: true,
    ),
  ];
}

// Preserve edits on catalog refresh, but never carry a draft across logins.
bool followAccountSelection(
  AiApiConfig? previous,
  AiApiConfig next,
  String model,
  AiReasoningEffort effort,
  AiResponseSpeed speed,
) =>
    next.accountService &&
    (previous?.accountContext != next.accountContext ||
        (previous?.model.trim() == model.trim() &&
            previous?.reasoningEffort == effort &&
            previous?.responseSpeed == speed));

SettingsSegmentedControl<AiResponseSpeed> aiSpeedControl({
  required Key key,
  required AppCopy copy,
  required AiResponseSpeed value,
  required bool enabled,
  bool expand = false,
  required ValueChanged<AiResponseSpeed> onChanged,
}) => SettingsSegmentedControl<AiResponseSpeed>(
  key: key,
  selectedValue: value,
  enabled: enabled,
  expand: expand,
  options: [
    for (final speed in selectableAiSpeeds)
      SettingsSegmentOption(
        value: speed,
        label: copy.aiApiResponseSpeedName(speed),
        highlightAccent: speed == AiResponseSpeed.fast,
      ),
  ],
  onChanged: onChanged,
);

SettingsSegmentedControl<AiReasoningEffort> aiEffortControl({
  required Key key,
  required AppCopy copy,
  required AiReasoningEffort value,
  required List<AiReasoningEffort> choices,
  required bool enabled,
  bool expand = false,
  required ValueChanged<AiReasoningEffort> onChanged,
}) => SettingsSegmentedControl<AiReasoningEffort>(
  key: key,
  selectedValue: choices.contains(value) ? value : null,
  enabled: enabled,
  expand: expand,
  options: [
    for (final effort in choices)
      SettingsSegmentOption(
        value: effort,
        label: copy.aiApiReasoningEffortName(effort),
      ),
  ],
  onChanged: onChanged,
);
