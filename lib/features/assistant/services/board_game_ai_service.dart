import 'dart:convert';

import 'package:app_ai_client/app_ai_client.dart';
import 'package:flutter/foundation.dart';

import '../models/ai_api_config.dart';
import '../models/ai_model_policy.dart';
import '../models/ai_answer_mode.dart';
import '../models/answer_source.dart';
import '../../../core/localization/app_language.dart';
import '../../library/models/asset_source_config.dart';
import '../models/board_game_ai_answer.dart';
import '../models/chat_message.dart';
import '../models/evidence_chunk.dart';
import '../models/rule_citation.dart';
import '../../games/models/game_info.dart';
import 'ai_service.dart';
import 'board_game_prompt_builder.dart';
import 'board_game_question_classifier.dart';
import 'board_game_question_router.dart';
import 'knowledge_answer_parser.dart';
import '../../library/services/remote_asset_service.dart';
import 'rule_knowledge_retriever.dart';
import 'responses_rules_workflow.dart';
import 'rule_evidence_client.dart';

/// Application-level AI service for board-game questions.
///
/// Provider transport is delegated to [AiClient]. This service owns only the
/// board-game workflow: retrieve local rules, answer from evidence first, and
/// optionally fall back to general advice.
class BoardGameAiService implements AiService, AiConversationContextReset {
  static const int _maxKnowledgeCharsForDirectFallback = 12000;
  static const int _maxConversationMessages = 12;
  static final RegExp _indexedEvidenceHeader = RegExp(
    r'^\s*(?:```(?:json)?\s*)?\{\s*"status"\s*:\s*"answered"\s*,\s*"evidence"\s*:\s*(\[[^\]]*\])\s*,',
  );

  BoardGameAiService({
    required AiClient aiClient,
    RuleKnowledgeRetriever? knowledgeRetriever,
    BoardGamePromptBuilder? promptBuilder,
    KnowledgeAnswerParser? answerParser,
    ResponsesRulesWorkflow? responsesWorkflow,
    BoardGameQuestionRouter? questionRouter,
    BoardGameQuestionClassifier? questionClassifier,
    this.onDispose,
  }) : _aiClient = aiClient,
       _knowledgeRetriever =
           knowledgeRetriever ?? const RuleKnowledgeRetriever(),
       _promptBuilder = promptBuilder ?? BoardGamePromptBuilder(),
       _answerParser = answerParser ?? KnowledgeAnswerParser(),
       _responsesWorkflow = responsesWorkflow,
       _questionRouter = questionRouter ?? const BoardGameQuestionRouter(),
       _questionClassifier =
           questionClassifier ?? BoardGameQuestionClassifier();

  final AiClient _aiClient;
  final VoidCallback? onDispose;
  final RuleKnowledgeRetriever _knowledgeRetriever;
  final BoardGamePromptBuilder _promptBuilder;
  final KnowledgeAnswerParser _answerParser;
  final ResponsesRulesWorkflow? _responsesWorkflow;
  final BoardGameQuestionRouter _questionRouter;
  final BoardGameQuestionClassifier _questionClassifier;

  @override
  Future<void> resetConversationContext({
    required String conversationId,
    required GameInfo game,
    required bool useGlobalMode,
  }) async {
    await _responsesWorkflow?.clearConversationContext(
      conversationId: conversationId,
      game: game,
      useGlobalMode: useGlobalMode,
    );
  }

