import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_model_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default account service has no hardcoded model or URL', () {
    final config = AiApiConfig.defaultLoomex;
    expect(config.name, '默认AI服务');
    expect(config.baseUrl, isEmpty);
    expect(config.model, isEmpty);
    expect(config.reasoningEffort, AiReasoningEffort.low);
    expect(config.responseSpeed, AiResponseSpeed.standard);
    expect(AiModelPolicy.resolve(config).issue, AiModelIssue.modelRequired);
  });

  test('policy admits any syntactically valid model ID without allowlist', () {
    for (final String id in <String>[
      'gpt-5.6-sol',
      'gpt-6.1-sol',
      'gpt-7-sol',
      'gpt-5.5',
      'deepseek-chat',
      'claude-sonnet-4',
      'gemini-2.5-pro',
      'gateway/gpt-5.6:latest',
      'my-best-model',
    ]) {
      expect(AiModelPolicy.allowsModel(id), isTrue, reason: id);
    }
    for (final String id in <String>['', '   ', 'bad model', '-leading']) {
      expect(AiModelPolicy.allowsModel(id), isFalse, reason: id);
    }
  });

  test('every valid model exposes OpenAI reasoning and speed controls', () {
    const List<AiReasoningEffort> standard = <AiReasoningEffort>[
      AiReasoningEffort.none,
      AiReasoningEffort.low,
      AiReasoningEffort.medium,
      AiReasoningEffort.high,
      AiReasoningEffort.xhigh,
      AiReasoningEffort.max,
    ];
    for (final String id in <String>[
      'gpt-6.1-sol',
      'gpt-7-next',
      'relay-alias',
    ]) {
      final AiModelCapability capability = AiModelPolicy.capabilityFor(id)!;
      expect(capability.apiEfforts, standard, reason: id);
      expect(AiModelPolicy.reasoningEfforts(id), <AiReasoningEffort>[
        AiReasoningEffort.automatic,
        ...standard,
      ]);
      expect(AiModelPolicy.selectableReasoningEfforts(id), <AiReasoningEffort>[
        AiReasoningEffort.low,
        AiReasoningEffort.medium,
        AiReasoningEffort.high,
        AiReasoningEffort.xhigh,
        AiReasoningEffort.max,
      ]);
    }
    expect(AiModelPolicy.reasoningEfforts(''), isNull);
    expect(AiModelPolicy.reasoningEfforts('bad model'), isNull);
  });

  test('resolved controls match the fields sent by request builders', () {
    final AiApiConfig config = AiApiConfig.defaultOpenAi.copyWith(
      model: 'gpt-7-sol',
      reasoningEffort: AiReasoningEffort.xhigh,
      responseSpeed: AiResponseSpeed.fast,
    );
    final AiModelResolution resolved = AiModelPolicy.resolve(config);
    expect(resolved.isUsable, isTrue);
    expect(resolved.modelId, 'gpt-7-sol');
    expect(resolved.reasoningEffort, 'xhigh');
    expect(resolved.serviceTier, 'fast');
    expect(
      AiModelPolicy.resolve(
        config.copyWith(reasoningEffort: AiReasoningEffort.automatic),
      ).reasoningEffort,
      isNull,
    );
    expect(
      AiModelPolicy.resolve(config.copyWith(model: 'bad model')).issue,
      AiModelIssue.modelNotAllowed,
    );
    expect(
      AiModelPolicy.resolve(config.copyWith(model: '')).issue,
      AiModelIssue.modelRequired,
    );
  });

  test('new effort values survive preference serialization', () {
    for (final AiReasoningEffort effort in <AiReasoningEffort>[
      AiReasoningEffort.none,
      AiReasoningEffort.xhigh,
      AiReasoningEffort.max,
    ]) {
      final AiApiConfig config = AiApiConfig.defaultOpenAi.copyWith(
        model: 'gpt-5.6',
        reasoningEffort: effort,
      );
      expect(AiApiConfig.fromJson(config.toJson()).reasoningEffort, effort);
    }
  });
}
