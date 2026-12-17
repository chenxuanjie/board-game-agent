import 'ai_api_config.dart';

/// Dynamic model policy: model availability is owned by the configured gateway
/// or provider `/models` response, with no hardcoded model ID allowlist.
class AiModelPolicy {
  const AiModelPolicy._();

  static const List<AiReasoningEffort> _standardEfforts = <AiReasoningEffort>[
    AiReasoningEffort.none,
    AiReasoningEffort.low,
    AiReasoningEffort.medium,
    AiReasoningEffort.high,
    AiReasoningEffort.xhigh,
    AiReasoningEffort.max,
  ];

  static final RegExp _modelIdPattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$',
  );

  static AiModelCapability? capabilityFor(String modelId) {
    if (!allowsModel(modelId)) return null;
    return const AiModelCapability(
      apiEfforts: _standardEfforts,
      documentationUrl: '',
    );
  }

  static List<AiReasoningEffort>? reasoningEfforts(String modelId) {
    final AiModelCapability? capability = capabilityFor(modelId);
    if (capability == null) return null;
    return <AiReasoningEffort>[
      AiReasoningEffort.automatic,
      ...capability.apiEfforts,
    ];
  }

  /// Picker choices omit protocol defaults while retaining them for stored configs.
  static List<AiReasoningEffort>? selectableReasoningEfforts(String modelId) =>
      reasoningEfforts(modelId)
          ?.where(
            (effort) =>
                effort != AiReasoningEffort.automatic &&
                effort != AiReasoningEffort.none,
          )
          .toList(growable: false);

  static bool allowsModel(String modelId) {
    final String normalized = modelId.trim();
    return normalized.isNotEmpty && _modelIdPattern.hasMatch(normalized);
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

/// Values accepted by a model. Automatic is a UI choice that omits the API
/// field, so it is intentionally absent from [apiEfforts].
class AiModelCapability {
  const AiModelCapability({
    required this.apiEfforts,
    required this.documentationUrl,
  });

  final List<AiReasoningEffort> apiEfforts;
  final String documentationUrl;
}

enum AiModelIssue { modelRequired, modelNotAllowed, unsupportedEffort }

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