  @override
  Future<BoardGameAiAnswer> generateReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
  }) async {
    _resolveAllowedModel(config);
    if (usesIndexedRuleEvidence(
      gameId: game.id,
      answerMode: answerMode,
      useGlobalMode: useGlobalMode,
      useCurrentGameKnowledge: useCurrentGameKnowledge,
    )) {
      final terminal = await _indexedReply(
        prompt: prompt,
        language: language,
        game: game,
        answerMode: answerMode,
        config: config,
        remoteAssetService: remoteAssetService,
        conversationHistory: conversationHistory,
        streamModel: false,
      ).last;
      return terminal.answer!;
    }
    if (_responsesEnabled(config)) {
      return _responsesWorkflow!.generateReply(
        prompt: prompt,
        language: language,
        game: game,
        answerMode: answerMode,
        useGlobalMode: useGlobalMode,
        config: config,
        assetSourceConfigs: assetSourceConfigs,
        remoteAssetService: remoteAssetService,
        conversationHistory: conversationHistory,
        conversationId: conversationId,
        useCurrentGameKnowledge: useCurrentGameKnowledge,
      );
    }
    if (answerMode == AiAnswerMode.knowledgeThenDirect) {
      final BoardGameQuestionRoutingDecision routing =
          await _resolveLegacyQuestionRoute(
            prompt: prompt,
            language: language,
            game: game,
            config: config,
            useGlobalMode: useGlobalMode,
            useCurrentGameKnowledge: useCurrentGameKnowledge,
          );
      if (routing.route == BoardGameQuestionRoute.general) {
        return _answerGeneralConversation(
          language: language,
          game: game,
          config: config,
          conversation: _buildConversationMessages(conversationHistory, prompt),
        );
      }
    }
    final List<EvidenceChunk> evidence = await _knowledgeRetriever.retrieve(
      game: game,
      assetSourceConfigs: assetSourceConfigs,
      remoteAssetService: remoteAssetService,
    );
    final String knowledgeContext = _knowledgeRetriever.formatForPrompt(
      evidence,
    );
    final List<AiMessage> conversation = _buildConversationMessages(
      conversationHistory,
      prompt,
    );

    debugPrint(
      '[ai] generateReply game=${game.slug} global=$useGlobalMode mode=${answerMode.code} evidence=${evidence.length} knowledgeChars=${knowledgeContext.length}',
    );

    if (evidence.isEmpty) {
      debugPrint('[ai] no local knowledge loaded for ${game.slug}');
      if (answerMode == AiAnswerMode.knowledgeOnly) {
        return _unknownAnswer(language);
      }
      return _answerDirectlyWithGameContext(
        language: language,
        game: game,
        config: config,
        useGlobalMode: useGlobalMode,
        knowledgeContext: '',
        evidence: const <EvidenceChunk>[],
        conversation: conversation,
      );
    }

    final BoardGameAiAnswer knowledgeAnswer = await _answerFromKnowledgeOnly(
      language: language,
      game: game,
      config: config,
      knowledgeContext: knowledgeContext,
      evidence: evidence,
      conversation: conversation,
    );

    if (knowledgeAnswer.source == AnswerSource.rulebook) {
      debugPrint('[ai] answered from local knowledge for ${game.slug}');
      return knowledgeAnswer;
    }

    debugPrint('[ai] local knowledge insufficient for ${game.slug}');
    if (answerMode == AiAnswerMode.knowledgeOnly) {
      return knowledgeAnswer;
    }

    return _answerDirectlyWithGameContext(
      language: language,
      game: game,
      config: config,
      useGlobalMode: useGlobalMode,
      knowledgeContext: _knowledgeRetriever.formatForPrompt(
        evidence,
        maxChars: _maxKnowledgeCharsForDirectFallback,
      ),
      evidence: evidence,
      conversation: conversation,
    );
  }

  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) async* {
    _resolveAllowedModel(config);
    if (usesIndexedRuleEvidence(
      gameId: game.id,
      answerMode: answerMode,
      useGlobalMode: useGlobalMode,
      useCurrentGameKnowledge: useCurrentGameKnowledge,
    )) {
      yield* _indexedReply(
        prompt: prompt,
        language: language,
        game: game,
        answerMode: answerMode,
        config: config,
        remoteAssetService: remoteAssetService,
        conversationHistory: conversationHistory,
        streamModel: true,
        abortTrigger: abortTrigger,
      );
      return;
    }
    if (_responsesEnabled(config)) {
      yield* _responsesWorkflow!.streamReply(
        prompt: prompt,
        language: language,
        game: game,
        answerMode: answerMode,
        useGlobalMode: useGlobalMode,
        config: config,
        assetSourceConfigs: assetSourceConfigs,
        remoteAssetService: remoteAssetService,
        conversationHistory: conversationHistory,
        conversationId: conversationId,
        useCurrentGameKnowledge: useCurrentGameKnowledge,
        abortTrigger: abortTrigger,
      );
      return;
    }
    if (answerMode == AiAnswerMode.knowledgeThenDirect) {
      final BoardGameQuestionRoutingDecision localRouting = _questionRouter
          .decide(
            prompt: prompt,
            game: game,
            useGlobalMode: useGlobalMode,
            useCurrentGameKnowledge: useCurrentGameKnowledge,
          );
      if (localRouting.needsModelClassification) {
        yield const BoardGameAiStreamEvent(status: 'routing');
      }
      final BoardGameQuestionRoutingDecision routing =
          await _resolveLegacyQuestionRoute(
            prompt: prompt,
            language: language,
            game: game,
            config: config,
            useGlobalMode: useGlobalMode,
            useCurrentGameKnowledge: useCurrentGameKnowledge,
            localDecision: localRouting,
          );
      if (routing.route == BoardGameQuestionRoute.general) {
        yield* _streamGeneralConversation(
          language: language,
          game: game,
          config: config,
          conversation: _buildConversationMessages(conversationHistory, prompt),
          abortTrigger: abortTrigger,
        );
        return;
      }
    }
    final List<EvidenceChunk> evidence = await _knowledgeRetriever.retrieve(
      game: game,
      assetSourceConfigs: assetSourceConfigs,
      remoteAssetService: remoteAssetService,
    );
    final String knowledgeContext = _knowledgeRetriever.formatForPrompt(
      evidence,
    );
    final List<AiMessage> conversation = _buildConversationMessages(
      conversationHistory,
      prompt,
    );

    if (evidence.isNotEmpty) {
      final String systemPrompt = _promptBuilder.buildKnowledgeOnlySystemPrompt(
        language: language,
        game: game,
        knowledgeContext: knowledgeContext,
      );
      final StringBuffer rawKnowledge = StringBuffer();
      String emittedKnowledgeAnswer = '';

      await for (final AiStreamEvent event in _aiClient.stream(
        AiRequest(
          endpoint: _endpointFor(config),
          messages: <AiMessage>[
            AiMessage.system(systemPrompt),
            ...conversation,
          ],
          options: _generationOptions(
            config,
            temperature: 0.1,
            topP: 0.95,
            maxCompletionTokens: 900,
            frequencyPenalty: 0,
            presencePenalty: 0,
          ),
        ),
        abortTrigger: abortTrigger,
      )) {
        rawKnowledge.write(event.delta);
        final String partial = _partialKnowledgeAnswer(rawKnowledge.toString());
        if (partial.length > emittedKnowledgeAnswer.length) {
          final String delta = partial.substring(emittedKnowledgeAnswer.length);
          emittedKnowledgeAnswer = partial;
          yield BoardGameAiStreamEvent(delta: delta);
        }
      }

      final BoardGameAiAnswer knowledgeAnswer = _answerParser.parse(
        rawKnowledge.toString(),
        language: language,
        availableEvidence: evidence,
      );
      if (knowledgeAnswer.source == AnswerSource.rulebook) {
        final String remaining =
            knowledgeAnswer.text.length > emittedKnowledgeAnswer.length
            ? knowledgeAnswer.text.substring(emittedKnowledgeAnswer.length)
            : '';
        yield BoardGameAiStreamEvent(
          delta: remaining,
          answer: knowledgeAnswer,
          isDone: true,
        );
        return;
      }

      if (answerMode == AiAnswerMode.knowledgeOnly) {
        yield BoardGameAiStreamEvent(
          delta: knowledgeAnswer.text,
          answer: knowledgeAnswer,
          isDone: true,
        );
        return;
      }
    } else if (answerMode == AiAnswerMode.knowledgeOnly) {
      final BoardGameAiAnswer answer = _unknownAnswer(language);
      yield BoardGameAiStreamEvent(
        delta: answer.text,
        answer: answer,
        isDone: true,
      );
      return;
    }

    yield* _streamDirectAnswer(
      language: language,
      game: game,
      config: config,
      useGlobalMode: useGlobalMode,
      knowledgeContext: evidence.isEmpty
          ? ''
          : _knowledgeRetriever.formatForPrompt(
              evidence,
              maxChars: _maxKnowledgeCharsForDirectFallback,
            ),
      evidence: evidence,
      conversation: conversation,
      abortTrigger: abortTrigger,
    );
  }

  Stream<BoardGameAiStreamEvent> _indexedReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required AiApiConfig config,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    required bool streamModel,
    Future<void>? abortTrigger,
  }) async* {
    var cancelled = false;
    abortTrigger?.then((_) => cancelled = true);
    var matches = const <String, RuleEvidenceMatch>{};
    BoardGameAiAnswer? insufficient;
    try {
      if (cancelled) return;
      matches = await searchRuleEvidence(
        transport: remoteAssetService,
        query: prompt,
        abortTrigger: abortTrigger,
      );
    } on RuleEvidenceRevisionUnavailable {
      if (cancelled) return;
      final answer = BoardGameAiAnswer(
        text: language == AppLanguage.zhHans
            ? '当前知识库未收录你指定的规则印次。'
            : 'The current knowledge base does not cover the requested rule edition.',
        source: AnswerSource.insufficient,
      );
      yield BoardGameAiStreamEvent(
        delta: answer.text,
        answer: answer,
        isDone: true,
      );
      return;
    } on Object catch (error) {
      if (error is! Exception && error is! StateError) rethrow;
      if (cancelled) return;
      insufficient = BoardGameAiAnswer(
        text: language == AppLanguage.zhHans
            ? '当前知识库暂不可用，请稍后重试。'
            : 'The current knowledge base is unavailable. Please try again later.',
        source: AnswerSource.insufficient,
      );
    }
    if (cancelled) return;
    final conversation = _buildConversationMessages(
      conversationHistory,
      prompt,
    );
    if (matches.isEmpty) {
      if (answerMode == AiAnswerMode.knowledgeThenDirect) {
        yield* _indexedSupplement(
          language: language,
          game: game,
          config: config,
          conversation: conversation,
          streamModel: streamModel,
          abortTrigger: abortTrigger,
        );
        return;
      }
      final answer = insufficient ?? _unknownAnswer(language);
      yield BoardGameAiStreamEvent(
        delta: answer.text,
        answer: answer,
        isDone: true,
      );
      return;
    }

    final instructions = _promptBuilder.buildIndexedKnowledgePrompt(
      language: language,
      game: game,
      knowledgeContext: _knowledgeRetriever.formatForPrompt([
        for (final match in matches.values) match.chunk,
      ]),
    );
    final options = _generationOptions(
      config,
      temperature: 0.1,
      topP: 0.95,
      maxCompletionTokens: 900,
      frequencyPenalty: 0,
      presencePenalty: 0,
    );
    String raw;
    var emitted = '';
    if (streamModel) {
      final buffer = StringBuffer();
      final deltas = _streamIndexedModel(
        config,
        instructions,
        conversation,
        options,
        abortTrigger,
      );
      await for (final delta in deltas) {
        if (cancelled) return;
        buffer.write(delta);
        final partial = buffer.toString();
        final header = _indexedEvidenceHeader.firstMatch(partial);
        if (header == null ||
            _evidenceIds(_decodeJson(header.group(1)!), matches) == null) {
          continue;
        }
        final text = _partialKnowledgeAnswer(partial);
        if (text.length > emitted.length && text.startsWith(emitted)) {
          yield BoardGameAiStreamEvent(delta: text.substring(emitted.length));
          emitted = text;
        }
      }
      raw = buffer.toString();
    } else {
      raw = await _completeIndexedModel(
        config,
        instructions,
        conversation,
        options,
      );
    }
    if (cancelled) return;
    final answer = _verifiedIndexedAnswer(raw, matches, language);
    if (answerMode == AiAnswerMode.knowledgeThenDirect &&
        answer.source == AnswerSource.insufficient &&
        emitted.isEmpty) {
      yield* _indexedSupplement(
        language: language,
        game: game,
        config: config,
        conversation: conversation,
        streamModel: streamModel,
        abortTrigger: abortTrigger,
      );
      return;
    }
    final remaining = answer.text.startsWith(emitted)
        ? answer.text.substring(emitted.length)
        : '';
    yield BoardGameAiStreamEvent(
      delta: remaining,
      answer: answer,
      isDone: true,
    );
  }

  Stream<BoardGameAiStreamEvent> _indexedSupplement({
    required AppLanguage language,
    required GameInfo game,
    required AiApiConfig config,
    required List<AiMessage> conversation,
    required bool streamModel,
    Future<void>? abortTrigger,
  }) async* {
    final instructions = _promptBuilder.buildDirectFallbackSystemPrompt(
      language: language,
      game: game,
      useGlobalMode: false,
      knowledgeContext: '',
    );
    final options = _generationOptions(
      config,
      temperature: 0.7,
      topP: 0.95,
      maxCompletionTokens: 1024,
      frequencyPenalty: 0,
      presencePenalty: 0,
    );
    final notice = language == AppLanguage.zhHans
        ? '以下是智能补充，缺少已验证的规则依据。'
        : 'This model answer has no verified rule evidence.';
    final buffer = StringBuffer();
    if (streamModel) {
      await for (final delta in _streamIndexedModel(
        config,
        instructions,
        conversation,
        options,
        abortTrigger,
      )) {
        if (delta.isEmpty) continue;
        if (buffer.isEmpty) {
          yield BoardGameAiStreamEvent(delta: '$notice\n\n');
        }
        buffer.write(delta);
        yield BoardGameAiStreamEvent(delta: delta);
      }
    } else {
      buffer.write(
        await _completeIndexedModel(
          config,
          instructions,
          conversation,
          options,
        ),
      );
    }
    final text = buffer.toString().trim();
    if (text.isEmpty) throw StateError('The AI response was empty.');
    yield BoardGameAiStreamEvent(
      answer: BoardGameAiAnswer(
        text: '$notice\n\n$text',
        source: AnswerSource.generalAdvice,
      ),
      isDone: true,
    );
  }

  Future<String> _completeIndexedModel(
    AiApiConfig config,
    String instructions,
    List<AiMessage> conversation,
    AiGenerationOptions options,
  ) => _responsesEnabled(config)
      ? _responsesWorkflow!.completeIndexedAnswer(
          config,
          instructions,
          conversation,
        )
      : _complete(
          config: config,
          systemPrompt: instructions,
          conversation: conversation,
          options: options,
        );

  Stream<String> _streamIndexedModel(
    AiApiConfig config,
    String instructions,
    List<AiMessage> conversation,
    AiGenerationOptions options,
    Future<void>? abortTrigger,
  ) => _responsesEnabled(config)
      ? _responsesWorkflow!.streamIndexedAnswer(
          config,
          instructions,
          conversation,
          abortTrigger: abortTrigger,
        )
      : _aiClient
            .stream(
              AiRequest(
                endpoint: _endpointFor(config),
                messages: [AiMessage.system(instructions), ...conversation],
                options: options,
              ),
              abortTrigger: abortTrigger,
            )
            .map((event) => event.delta);

  BoardGameAiAnswer _verifiedIndexedAnswer(
    String raw,
    Map<String, RuleEvidenceMatch> matches,
    AppLanguage language,
  ) {
    final value = _decodeJson(
      raw
          .trim()
          .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
          .replaceFirst(RegExp(r'\s*```$'), ''),
    );
    if (value is! Map || value['answer'] is! String) {
      return _unknownAnswer(language);
    }
    final text = (value['answer'] as String).trim();
    if (text.isEmpty) return _unknownAnswer(language);
    if (value['status'] == 'unknown') {
      return BoardGameAiAnswer(text: text, source: AnswerSource.insufficient);
    }
    final ids = _evidenceIds(value['evidence'], matches);
    if (value['status'] != 'answered' || ids == null) {
      return _unknownAnswer(language);
    }
    final citations = <(String, int?, String?), RuleCitation>{
      for (final id in ids)
        for (final citation in matches[id]!.citations)
          (citation.sourceId, citation.page, citation.edition): citation,
    };
    return BoardGameAiAnswer(
      text: text,
      source: AnswerSource.rulebook,
      evidence: [for (final id in ids) matches[id]!.chunk],
      citations: citations.values.toList(),
    );
  }

  Set<String>? _evidenceIds(
    Object? value,
    Map<String, RuleEvidenceMatch> matches,
  ) {
    if (value is! List ||
        value.isEmpty ||
        value.any((id) => id is! String || !matches.containsKey(id))) {
      return null;
    }
    return value.cast<String>().toSet();
  }

  Object? _decodeJson(String value) {
    try {
      return jsonDecode(value);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<List<AiModel>> listModels(AiApiConfig config) {
    return _aiClient.listModels(_endpointFor(config));
  }

  @override
  Future<AiHealthResult> checkConnection(AiApiConfig config) {
    _resolveAllowedModel(config);
    return _aiClient
        .check(
          _endpointFor(
            config,
            timeout: const Duration(seconds: 20),
            connectTimeout: const Duration(seconds: 8),
            retryPolicy: const AiRetryPolicy(maxRetries: 0),
          ),
        )
        .timeout(const Duration(seconds: 20));
  }

  AiModelResolution _resolveAllowedModel(AiApiConfig config) {
    final AiModelResolution resolved = AiModelPolicy.resolve(config);
    if (!resolved.isUsable) {
      throw StateError('AI model selection is not usable: ${resolved.issue}');
    }
    return resolved;
  }

  @override
  void dispose() {
    _responsesWorkflow?.close();
    _aiClient.close();
    onDispose?.call();
  }

  bool _responsesEnabled(AiApiConfig config) {
    return _responsesWorkflow != null &&
        config.model.trim().isNotEmpty &&
        (config.providerPreset == AiProviderPreset.openAi ||
            config.providerPreset == AiProviderPreset.loomex ||
            config.providerPreset == AiProviderPreset.custom);
  }

  Future<BoardGameQuestionRoutingDecision> _resolveLegacyQuestionRoute({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiApiConfig config,
    required bool useGlobalMode,
    bool useCurrentGameKnowledge = false,
    BoardGameQuestionRoutingDecision? localDecision,
  }) async {
    final BoardGameQuestionRoutingDecision local =
        localDecision ??
        _questionRouter.decide(
          prompt: prompt,
          game: game,
          useGlobalMode: useGlobalMode,
          useCurrentGameKnowledge: useCurrentGameKnowledge,
        );
    if (!local.needsModelClassification) return local;
    final BoardGameQuestionRoutingDecision fallback = _questionRouter.fallback(
      useGlobalMode: useGlobalMode,
      useCurrentGameKnowledge: useCurrentGameKnowledge,
    );
    return _questionClassifier.classifyChat(
      client: _aiClient,
      endpoint: _endpointFor(config),
      language: language,
      game: game,
      useGlobalMode: useGlobalMode,
      useCurrentGameKnowledge: useCurrentGameKnowledge,
      prompt: prompt,
      fallback: fallback,
    );
  }

  Future<BoardGameAiAnswer> _answerFromKnowledgeOnly({
    required AppLanguage language,
    required GameInfo game,
    required AiApiConfig config,
    required String knowledgeContext,
    required List<EvidenceChunk> evidence,
    required List<AiMessage> conversation,
  }) async {
    final String systemPrompt = _promptBuilder.buildKnowledgeOnlySystemPrompt(
      language: language,
      game: game,
      knowledgeContext: knowledgeContext,
    );
    final String raw = await _complete(
      config: config,
      systemPrompt: systemPrompt,
      conversation: conversation,
      options: _generationOptions(
        config,
        temperature: 0.1,
        topP: 0.95,
        maxCompletionTokens: 900,
        frequencyPenalty: 0,
        presencePenalty: 0,
      ),
    );
    final BoardGameAiAnswer parsed = _answerParser.parse(
      raw,
      language: language,
      availableEvidence: evidence,
    );
    debugPrint(
      '[ai] knowledge pass source=${parsed.source.code} evidence=${parsed.evidence.length} answerLen=${parsed.text.length} game=${game.slug}',
    );
    return parsed;
  }

  Future<BoardGameAiAnswer> _answerDirectlyWithGameContext({
    required AppLanguage language,
    required GameInfo game,
    required AiApiConfig config,
    required bool useGlobalMode,
    required String knowledgeContext,
    required List<EvidenceChunk> evidence,
    required List<AiMessage> conversation,
  }) async {
    debugPrint('[ai] using direct fallback for ${game.slug}');
    final String systemPrompt = _promptBuilder.buildDirectFallbackSystemPrompt(
      language: language,
      game: game,
      useGlobalMode: useGlobalMode,
      knowledgeContext: knowledgeContext,
    );
    final String answer = await _complete(
      config: config,
      systemPrompt: systemPrompt,
      conversation: conversation,
      options: _generationOptions(
        config,
        temperature: 0.7,
        topP: 0.95,
        maxCompletionTokens: 1024,
        frequencyPenalty: 0,
        presencePenalty: 0,
      ),
    );
    return BoardGameAiAnswer(
      text: answer.trim(),
      source: AnswerSource.generalAdvice,
      evidence: evidence,
    );
  }

  Future<BoardGameAiAnswer> _answerGeneralConversation({
    required AppLanguage language,
    required GameInfo game,
    required AiApiConfig config,
    required List<AiMessage> conversation,
  }) async {
    final String answer = await _complete(
      config: config,
      systemPrompt: _promptBuilder.buildGeneralConversationSystemPrompt(
        language: language,
        game: game,
      ),
      conversation: conversation,
      options: _generationOptions(
        config,
        temperature: 0.7,
        topP: 0.95,
        maxCompletionTokens: 1024,
        frequencyPenalty: 0,
        presencePenalty: 0,
      ),
    );
    return BoardGameAiAnswer(
      text: answer.trim(),
      source: AnswerSource.generalAdvice,
    );
  }

  Future<String> _complete({
    required AiApiConfig config,
    required String systemPrompt,
    required List<AiMessage> conversation,
    required AiGenerationOptions options,
  }) async {
    final AiResponse response = await _aiClient.complete(
      AiRequest(
        endpoint: _endpointFor(config),
        messages: <AiMessage>[AiMessage.system(systemPrompt), ...conversation],
        options: options,
      ),
    );
    return response.text;
  }

  Stream<BoardGameAiStreamEvent> _streamDirectAnswer({
    required AppLanguage language,
    required GameInfo game,
    required AiApiConfig config,
    required bool useGlobalMode,
    required String knowledgeContext,
    required List<EvidenceChunk> evidence,
    required List<AiMessage> conversation,
    Future<void>? abortTrigger,
  }) async* {
    final String systemPrompt = _promptBuilder.buildDirectFallbackSystemPrompt(
      language: language,
      game: game,
      useGlobalMode: useGlobalMode,
      knowledgeContext: knowledgeContext,
    );
    final StringBuffer answerText = StringBuffer();
    await for (final AiStreamEvent event in _aiClient.stream(
      AiRequest(
        endpoint: _endpointFor(config),
        messages: <AiMessage>[AiMessage.system(systemPrompt), ...conversation],
        options: _generationOptions(
          config,
          temperature: 0.7,
          topP: 0.95,
          maxCompletionTokens: 1024,
          frequencyPenalty: 0,
          presencePenalty: 0,
        ),
      ),
      abortTrigger: abortTrigger,
    )) {
      if (event.delta.isEmpty) {
        continue;
      }
      answerText.write(event.delta);
      yield BoardGameAiStreamEvent(delta: event.delta);
    }

    final String text = answerText.toString().trim();
    if (text.isEmpty) {
      throw StateError('The AI streaming response was empty.');
    }
    yield BoardGameAiStreamEvent(
      answer: BoardGameAiAnswer(
        text: text,
        source: AnswerSource.generalAdvice,
        evidence: evidence,
      ),
      isDone: true,
    );
  }

  Stream<BoardGameAiStreamEvent> _streamGeneralConversation({
    required AppLanguage language,
    required GameInfo game,
    required AiApiConfig config,
    required List<AiMessage> conversation,
    Future<void>? abortTrigger,
  }) async* {
    final String systemPrompt = _promptBuilder
        .buildGeneralConversationSystemPrompt(language: language, game: game);
    final StringBuffer answerText = StringBuffer();
    await for (final AiStreamEvent event in _aiClient.stream(
      AiRequest(
        endpoint: _endpointFor(config),
        messages: <AiMessage>[AiMessage.system(systemPrompt), ...conversation],
        options: _generationOptions(
          config,
          temperature: 0.7,
          topP: 0.95,
          maxCompletionTokens: 1024,
          frequencyPenalty: 0,
          presencePenalty: 0,
        ),
      ),
      abortTrigger: abortTrigger,
    )) {
      if (event.delta.isEmpty) continue;
      answerText.write(event.delta);
      yield BoardGameAiStreamEvent(delta: event.delta);
    }

    final String text = answerText.toString().trim();
    if (text.isEmpty) {
      throw StateError('The AI streaming response was empty.');
    }
    yield BoardGameAiStreamEvent(
      answer: BoardGameAiAnswer(text: text, source: AnswerSource.generalAdvice),
      isDone: true,
    );
  }

  String _partialKnowledgeAnswer(String raw) {
    final RegExpMatch? statusMatch = RegExp(
      r'"status"\s*:\s*"([^"]+)"',
      caseSensitive: false,
    ).firstMatch(raw);
    if (statusMatch?.group(1)?.toLowerCase() != 'answered') {
      return '';
    }

    final RegExpMatch? answerMatch = RegExp(
      r'"answer"\s*:\s*"',
      caseSensitive: false,
    ).firstMatch(raw);
    if (answerMatch == null) {
      return '';
    }

    final int start = answerMatch.end;
    final StringBuffer encoded = StringBuffer();
    bool escaped = false;
    for (int index = start; index < raw.length; index += 1) {
      final String character = raw[index];
      if (escaped) {
        encoded.write(character);
        escaped = false;
        continue;
      }
      if (character == r'\') {
        encoded.write(character);
        escaped = true;
        continue;
      }
      if (character == '"') {
        break;
      }
      encoded.write(character);
    }

    final String value = encoded.toString();
    if (value.isEmpty) {
      return '';
    }
    try {
      return (jsonDecode('"$value"') as String);
    } catch (_) {
      return value
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\r', '\r')
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\');
    }
  }

  AiEndpointConfig _endpointFor(
    AiApiConfig config, {
    Duration timeout = const Duration(seconds: 60),
    Duration connectTimeout = const Duration(seconds: 20),
    AiRetryPolicy retryPolicy = const AiRetryPolicy(),
  }) {
    return AiEndpointConfig(
      name: config.name,
      baseUrl: config.clientBaseUrl,
      apiKey: config.clientApiKey,
      model: config.model,
      apiKeyHeader: 'Authorization',
      chatPath: '/chat/completions',
      timeout: timeout,
      connectTimeout: connectTimeout,
      retryPolicy: retryPolicy,
    );
  }

  AiGenerationOptions _generationOptions(
    AiApiConfig config, {
    required double temperature,
    required double topP,
    required int maxCompletionTokens,
    required double frequencyPenalty,
    required double presencePenalty,
  }) {
    final AiModelResolution resolved = _resolveAllowedModel(config);
    return AiGenerationOptions(
      temperature: temperature,
      topP: topP,
      maxCompletionTokens: maxCompletionTokens,
      frequencyPenalty: frequencyPenalty,
      presencePenalty: presencePenalty,
      reasoningEffort: resolved.reasoningEffort,
      serviceTier: resolved.serviceTier,
    );
  }

  List<AiMessage> _buildConversationMessages(
    List<ChatMessage> history,
    String prompt,
  ) {
    final List<AiMessage> messages = history
        .where((ChatMessage message) => message.text.trim().isNotEmpty)
        .map((ChatMessage message) {
          return message.role == ChatRole.user
              ? AiMessage.user(message.text.trim())
              : AiMessage.assistant(message.text.trim());
        })
        .toList();

    if (messages.isEmpty ||
        messages.last.role != AiMessageRole.user ||
        messages.last.content != prompt) {
      messages.add(AiMessage.user(prompt));
    }

    final int firstIndex = messages.length > _maxConversationMessages
        ? messages.length - _maxConversationMessages
        : 0;
    return List<AiMessage>.unmodifiable(messages.sublist(firstIndex));
  }

  BoardGameAiAnswer _unknownAnswer(AppLanguage language) {
    return BoardGameAiAnswer(
      text: language == AppLanguage.zhHans
          ? '当前知识库没有足够信息回答这个问题。'
          : 'The current knowledge base does not contain enough information to answer this question.',
      source: AnswerSource.insufficient,
    );
  }
}
