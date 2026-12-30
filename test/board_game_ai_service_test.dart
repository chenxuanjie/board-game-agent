import 'ag_ui_conversation_test.dart' as frames show sse;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:board_game_agent/features/assistant/services/game_expansions.dart';
import 'package:crypto/crypto.dart';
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
import 'package:board_game_agent/features/assistant/services/board_game_prompt_builder.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_conversation.dart';
import 'package:board_game_agent/features/assistant/services/app_write_tools.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/assistant/services/responses_rules_workflow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  for (final scenario in <String, List<String>>{
    'same printing follow-up': ['base', 'base'],
    'switch printing': ['base', 'reprint', 'base'],
    'ask about A without enabling': ['compare', 'base'],
    'enable A, hypothetical exclusion, return, disable': [
      'compare',
      'base',
      'enable',
      'exclude',
      'active',
      'disable',
      'base',
    ],
    'isolate games': ['enable', 'other', 'active'],
  }.entries) {
    test('AG-UI multi-turn replay: ${scenario.key}', () async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final game = _gameInfo(
        expansions: [
          GameExpansion.fromMap({
            'expansion_id': 'A',
            'titles': {'en': 'A'},
          }),
        ],
      );
      var version = 0;
      var active = false;
      var index = 0;
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Map;
        final step = scenario.value[index];
        final other = step == 'other';
        final edition = other ? 'other' : game.id;

        if (body['resume'] == null) {
          final options = body['options'] as Map;
          expect(options['edition_id'], edition);
          expect(
            options['enabled_expansion_ids'] ?? [],
            active && !other ? ['A'] : [],
          );
          expect(options['configuration_version'] ?? 0, other ? 0 : version);
          expect(
            jsonEncode(body['tools']),
            isNot(contains('set_game_expansions')),
          );
        } else {
          fail('No client tool may change the configuration');
        }
        final ids = [
          other
              ? 'other'
              : step == 'reprint'
              ? 'second'
              : active
              ? 'A'
              : 'base',
        ];
        final refs = [
          for (final id in ids)
            {
              'evidenceId': '$index-$id',
              'sourceId': id,
              'sourceType': 'rulebook',
              'publicationRevision': 7,
            },
        ];
        return frames.sse(body, [
          for (final name in [
            'search_game_rules',
            'finalize_rule_evidence',
          ]) ...[
            {
              'type': 'TOOL_CALL_START',
              'toolCallId': name,
              'toolCallName': name,
            },
            {
              'type': 'TOOL_CALL_RESULT',
              'toolCallId': name,
              'content': jsonEncode({
                'status': 'succeeded',
                'code': name == 'search_game_rules'
                    ? 'rule_evidence'
                    : 'rule_evidence_finalized',
                'data': {
                  'citations': refs,
                  'answerStatus': 'answered',
                  'publicationRevision': 7,
                  'usedEvidenceIds': refs.map((r) => r['evidenceId']).toList(),
                },
              }),
            },
          ],
          {'type': 'TEXT_MESSAGE_CONTENT', 'delta': step},
        ]);
      });
      final agent = AgUiConversation(
        client,
        openRankings: (_) async => RankingOpenResult.unavailable,
      );
      addTearDown(agent.close);
      for (final step in scenario.value) {
        final selected = step == 'other' ? _gameInfo(id: 'other') : game;
        if (step == 'enable' || step == 'disable') {
          final config = GameExpansions(game, 'chat');
          active = step == 'enable';
          final saved = await config.save({
            'session_id': config.session,
            'edition_id': game.id,
            'configuration_version': version,
            'enabled_expansion_ids': active ? ['A'] : [],
          });
          expect(saved['status'], 'succeeded');
          version++;
        }
        final result = await agent
            .stream(
              conversation: 'chat',
              messageId: 'm$index',
              prompt: step,
              language: AppLanguage.en,
              abortTrigger: null,
              game: selected,
              options: {
                'edition_id': selected.id,
                'answer_mode': 'official_only',
              },
            )
            .last;
        expect(result.answer?.text, step);
        expect(result.answer!.citations.map((r) => r.sourceId), switch (step) {
          'exclude' || 'enable' || 'active' => ['A'],
          'other' => ['other'],
          'reprint' => ['second'],
          _ => ['base'],
        });
        index++;
      }
    });
  }

  test(
    'Consultations, duplicates, delayed actions and game switches preserve the active selection',
    () async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final game = _gameInfo(
        expansions: [
          GameExpansion.fromMap({
            'expansion_id': 'A',
            'titles': {'en': 'A'},
          }),
        ],
      );
      final config = GameExpansions(game, 'session');
      final args = {
        'session_id': config.session,
        'edition_id': game.id,
        'configuration_version': 0,
        'enabled_expansion_ids': ['A'],
      };
      expect(config.resolve(['A']), ['A']);
      expect((await config.load()).ids, isEmpty);
      expect(
        (await config.save(args, current: () => false))['status'],
        'failed',
      );
      expect((await config.load()).ids, isEmpty);
      expect((await config.save(args))['status'], 'succeeded');
      expect((await config.save(args))['code'], 'stale_configuration');
      expect(config.resolve([]), isEmpty);
      expect((await config.load()).ids, ['A']);
      expect((await GameExpansions(game, 'other').load()).ids, isEmpty);
      expect(
        (await GameExpansions(_gameInfo(id: 'other'), 'session').load()).ids,
        isEmpty,
      );
      expect((await GameExpansions(game, 'session').load()).version, 1);
      final working = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance = null;
      expect(
        (await config.save({
          ...args,
          'configuration_version': 1,
          'enabled_expansion_ids': [],
        }))['code'],
        'save_failed',
      );
      SharedPreferencesAsyncPlatform.instance = working;
      expect((await config.load()).ids, ['A']);
    },
  );

  test(
    'Expansion dependencies close transitively and mutually exclusive selections fail',
    () {
      final game = _gameInfo(
        expansions: [
          for (final id in ['A', 'B', 'C', 'D'])
            GameExpansion.fromMap({
              'expansion_id': id,
              'titles': {'en': id},
              if (id == 'B') 'requires': ['A'],
              if (id == 'C') 'requires': ['B'],
              if (id == 'D') 'incompatible_with': ['A'],
            }),
        ],
      );
      final scope = GameExpansions(game, 'thread');
      expect(scope.resolve(['C']), ['A', 'B', 'C']);
      expect(() => scope.resolve(['C', 'D']), throwsFormatException);
      expect(() => scope.resolve(['unknown']), throwsFormatException);
      expect(scope.session, isNot(GameExpansions(game, 'other').session));
    },
  );
  test(
    'Pinned reference requests original revision and rejects replacement bytes',
    () async {
      final bytes = utf8.encode('%PDF-1.5');
      final digest = sha256.convert(bytes).toString();
      var changed = false;
      final service = RemoteAssetService(
        serviceOrigin: () => Uri.parse('https://example.test'),
        client: MockClient((request) async {
          expect(request.url.queryParameters, {
            'version': digest,
            'publication_revision': '7',
          });
          expect(request.url.pathSegments, contains('cabo:source:en'));
          return http.Response.bytes(changed ? [1, 2] : bytes, 200);
        }),
      );
      expect(await service.publishedBytes('cabo:source:en', 7, digest), bytes);
      changed = true;
      await expectLater(
        service.publishedBytes('cabo:source:en', 7, digest),
        throwsStateError,
      );
    },
  );

  test(
    'BoardGamePromptBuilder English instructions request English and omit trailing source lists',
    () {
      final builder = BoardGamePromptBuilder();
      final game = _gameInfo();
      final doc = builder.buildResponsesDocumentInstructions(
        language: AppLanguage.en,
        game: game,
        sourceLabel: 'official rules',
        sourceIds: const ['s1'],
      );
      final web = builder.buildResponsesWebInstructions(
        language: AppLanguage.en,
        game: game,
      );
      final knowledge = builder.buildResponsesKnowledgeInstructions(
        language: AppLanguage.en,
        game: game,
        useGlobalMode: false,
      );
      for (final prompt in [doc, web, knowledge]) {
        expect(prompt, contains('in English'));
        expect(prompt, isNot(contains('in Chinese')));
        expect(prompt, contains('source lists out of the answer body'));
      }
      final zhDoc = builder.buildResponsesDocumentInstructions(
        language: AppLanguage.zhHans,
        game: game,
        sourceLabel: '官方规则',
        sourceIds: const ['s1'],
      );
      expect(zhDoc, contains('避免写原始 .md/.pdf 文件名或在末尾罗列参考来源'));
    },
  );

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
            if (input['options']['force_web_search'] == true) ...[
              {
                'type': 'TOOL_CALL_START',
                'toolCallId': 'web',
                'toolCallName': 'general_web_search',
              },
              {'type': 'TOOL_CALL_END', 'toolCallId': 'web'},
              {
                'type': 'TOOL_CALL_RESULT',
                'toolCallId': 'web',
                'content': jsonEncode({
                  'status': 'succeeded',
                  'code': 'public_web',
                  'data': {
                    'citations': [
                      {'url': 'https://example.org/news', 'title': 'News'},
                    ],
                  },
                }),
              },
            ],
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
      Future<void> send(bool bound) async {
        final answer = await service.generateReply(
          useCurrentGameKnowledge: bound,
          prompt: bound ? '联网搜索：新动态' : 'A prompt',
          language: AppLanguage.en,
          game: _gameInfo(),
          answerMode: AiAnswerMode.smartSupplement,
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
        expect(
          answer.source,
          bound ? AnswerSource.web : AnswerSource.generalAdvice,
        );
        if (bound) {
          expect(answer.citations.single.permalink, 'https://example.org/news');
        }
      }

      await send(false);
      expect(calls.single['options'], {
        'model': 'gpt-6.1-terra',
        'effort': 'medium',
        'tier': 'fast',
        'answer_mode': 'smart_supplement',
        'assistant_scope': 'global',
      });
      await send(true);
      expect(calls.last['options'], {
        ...calls.first['options'] as Map,
        'edition_id': _gameInfo().id,
        'force_web_search': true,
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
        answerMode: AiAnswerMode.smartSupplement,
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
        answerMode: AiAnswerMode.libraryAll,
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
        answerMode: AiAnswerMode.smartSupplement,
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
        answerMode: AiAnswerMode.smartSupplement,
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
      answerMode: AiAnswerMode.smartSupplement,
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
      answerMode: AiAnswerMode.libraryAll,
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
            answerMode: AiAnswerMode.libraryAll,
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
            answerMode: AiAnswerMode.smartSupplement,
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

  test(
    'custom provider directs scoped rule questions to account mode without sending',
    () async {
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
        answerMode: AiAnswerMode.libraryAll,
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

      expect(answer.text, contains('账号服务'));
      expect(answer.source, AnswerSource.insufficient);
      expect(responsesClient.completeRequestCount, 0);
      expect(chatClient.requestCount, 0);
    },
  );
}

GameInfo _gameInfo({
  String id = 'cabo',
  List<GameResource> resources = const [],
  List<GameExpansion> expansions = const [],
}) {
  return GameInfo(
    id: id,
    resources: resources,
    expansions: expansions,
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
