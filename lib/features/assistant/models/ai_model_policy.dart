import 'package:app_ai_assistant/ai_service.dart' as shared;
import 'ai_api_config.dart';

/// Board request validation retains the distinction between missing and invalid IDs.
abstract final class AiModelPolicy {
  static bool allowsModel(String id) => shared.AiModelPolicy.allowsModel(id);

  static List<AiReasoningEffort>? selectableReasoningEfforts(String id) =>
      allowsModel(id)
      ? shared.AiModelPolicy.selectableEfforts(
          id,
        ).map(AiReasoningEffort.fromStored).toList(growable: false)
      : null;

  static List<AiReasoningEffort>? reasoningEfforts(String id) {
    final choices = selectableReasoningEfforts(id);
    return choices == null
        ? null
        : [AiReasoningEffort.automatic, AiReasoningEffort.none, ...choices];
  }

  static AiModelResolution resolve(AiApiConfig config) {
    final String modelId = config.model.trim();
    if (modelId.isEmpty) {
      return const AiModelResolution(issue: AiModelIssue.modelRequired);
    }
    if (!allowsModel(modelId)) {
      return const AiModelResolution(issue: AiModelIssue.modelNotAllowed);
    }
    return AiModelResolution(
      modelId: modelId,
      reasoningEffort: config.reasoningEffort.requestValue,
      serviceTier: config.responseSpeed.serviceTier,
    );
  }
}

enum AiModelIssue { modelRequired, modelNotAllowed }

/// The effective model controls shared by UI checks and request construction.
class AiModelResolution {
  const AiModelResolution({
    this.modelId,
    this.reasoningEffort,
    this.serviceTier,
    this.issue,
  });

  final String? modelId;
  final String? reasoningEffort;
  final String? serviceTier;
  final AiModelIssue? issue;

  bool get isUsable => issue == null;
}
