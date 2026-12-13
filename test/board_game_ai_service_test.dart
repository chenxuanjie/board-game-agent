import 'package:board_game_agent/features/library/models/game_resource.dart';
import 'dart:convert';

import 'package:app_ai_assistant/model_access.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/assistant/services/board_game_ai_service.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_conversation.dart';
import 'package:board_game_agent/features/assistant/services/app_write_tools.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/assistant/services/responses_rules_workflow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'account generation uses AG-UI for alternate settings and non-streaming callers',
    () async {
      final model = _FakeAiClient();
      final calls = <Map<String, dynamic>>[];
      final agent = AgUiConversation(
        MockClient((request) async {
          final input = jsonDecode(request.body) as Map<String, dynamic>;
          calls.add(input);
          final ids = {'threadId': input['threadId'], 'runId': input['runId']};
          final events = [
            {'type': 'RUN_STARTED', ...ids},
            {'type': 'TEXT_MESSAGE_CONTENT', 'delta': 'Agent answer'},
            {'type': 'RUN_FINISHED', ...ids},
          ];
          return http.Response(
            events.map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
        openRankings: (_) async => RankingOpenResult.opened,
      );
      final service = BoardGameAiService(
        aiClient: model,
        agentConversation: agent,
      );
      final answer = await service.generateReply(
        prompt: 'A prompt',
        language: AppLanguage.en,
        game: _gameInfo(),
        answerMode: AiAnswerMode.knowledgeThenDirect,
        useGlobalMode: true,
        config: AiApiConfig.defaultLoomex.copyWith(
          model: 'gpt-6.1-terra',
          reasoningEffort: AiReasoningEffort.medium,
          responseSpeed: AiResponseSpeed.fast,
        ),
        assetSourceConfigs: [],
        remoteAssetService: RemoteAssetService(),
        conversationHistory: [],
        conversationId: 'account-conversation',
      );
      expect(answer.text, 'Agent answer');
      expect(calls.single['options'], {
        'model': 'gpt-6.1-terra',
        'effort': 'medium',
        'tier': 'fast',
        'knowledge_only': false,
      });
    },
  );

  test(
    'a write proposal needs the current user command, target and exact comment',
    () {
      final game = _gameInfo();
      expect(
        authorizesAgentWrite(
          AppWriteKind.addFavorite,
          prompt: '帮我把 Cabo 添加到收藏',
          game: game,
        ),
        isTrue,
      );
      expect(
        authorizesAgentWrite(
          AppWriteKind.addFavorite,
          prompt: '解释“收藏 Cabo”是什么意思',
          game: game,
        ),
        isFalse,
      );
      expect(
        authorizesAgentWrite(
          AppWriteKind.addFavorite,
          prompt: '收藏 Azul',
          game: game,
        ),
        isFalse,
      );
      expect(
        authorizesAgentWrite(
          AppWriteKind.comment,
          prompt: '在 Cabo 下发一条评论：这很好。',
          game: game,
          comment: '这很好。',
        ),
        isTrue,
      );
      expect(
        authorizesAgentWrite(
          AppWriteKind.comment,
          prompt: '在 Cabo 下发一条评论：这很好。',
          game: game,
          comment: '这是其他正文。',
        ),
        isFalse,
      );
    },
  );

  for (final (useResponses, global, mode) in [
    (false, true, AiAnswerMode.knowledgeOnly),
    (true, true, AiAnswerMode.knowledgeOnly),
    (false, false, AiAnswerMode.knowledgeOnly),
    (true, false, AiAnswerMode.knowledgeThenDirect),
  ]) {
    test(
      'indexed evidence keeps provider transport ($useResponses, $global, $mode)',
      () async {
        const output =
            '{"status":"answered","evidence":["chunk-test"],"answer":"合成答案"}';
        final client = _FakeAiClient(
          responses: [const AiResponse(text: output, model: 'test-model')],
          streams: [
            [const AiStreamEvent(delta: output)],
          ],
        );
        final responses = _FakeResponsesClient(
          responses: [
            const ResponsesResponse(text: output, model: 'test-model'),
            const ResponsesResponse(text: output, model: 'test-model'),
          ],
        );
        final service = BoardGameAiService(
          aiClient: client,
          responsesWorkflow: useResponses
              ? ResponsesRulesWorkflow(responsesClient: responses)
              : null,
        );
        addTearDown(service.dispose);
        var lookups = 0;
        final remote = RemoteAssetService(
          client: MockClient((request) async {
            lookups++;
            expect(request.method, 'POST');
            expect(
              request.url.path,
              '/api/v1/apps/board_game_agent/rules/evidence/search',
            );
            expect(request.headers['Authorization'], isNull);
            expect(jsonDecode(request.body), {
              'game_id': 'exploding-kittens',
              'query': '2025 英文版？',
            });
            return _indexedEvidenceResponse();
          }),
          serviceOrigin: () => Uri.parse('https://example.test'),
          browser: true,
        );
        addTearDown(remote.dispose);
        final config = AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6');
        final game = _gameInfo(id: 'exploding-kittens');
        final answer = await service.generateReply(
          prompt: '2025 英文版？',
          language: AppLanguage.zhHans,
          game: game,
          answerMode: mode,
          useGlobalMode: global,
          useCurrentGameKnowledge: global,
          config: config,
          assetSourceConfigs: const [],
          remoteAssetService: remote,
          conversationHistory: const [],
        );
        final events = await service
            .streamReply(
              prompt: '2025 英文版？',
              language: AppLanguage.zhHans,
              game: game,
              answerMode: mode,
              useGlobalMode: global,
              useCurrentGameKnowledge: global,
              config: config,
              assetSourceConfigs: const [],
              remoteAssetService: remote,
              conversationHistory: const [],
            )
            .toList();
        expect(lookups, 2);
        expect(client.requestCount, useResponses ? 0 : 1);
        expect(client.streamRequestCount, useResponses ? 0 : 1);
        expect(responses.completeRequestCount, useResponses ? 1 : 0);
        for (final result in [answer, events.last.answer!]) {
          expect(result.source, AnswerSource.rulebook);
          expect(result.text, '合成答案');
          final citation = result.citations.single;
          expect(citation.edition, '2025 English');
          expect(citation.sourceId, 'original-test');
          expect(citation.page, 2);
          expect(citation.knowledgeReleaseId, '1' * 64);
          expect(citation.url, 'https://example.test/test.pdf#page=2');
        }
      },
    );
  }

  test(
    'missing pilot index makes no model or legacy knowledge request',
    () async {
      final client = _FakeAiClient();
      final service = BoardGameAiService(aiClient: client);
      addTearDown(service.dispose);
      var lookups = 0;
      final remote = RemoteAssetService(
        client: MockClient((request) async {
          lookups++;
          return http.Response('{"detail":"rule_evidence_unavailable"}', 503);
        }),
        serviceOrigin: () => Uri.parse('https://example.test'),
      );
      addTearDown(remote.dispose);
      final answer = await service.generateReply(
        prompt: '2025 英文版？',
        language: AppLanguage.zhHans,
        game: _gameInfo(id: 'exploding-kittens'),
        answerMode: AiAnswerMode.knowledgeOnly,
        useGlobalMode: true,
        useCurrentGameKnowledge: true,
        config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
        assetSourceConfigs: const [],
        remoteAssetService: remote,
        conversationHistory: const [],
      );
      expect(lookups, 1);
      expect(client.requestCount, 0);
      expect(answer.source, AnswerSource.insufficient);
      expect(answer.text, contains('暂不可用'));
    },
  );

  test(
    'explicit missing edition is reported without a model fallback',
    () async {
      final client = _FakeAiClient();
      final service = BoardGameAiService(aiClient: client);
      final remote = RemoteAssetService(
        client: MockClient(
          (_) async => http.Response('{"detail":"ruleset_unavailable"}', 422),
        ),
        serviceOrigin: () => Uri.parse('https://example.test'),
      );
      addTearDown(service.dispose);
      addTearDown(remote.dispose);
      final events = await service
          .streamReply(
            prompt: '2022 英文版，5 人局放回几张额外拆除牌？',
            language: AppLanguage.zhHans,
            game: _gameInfo(id: 'exploding-kittens'),
            answerMode: AiAnswerMode.knowledgeThenDirect,
            useGlobalMode: false,
            config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
            assetSourceConfigs: const [],
            remoteAssetService: remote,
            conversationHistory: const [],
          )
          .toList();
      expect(events.last.answer!.text, '当前知识库未收录你指定的规则印次。');
      expect(events.last.answer!.source, AnswerSource.insufficient);
      expect(client.streamRequestCount, 0);
    },
  );

  test('unbound global and other games keep legacy evidence', () async {
    final client = _FakeAiClient(
      responses: List.filled(
        2,
        const AiResponse(
          text: '{"status":"unknown","answer":"原链路"}',
          model: 'test-model',
        ),
      ),
    );
    final service = BoardGameAiService(aiClient: client);
    final remote = _FakeRemoteAssetService();
    addTearDown(service.dispose);
    addTearDown(remote.dispose);
    for (final global in [true, false]) {
      final result = await service.generateReply(
        prompt: '炸弹猫规则',
        language: AppLanguage.zhHans,
        game: _gameInfo(id: global ? 'exploding-kittens' : 'cabo'),
        answerMode: AiAnswerMode.knowledgeOnly,
        useGlobalMode: global,
        useCurrentGameKnowledge: !global,
        config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
        assetSourceConfigs: const [],
        remoteAssetService: remote,
        conversationHistory: const [],
      );
      expect(result.text, '原链路');
    }
    expect(remote.loadCount, 4);
  });

  test(
    'dedicated smart supplement labels fallback after one evidence lookup',
    () async {
      final responses = _FakeResponsesClient(
        responses: [
          const ResponsesResponse(text: '智能补充内容', model: 'test-model'),
          const ResponsesResponse(text: '流式智能补充内容', model: 'test-model'),
        ],
      );
      final service = BoardGameAiService(
        aiClient: _FakeAiClient(),
        responsesWorkflow: ResponsesRulesWorkflow(responsesClient: responses),
      );
      var lookups = 0;
      final remote = RemoteAssetService(
        client: MockClient((request) async {
          lookups++;
          expect(
            request.url.path,
            '/v1/apps/board_game_agent/rules/evidence/search',
          );
          return http.Response('{"detail":"rule_evidence_unavailable"}', 503);
        }),
        serviceOrigin: () => Uri.parse('https://example.test'),
      );
      addTearDown(service.dispose);
      addTearDown(remote.dispose);
      final game = _gameInfo(id: 'exploding-kittens');
      final config = AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6');
      final reply = await service.generateReply(
        prompt: '规则？',
        language: AppLanguage.zhHans,
        game: game,
        answerMode: AiAnswerMode.knowledgeThenDirect,
        useGlobalMode: false,
        config: config,
        assetSourceConfigs: const [],
        remoteAssetService: remote,
        conversationHistory: const [],
      );
      final events = await service
          .streamReply(
            prompt: '规则？',
            language: AppLanguage.zhHans,
            game: game,
            answerMode: AiAnswerMode.knowledgeThenDirect,
            useGlobalMode: false,
            config: config,
            assetSourceConfigs: const [],
            remoteAssetService: remote,
            conversationHistory: const [],
          )
          .toList();
      expect(lookups, 2);
      for (final result in [reply, events.last.answer!]) {
        expect(result.source, AnswerSource.generalAdvice);
        expect(result.text, startsWith('以下是智能补充，缺少已验证的规则依据。'));
        expect(result.citations, isEmpty);
      }
      expect(
        events.map((event) => event.delta).join(),
        events.last.answer!.text,
      );
    },
  );

  test('indexed answer discards unrecognized model citations', () async {
    const output =
        '{"status":"answered","evidence":["invented"],"answer":"未经引用的答案"}';
    final service = BoardGameAiService(
      aiClient: _FakeAiClient(
        streams: [
          [const AiStreamEvent(delta: output)],
        ],
      ),
    );
    final remote = RemoteAssetService(
      client: MockClient((_) async => _indexedEvidenceResponse()),
      serviceOrigin: () => Uri.parse('https://example.test'),
    );
    addTearDown(service.dispose);
    addTearDown(remote.dispose);
    final events = await service
        .streamReply(
          prompt: '规则？',
          language: AppLanguage.zhHans,
          game: _gameInfo(id: 'exploding-kittens'),
          answerMode: AiAnswerMode.knowledgeOnly,
          useGlobalMode: true,
          useCurrentGameKnowledge: true,
          config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
          assetSourceConfigs: const [],
          remoteAssetService: remote,
          conversationHistory: const [],
        )
        .toList();
    expect(events.map((event) => event.delta).join(), isNot(contains('未经引用')));
    expect(events.last.answer?.source, AnswerSource.insufficient);
    expect(events.last.answer?.citations, isEmpty);
  });

  test(
    'truncated indexed answer retains verified text, citation and progress',
    () async {
      const output =
          '{"status":"answered","evidence":["chunk-test"],"answer":"结束时计算总分';
      final service = BoardGameAiService(
        aiClient: _FakeAiClient(
          streams: [
            [const AiStreamEvent(delta: output)],
          ],
        ),
      );
      final remote = RemoteAssetService(
        client: MockClient((_) async => _indexedEvidenceResponse()),
        serviceOrigin: () => Uri.parse('https://example.test'),
      );
      addTearDown(service.dispose);
      addTearDown(remote.dispose);
      final events = await service
          .streamReply(
            prompt: '规则？',
            language: AppLanguage.zhHans,
            game: _gameInfo(id: 'exploding-kittens'),
            answerMode: AiAnswerMode.knowledgeOnly,
            useGlobalMode: true,
            useCurrentGameKnowledge: true,
            config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
            assetSourceConfigs: const [],
            remoteAssetService: remote,
            conversationHistory: const [],
          )
          .toList();
      expect(events.last.answer?.text, '结束时计算总分');
      expect(events.last.answer?.source, AnswerSource.rulebook);
      expect(events.last.answer?.citations.single.page, 2);
      expect(
        events
            .where((event) => event.status != null)
            .map((event) => event.status),
        ['searching_rules', 'evidence_found'],
      );
    },
  );

  test(
    'oversized published PDF falls back to relevant Markdown excerpts',
    () async {
      final model = _FakeAiClient();
      final remote = _OversizedRulebook();
      late String requestBody;
      final transport = MockClient((request) async {
        requestBody = utf8.decode(request.bodyBytes);
        final input = jsonDecode(requestBody) as Map<String, dynamic>;
        final ids = {'threadId': input['threadId'], 'runId': input['runId']};
        return http.Response(
          [
            {'type': 'RUN_STARTED', ...ids},
            {
              'type': 'TEXT_MESSAGE_CONTENT',
              'delta':
                  '{"status":"answered","evidence":["rule-1"],"answer":"按奖章计分。"}',
            },
            {'type': 'RUN_FINISHED', ...ids},
          ].map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      });
      final service = BoardGameAiService(
        aiClient: model,
        agentConversation: AgUiConversation(
          transport,
          openRankings: (_) async => RankingOpenResult.opened,
        ),
      );
      addTearDown(service.dispose);
      addTearDown(remote.dispose);
      final events = await service
          .streamReply(
            prompt: '紫色奖章如何计分？',
            language: AppLanguage.zhHans,
            game: _gameInfo(
              resources: const [
                GameResource(
                  id: 'pdf',
                  path: 'docs/rulebook_cn.pdf',
                  documentType: 'rulebook',
                  sourceClass: 'official',
                  origin: 'official',
                  language: 'zh',
                  edition: 'test',
                  status: 'available',
                  enabled: true,
                  aiEnabled: true,
                  priority: 1,
                  derivedFrom: [],
                  sourceUrl: null,
                  reviewStatus: 'verified',
                  notes: null,
                ),
              ],
            ),
            answerMode: AiAnswerMode.knowledgeOnly,
            useGlobalMode: false,
            config: AiApiConfig.defaultLoomex,
            assetSourceConfigs: [],
            remoteAssetService: remote,
            conversationHistory: [],
          )
          .toList();
      expect(remote.pdfReads, 1);
      expect(requestBody, contains('紫色奖章'));
      expect(events.last.answer?.text, '按奖章计分。');
      expect(events.last.answer?.citations.single.section, '结束计分');
      expect(
        events.last.answer?.citations.single.path,
        endsWith('rulebook_cn.md'),
      );
    },
  );

  test('connection probe uses a bounded timeout without retries', () async {
    final _FakeAiClient client = _FakeAiClient();
    final BoardGameAiService service = BoardGameAiService(aiClient: client);

    await service.checkConnection(
      AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6-sol'),
    );

    expect(client.lastCheckEndpoint?.timeout, const Duration(seconds: 20));
    expect(
      client.lastCheckEndpoint?.connectTimeout,
      const Duration(seconds: 8),
    );
    expect(client.lastCheckEndpoint?.retryPolicy.maxRetries, 0);
  });

  test('rejects an older model before any AI request', () async {
    final _FakeAiClient client = _FakeAiClient(responses: const <AiResponse>[]);
    final BoardGameAiService service = BoardGameAiService(aiClient: client);

    await expectLater(
      service.generateReply(
        prompt: '你好',
        language: AppLanguage.zhHans,
        game: _gameInfo(),
        answerMode: AiAnswerMode.knowledgeThenDirect,
        useGlobalMode: true,
        config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.5'),
        assetSourceConfigs: const <AssetSourceConfig>[],
        remoteAssetService: _FakeRemoteAssetService(),
        conversationHistory: const <ChatMessage>[],
      ),
      throwsStateError,
    );
    expect(client.requestCount, 0);
  });

  test(
    'knowledge-only mode returns unknown when knowledge pass says unknown',
    () async {
      final _FakeAiClient client = _FakeAiClient(
        responses: <AiResponse>[
          const AiResponse(
            text: '{"status":"unknown","answer":"当前知识库没有足够信息回答这个问题。"}',
            model: 'test-model',
          ),
        ],
      );
      final BoardGameAiService service = BoardGameAiService(aiClient: client);

      final BoardGameAiAnswer reply = await service.generateReply(
        prompt: '这款桌游支持几个人玩合作模式？',
        language: AppLanguage.zhHans,
        game: _gameInfo(),
        answerMode: AiAnswerMode.knowledgeOnly,
        useGlobalMode: false,
        config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
        assetSourceConfigs: const <AssetSourceConfig>[],
        remoteAssetService: _FakeRemoteAssetService(),
        conversationHistory: const <ChatMessage>[],
      );

      expect(reply.text, '当前知识库没有足够信息回答这个问题。');
      expect(reply.source, AnswerSource.insufficient);
      expect(client.requestCount, 1);
    },
  );

  test(
    'smart supplement mode falls back to direct answer after unknown',
    () async {
      final _FakeAiClient client = _FakeAiClient(
        responses: <AiResponse>[
          const AiResponse(
            text: '{"status":"unknown","answer":"当前知识库没有足够信息回答这个问题。"}',
            model: 'test-model',
          ),
          const AiResponse(text: '这款游戏通常以竞争为主，不是合作玩法。', model: 'test-model'),
        ],
      );
      final BoardGameAiService service = BoardGameAiService(aiClient: client);

      final BoardGameAiAnswer reply = await service.generateReply(
        prompt: '这款桌游支持几个人玩合作模式？',
        language: AppLanguage.zhHans,
        game: _gameInfo(),
        answerMode: AiAnswerMode.knowledgeThenDirect,
        useGlobalMode: false,
        config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
        assetSourceConfigs: const <AssetSourceConfig>[],
        remoteAssetService: _FakeRemoteAssetService(),
        conversationHistory: const <ChatMessage>[],
      );

      expect(reply.text, '这款游戏通常以竞争为主，不是合作玩法。');
      expect(reply.source, AnswerSource.generalAdvice);
      expect(client.requestCount, 2);
    },
  );

  test(
    'smart supplement answers ordinary questions without loading game knowledge',
    () async {
      final _FakeAiClient client = _FakeAiClient(
        responses: <AiResponse>[
          const AiResponse(text: '你好，我可以帮你解答问题。', model: 'test-model'),
        ],
      );
      final _FakeRemoteAssetService remote = _FakeRemoteAssetService();
      final BoardGameAiService service = BoardGameAiService(aiClient: client);

      final BoardGameAiAnswer reply = await service.generateReply(
        prompt: '你好，你能做什么？',
        language: AppLanguage.zhHans,
        game: _gameInfo(),
        answerMode: AiAnswerMode.knowledgeThenDirect,
        useGlobalMode: true,
        config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
        assetSourceConfigs: const <AssetSourceConfig>[],
        remoteAssetService: remote,
        conversationHistory: const <ChatMessage>[],
      );

      expect(reply.text, '你好，我可以帮你解答问题。');
      expect(reply.source, AnswerSource.generalAdvice);
      expect(client.requestCount, 1);
      expect(remote.loadCount, 0);
    },
  );

  test('classifies an ambiguous legacy prompt before general chat', () async {
    final _FakeAiClient client = _FakeAiClient(
      responses: <AiResponse>[
        const AiResponse(
          text: '{"route":"general","confidence":"high"}',
          model: 'test-model',
        ),
        const AiResponse(text: '分类后的普通回答', model: 'test-model'),
      ],
    );
    final _FakeRemoteAssetService remote = _FakeRemoteAssetService();
    final BoardGameAiService service = BoardGameAiService(aiClient: client);

    final BoardGameAiAnswer reply = await service.generateReply(
      prompt: '你最近怎么样？',
      language: AppLanguage.zhHans,
      game: _gameInfo(),
      answerMode: AiAnswerMode.knowledgeThenDirect,
      useGlobalMode: true,
      config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
      assetSourceConfigs: const <AssetSourceConfig>[],
      remoteAssetService: remote,
      conversationHistory: const <ChatMessage>[],
    );

    expect(reply.text, '分类后的普通回答');
    expect(reply.source, AnswerSource.generalAdvice);
    expect(client.requestCount, 2);
    expect(remote.loadCount, 0);
  });

  test('knowledge answer returns rulebook source and matched evidence', () async {
    final _FakeAiClient client = _FakeAiClient(
      responses: <AiResponse>[
        const AiResponse(
          text:
              '{"status":"answered","answer":"Cabo 是竞争类游戏。","evidence":["faq_cn.md"]}',
          model: 'test-model',
        ),
      ],
    );
    final BoardGameAiService service = BoardGameAiService(aiClient: client);

    final BoardGameAiAnswer reply = await service.generateReply(
      prompt: 'Cabo 是合作游戏吗？',
      language: AppLanguage.zhHans,
      game: _gameInfo(),
      answerMode: AiAnswerMode.knowledgeOnly,
      useGlobalMode: false,
      config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
      assetSourceConfigs: const <AssetSourceConfig>[],
      remoteAssetService: _FakeRemoteAssetService(),
      conversationHistory: const <ChatMessage>[],
    );

    expect(reply.source, AnswerSource.rulebook);
    expect(reply.text, 'Cabo 是竞争类游戏。');
    expect(reply.evidence, hasLength(1));
    expect(reply.evidence.single.sourceName, 'faq_cn.md');
  });

  test(
    'streaming knowledge answer emits visible deltas and provenance',
    () async {
      final _FakeAiClient client = _FakeAiClient(
        streams: <List<AiStreamEvent>>[
          <AiStreamEvent>[
            const AiStreamEvent(delta: '{"status":"answered","answer":"Cabo '),
            const AiStreamEvent(delta: '是竞争类游戏。","evidence":["faq_cn.md"]}'),
          ],
        ],
      );
      final BoardGameAiService service = BoardGameAiService(aiClient: client);

      final List<BoardGameAiStreamEvent> events = await service
          .streamReply(
            prompt: 'Cabo 是合作游戏吗？',
            language: AppLanguage.zhHans,
            game: _gameInfo(),
            answerMode: AiAnswerMode.knowledgeOnly,
            useGlobalMode: false,
            config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
            assetSourceConfigs: const <AssetSourceConfig>[],
            remoteAssetService: _FakeRemoteAssetService(),
            conversationHistory: const <ChatMessage>[],
          )
          .toList();

      expect(events.map((event) => event.delta).join(), 'Cabo 是竞争类游戏。');
      expect(events.last.isDone, isTrue);
      expect(events.last.answer?.source, AnswerSource.rulebook);
      expect(events.last.answer?.evidence.single.sourceName, 'faq_cn.md');
    },
  );

  test(
    'streaming smart supplement falls back after knowledge stream is unknown',
    () async {
      final _FakeAiClient client = _FakeAiClient(
        streams: <List<AiStreamEvent>>[
          <AiStreamEvent>[const AiStreamEvent(delta: '{"status":"unknown"}')],
          <AiStreamEvent>[
            const AiStreamEvent(delta: '这款游戏通常以竞争为主'),
            const AiStreamEvent(delta: '，不是合作玩法。'),
          ],
        ],
      );
      final BoardGameAiService service = BoardGameAiService(aiClient: client);

      final List<BoardGameAiStreamEvent> events = await service
          .streamReply(
            prompt: '这款桌游支持几个人玩合作模式？',
            language: AppLanguage.zhHans,
            game: _gameInfo(),
            answerMode: AiAnswerMode.knowledgeThenDirect,
            useGlobalMode: false,
            config: AiApiConfig.defaultOpenAi.copyWith(model: 'gpt-5.6'),
            assetSourceConfigs: const <AssetSourceConfig>[],
            remoteAssetService: _FakeRemoteAssetService(),
            conversationHistory: const <ChatMessage>[],
          )
          .toList();

      expect(events.map((event) => event.delta).join(), '这款游戏通常以竞争为主，不是合作玩法。');
      expect(events.last.answer?.source, AnswerSource.generalAdvice);
      expect(client.streamRequestCount, 2);
    },
  );

  test('custom provider uses the Responses API workflow', () async {
    final _FakeResponsesClient responsesClient = _FakeResponsesClient(
      responses: <ResponsesResponse>[
        ResponsesResponse(
          text:
              '{"status":"answered","answer":"自定义 Responses 回答","sourceIds":["cabo-knowledge-0"]}',
          model: 'test-model',
        ),
      ],
    );
    final _FakeAiClient chatClient = _FakeAiClient();
    final BoardGameAiService service = BoardGameAiService(
      aiClient: chatClient,
      responsesWorkflow: ResponsesRulesWorkflow(
        responsesClient: responsesClient,
      ),
    );

    final BoardGameAiAnswer answer = await service.generateReply(
      prompt: '这款游戏怎么开始？',
      language: AppLanguage.zhHans,
      game: _gameInfo(),
      answerMode: AiAnswerMode.knowledgeOnly,
      useGlobalMode: false,
      config: const AiApiConfig(
        name: '自定义服务商',
        baseUrl: 'https://example.test/v1',
        apiKey: 'test-key',
        model: 'gpt-5.6',
        apiKeyHeader: 'Authorization',
      ),
      assetSourceConfigs: const <AssetSourceConfig>[],
      remoteAssetService: _FakeResponsesRemoteAssetService(),
      conversationHistory: const <ChatMessage>[],
    );

    expect(answer.text, '自定义 Responses 回答');
    expect(answer.source, AnswerSource.official);
    expect(responsesClient.completeRequestCount, 1);
    expect(chatClient.requestCount, 0);
  });
}

http.Response _indexedEvidenceResponse() => http.Response(
  jsonEncode({
    'protocol': 1,
    'game_id': 'exploding-kittens',
    'release_id': '1' * 64,
    'matches': [
      {
        'id': 'chunk-test',
        'content': 'A synthetic excerpt.',
        'edition_ids': ['test-edition'],
        'revisions': [
          {'id': 'test-revision', 'label': '2025 English'},
        ],
        'sources': [
          {
            'source_id': 'original-test',
            'title': 'Synthetic PDF',
            'url': 'https://example.test/test.pdf',
            'language': 'en',
            'page': 2,
            'file_sha256': '2' * 64,
          },
        ],
      },
    ],
  }),
  200,
);

GameInfo _gameInfo({
  String id = 'cabo',
  List<GameResource> resources = const [],
}) {
  return GameInfo(
    id: id,
    resources: resources,
    slug: 'cabo',
    title: 'Cabo',
    subtitle: 'Cabo',
    coverAssetPath: 'assets/games/cabo/images/cover.jpg',
    bannerAssetPath: 'assets/games/cabo/images/background.jpg',
    cardAccent: 0xFFCC6A2F,
    score: '7.0',
    scoreCountLabel: 'test',
    releaseYear: '2010',
    categoryLine: '竞争 / 记忆 / 卡牌',
    learningDifficulty: '3/10',
    perPlayerTime: '15-30 分钟',
    setupTime: '2 分钟',
    languageRequirement: '低',
    supportedPlayers: const <int>[2, 3, 4, 5],
    recommendedPlayer: 4,
    rankBadges: const <String>['2-5 人'],
    rulebookAssetPath: 'assets/games/cabo/docs/local/knowledge/rulebook_cn.md',
    faqAssetPath: 'assets/games/cabo/docs/local/knowledge/faq_cn.md',
    knowledgeAssetPaths: const <String>[
      'assets/games/cabo/docs/local/knowledge/rulebook_cn.md',
      'assets/games/cabo/docs/local/knowledge/faq_cn.md',
    ],
    heroTagline: '记住低分牌。',
    assistantIntro: '《Cabo》是一款节奏很快的记忆与推理卡牌游戏。',
    summary: '一款轻量记忆卡牌游戏。',
    mentorPitch: '适合边玩边问。',
    playTime: '15-30 分钟',
    playerCount: '2-5 人',
    complexity: '轻',
    roundFlow: const <String>['每位玩家有 4 张盖牌。', '轮到你时抽牌、替换或宣告 Cabo。'],
    assistantSkills: const <String>['解释 Cabo 宣告和配对规则'],
    quickPrompts: const <String>['喊 Cabo 后其他玩家还会行动吗？'],
  );
}

class _FakeAiClient implements AiClient {
  _FakeAiClient({
    List<AiResponse> responses = const <AiResponse>[],
    List<List<AiStreamEvent>> streams = const <List<AiStreamEvent>>[],
  }) : _responses = List<AiResponse>.from(responses),
       _streams = List<List<AiStreamEvent>>.from(streams);

  final List<AiResponse> _responses;
  final List<List<AiStreamEvent>> _streams;
  int requestCount = 0;
  int streamRequestCount = 0;
  AiEndpointConfig? lastCheckEndpoint;

  @override
  Future<List<AiModel>> listModels(AiEndpointConfig endpoint) async {
    return const <AiModel>[AiModel(id: 'test-model')];
  }

  @override
  Future<AiResponse> complete(AiRequest request) async {
    if (_responses.isEmpty) {
      throw StateError('No fake AI response is available.');
    }
    requestCount += 1;
    return _responses.removeAt(0);
  }

  @override
  Future<AiHealthResult> check(AiEndpointConfig endpoint) async {
    lastCheckEndpoint = endpoint;
    return const AiHealthResult(
      success: true,
      message: 'ok',
      latency: Duration.zero,
      model: 'test-model',
    );
  }

  @override
  void close() {}

  @override
  Stream<AiStreamEvent> stream(
    AiRequest request, {
    Future<void>? abortTrigger,
  }) {
    streamRequestCount += 1;
    if (_streams.isEmpty) {
      return const Stream<AiStreamEvent>.empty();
    }
    return Stream<AiStreamEvent>.fromIterable(_streams.removeAt(0));
  }
}

class _FakeResponsesClient implements ResponsesAiClient {
  _FakeResponsesClient({required this.responses});

  final List<ResponsesResponse> responses;
  int completeRequestCount = 0;

  @override
  Future<ResponsesResponse> complete(
    ResponsesRequest request, {
    Future<void>? abortTrigger,
  }) async {
    completeRequestCount += 1;
    return responses.removeAt(0);
  }

  @override
  Stream<ResponsesStreamEvent> stream(
    ResponsesRequest request, {
    Future<void>? abortTrigger,
  }) async* {
    yield ResponsesStreamEvent.completed(responses.removeAt(0));
  }

  @override
  void close() {}
}

class _FakeRemoteAssetService extends RemoteAssetService {
  _FakeRemoteAssetService() : super(client: http.Client());

  int loadCount = 0;

  @override
  Future<String?> loadTextFromAny({
    required List<AssetSourceConfig> sources,
    required List<String> remotePaths,
  }) async {
    loadCount += 1;
    return '# Cabo test knowledge\nCabo is a competitive card game.';
  }
}

class _FakeResponsesRemoteAssetService extends RemoteAssetService {
  _FakeResponsesRemoteAssetService() : super(client: http.Client());

  @override
  Future<List<int>?> loadBytes({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    int maxBytes = 64 * 1024 * 1024,
    Duration? timeout,
    Future<void>? abortTrigger,
  }) async => utf8.encode('# Cabo 官方规则\n游戏开始时每位玩家获得四张牌。');
}

class _OversizedRulebook extends _FakeRemoteAssetService {
  int pdfReads = 0;
  @override
  bool get accessAllowed => true;
  @override
  Future<List<int>?> loadBytes({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    int maxBytes = 64 * 1024 * 1024,
    Duration? timeout,
    Future<void>? abortTrigger,
  }) async {
    pdfReads++;
    throw StateError('request_too_large');
  }

  @override
  Future<String?> loadTextFromAny({
    required List<AssetSourceConfig> sources,
    required List<String> remotePaths,
  }) async => remotePaths.single.endsWith('rulebook_cn.md')
      ? '# 结束计分\n紫色奖章每枚三分。'
      : null;
}
