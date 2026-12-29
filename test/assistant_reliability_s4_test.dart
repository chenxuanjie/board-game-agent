import 'dart:async';
import 'dart:convert';

import 'package:app_ai_assistant/model_access.dart' show AiModel;
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_run.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_conversation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/assistant_history_filter.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/assistant/state/assistant_turn_diagnostics.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';
import 'support/workspace_fixture.dart';

class _ControlledClock {
  DateTime now = DateTime.utc(2026, 12, 17, 1, 0, 0);
  Duration mono = Duration.zero;

  late final AssistantClock clock = AssistantClock(
    utcNow: () => now,
    monotonicElapsed: () => mono,
  );

  void setSeconds(int seconds) {
    now = DateTime.utc(2026, 12, 17, 1, 0, 0).add(Duration(seconds: seconds));
    mono = Duration(seconds: seconds);
  }
}

class _RecordingTts extends TtsService {
  final List<String> spoken = <String>[];

  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize(AppLanguage language) async {}

  @override
  Future<void> setLanguage(AppLanguage language) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
  }

  @override
  Future<void> stop() async {}
}

class _MemoryConversationStore extends ConversationStore {
  _MemoryConversationStore() : super(browserStorage: true);
  String? stored;

  @override
  ConversationStore forIdentityScope(
    String? userId, {
    BoardPersonalStore? store,
  }) => this;

  @override
  Future<String?> load() async => stored;

  @override
  Future<void> save(String payload) async {
    stored = payload;
  }
}

class _RecordedRequest {
  _RecordedRequest({required this.prompt, required this.controller});

  final String prompt;
  final StreamController<BoardGameAiStreamEvent> controller;
}

class _ScriptedAiService extends Fake implements AiService {
  final List<_RecordedRequest> requests = <_RecordedRequest>[];

  @override
  Future<List<AiModel>> listModels(AiApiConfig config) async =>
      const <AiModel>[];

  @override
  void dispose() {}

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
  }) {
    final controller = StreamController<BoardGameAiStreamEvent>();
    requests.add(_RecordedRequest(prompt: prompt, controller: controller));
    return controller.stream;
  }
}

Map<String, Object?> _citation(String id, {int page = 2}) => <String, Object?>{
  'evidenceId': id,
  'sourceId': 'source-$id',
  'sourceType': 'rulebook',
  'publicationRevision': 7,
  'page': page,
};

List<Map<String, Object?>> _toolFrames(
  String name,
  String callId,
  String code,
  Map<String, Object?> data,
) => <Map<String, Object?>>[
  <String, Object?>{
    'type': 'TOOL_CALL_START',
    'toolCallId': callId,
    'toolCallName': name,
  },
  <String, Object?>{'type': 'TOOL_CALL_END', 'toolCallId': callId},
  <String, Object?>{
    'type': 'TOOL_CALL_RESULT',
    'toolCallId': callId,
    'content': jsonEncode(<String, Object?>{
      'status': 'succeeded',
      'code': code,
      'data': data,
    }),
  },
];

http.StreamedResponse _streamFrames(List<Map<String, Object?>> frames) =>
    http.StreamedResponse(
      Stream<List<int>>.fromIterable(
        frames.map((f) => utf8.encode('data: ${jsonEncode(f)}\n\n')),
      ),
      200,
      headers: const <String, String>{
        'content-type': 'text/event-stream; charset=utf-8',
      },
    );

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  group('S4 Bug 04 · AgUiConversation capability header, gating & markers', () {
    test(
      'sends x-agent-capabilities when enabled, suppresses pre-confirmation deltas, strips cross-chunk citation markers, and reconciles with replaceDraft=true',
      () async {
        final seenCaps = <String?>[];
        final client = MockClient.streaming((request, bodyStream) async {
          seenCaps.add(request.headers['x-agent-capabilities']);
          final payload =
              jsonDecode(await bodyStream.bytesToString())
                  as Map<String, dynamic>;
          final scope = <String, Object?>{
            'threadId': payload['threadId'],
            'runId': payload['runId'],
          };
          final isConflict = payload['messages'].first['content'] == 'conflict';
          final used = isConflict
              ? const <String>['E01', 'E02']
              : const <String>['E01'];
          return _streamFrames(<Map<String, Object?>>[
            <String, Object?>{'type': 'RUN_STARTED', ...scope},
            ..._toolFrames('search_game_rules', 's1', 'rule_evidence', {
              'citations': [
                _citation('E01', page: 2),
                _citation('E02', page: 5),
              ],
            }),
            // Buggy-server pre-confirmation delta must be dropped completely.
            const <String, Object?>{
              'type': 'TEXT_MESSAGE_CONTENT',
              'delta': '未确认的泄露草稿',
            },
            ..._toolFrames(
              'finalize_rule_evidence',
              'f1',
              'rule_evidence_finalized',
              {
                'answerStatus': isConflict ? 'conflict' : 'answered',
                'publicationRevision': 7,
                'usedEvidenceIds': used,
                'citations': [
                  _citation('E01', page: 2),
                  if (isConflict) _citation('E02', page: 5),
                ],
              },
            ),
            const <String, Object?>{
              'type': 'TEXT_MESSAGE_CONTENT',
              'delta': '攻击牌会跳过摸牌\uE200ci',
            },
            const <String, Object?>{
              'type': 'TEXT_MESSAGE_CONTENT',
              'delta': 'te\uE202E01\uE201 并且 [[E',
            },
            const <String, Object?>{
              'type': 'TEXT_MESSAGE_CONTENT',
              'delta': '01]] 让下家连走两回合 [2人局]。',
            },
            <String, Object?>{'type': 'RUN_FINISHED', ...scope},
          ]);
        });

        final enabled = AgUiConversation(
          client,
          openRankings: (_) async => RankingOpenResult.unavailable,
        );
        addTearDown(enabled.close);

        final answeredEvents = await enabled
            .stream(
              conversation: 'u:c1',
              messageId: 'm1',
              prompt: 'attack',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();
        final joinedDeltas = answeredEvents.map((e) => e.delta).join();
        expect(joinedDeltas, isNot(contains('未确认')));
        expect(joinedDeltas, isNot(contains('\uE200')));
        expect(joinedDeltas, isNot(contains('cite')));
        expect(joinedDeltas, isNot(contains('[[E')));
        expect(joinedDeltas, '攻击牌会跳过摸牌 并且 让下家连走两回合 [2人局]。');
        expect(answeredEvents.last.isDone, isTrue);
        expect(answeredEvents.last.replaceDraft, isTrue);
        expect(answeredEvents.last.answer?.text, joinedDeltas);
        expect(answeredEvents.last.answer?.source, AnswerSource.rulebook);
        expect(
          answeredEvents.last.answer?.citations.map((c) => c.evidenceId),
          const <String>['E01'],
        );

        final conflictEvents = await enabled
            .stream(
              conversation: 'u:c2',
              messageId: 'm2',
              prompt: 'conflict',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();
        expect(conflictEvents.last.replaceDraft, isTrue);
        expect(conflictEvents.last.answer?.source, AnswerSource.insufficient);
        expect(
          conflictEvents.last.answer?.text,
          '**规则存在冲突**\n\n攻击牌会跳过摸牌 并且 让下家连走两回合 [2人局]。',
        );

        final disabled = AgUiConversation(
          client,
          openRankings: (_) async => RankingOpenResult.unavailable,
          streamFinalAnswer: false,
          inlineCitations: false,
        );
        addTearDown(disabled.close);
        await disabled
            .stream(
              conversation: 'u:c3',
              messageId: 'm3',
              prompt: 'attack',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();

        expect(seenCaps, const <String?>[
          'stream-final-answer,inline-citations',
          'stream-final-answer,inline-citations',
          null,
        ]);
      },
    );

    test(
      'retries rejected HTTP requests and keeps sanitized model failures',
      () async {
        var posts = 0;
        final client = MockClient.streaming((request, bodyStream) async {
          if (request.method != 'POST' ||
              request.url.path.endsWith('/cancel')) {
            return http.StreamedResponse(const Stream.empty(), 204);
          }
          final payload = jsonDecode(await bodyStream.bytesToString());
          if (++posts < 3) {
            return http.StreamedResponse(const Stream.empty(), 503);
          }
          return _streamFrames([
            {
              'type': 'RUN_STARTED',
              'threadId': payload['threadId'],
              'runId': payload['runId'],
            },
            {
              'type': 'CUSTOM',
              'name': 'model_retry',
              'value': {'attempt': 1, 'reason': 'http_502'},
            },
            {
              'type': 'RUN_ERROR',
              'code': 'agent_run_failed',
              'reason': 'context_length_exceeded',
              'message': 'private',
            },
          ]);
        });
        final conversation = AgUiConversation(
          client,
          openRankings: (_) async => RankingOpenResult.unavailable,
        );
        addTearDown(conversation.close);
        final events = await conversation
            .stream(
              conversation: 'retry',
              messageId: 'retry-m',
              prompt: 'hi',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();
        expect(posts, 3);
        expect(
          events.where((e) => e.runEvent?.type == AiRunEventType.retry),
          hasLength(3),
        );
        expect(events.last.errorMessage, contains('context_length_exceeded'));
        expect(events.last.errorMessage, isNot(contains('private')));
        expect(events.last.runEvent?.attempt, 4);
      },
    );

    test(
      'marks RUN_ERROR after partial streamed text as incomplete, while pre-text RUN_ERROR stays failed',
      () async {
        final client = MockClient.streaming((request, bodyStream) async {
          final payload =
              jsonDecode(await bodyStream.bytesToString())
                  as Map<String, dynamic>;
          final scope = <String, Object?>{
            'threadId': payload['threadId'],
            'runId': payload['runId'],
          };
          final emitPartial = payload['messages'].first['content'] == 'partial';
          return _streamFrames(<Map<String, Object?>>[
            <String, Object?>{'type': 'RUN_STARTED', ...scope},
            if (emitPartial)
              const <String, Object?>{
                'type': 'TEXT_MESSAGE_CONTENT',
                'delta': '前半句已确认，',
              },
            const <String, Object?>{
              'type': 'RUN_ERROR',
              'code': 'agent_run_failed',
              'message': 'boom',
            },
          ]);
        });
        final conversation = AgUiConversation(
          client,
          openRankings: (_) async => RankingOpenResult.unavailable,
        );
        addTearDown(conversation.close);

        final partialEvents = await conversation
            .stream(
              conversation: 'u:err-partial',
              messageId: 'm-p',
              prompt: 'partial',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();
        expect(partialEvents.last.isFailure, isTrue);
        expect(partialEvents.last.runEvent?.type, AiRunEventType.incomplete);

        final emptyEvents = await conversation
            .stream(
              conversation: 'u:err-empty',
              messageId: 'm-e',
              prompt: 'empty',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();
        expect(emptyEvents.last.isFailure, isTrue);
        expect(emptyEvents.last.runEvent?.type, AiRunEventType.failed);
      },
    );

    test(
      'disconnect after partial delta recovers read-only when completed and refuses auto-re-POST when waiting',
      () async {
        var posts = 0;
        var gets = 0;
        String serverState = 'waiting';
        final client = MockClient.streaming((request, bodyStream) async {
          if (request.method == 'GET') {
            gets++;
            if (gets == 1 || gets == 3 || gets == 4) {
              return http.StreamedResponse(const Stream.empty(), 404);
            }
            if (serverState == 'waiting') {
              return http.StreamedResponse(
                Stream.value(
                  utf8.encode(
                    jsonEncode(<String, Object?>{
                      'threadId': request.url.pathSegments.last,
                      'state': 'waiting',
                      'messageId': 'm-wait',
                      'interrupt': const <String, Object?>{
                        'id': 'p1',
                        'toolCallId': 'c1',
                      },
                    }),
                  ),
                ),
                200,
              );
            }
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode(<String, Object?>{
                    'threadId': request.url.pathSegments.last,
                    'state': 'completed',
                    'messageId': 'm-done',
                    'text': '前半句，后半句完整恢复。',
                  }),
                ),
              ),
              200,
            );
          }
          posts++;
          final payload =
              jsonDecode(await bodyStream.bytesToString())
                  as Map<String, dynamic>;
          final scope = <String, Object?>{
            'threadId': payload['threadId'],
            'runId': payload['runId'],
          };
          return _streamFrames(<Map<String, Object?>>[
            <String, Object?>{'type': 'RUN_STARTED', ...scope},
            const <String, Object?>{
              'type': 'TEXT_MESSAGE_CONTENT',
              'delta': '前半句，',
            },
          ]);
        });
        const storage = FlutterSecureStorage();
        final conversation = AgUiConversation(
          client,
          receiptStorage: storage,
          openRankings: (_) async => RankingOpenResult.unavailable,
        );
        addTearDown(conversation.close);

        final waitingEvents = await conversation
            .stream(
              conversation: 'u:disc-wait',
              messageId: 'm-wait',
              prompt: 'q1',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();
        expect(posts, 1);
        expect(waitingEvents.last.isFailure, isTrue);
        expect(waitingEvents.last.runEvent?.type, AiRunEventType.incomplete);

        serverState = 'completed';
        final recoveredEvents = await conversation
            .stream(
              conversation: 'u:disc-done',
              messageId: 'm-done',
              prompt: 'q2',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();
        expect(posts, 2);
        expect(gets, 5);
        expect(recoveredEvents.last.isDone, isTrue);
        expect(recoveredEvents.last.replaceDraft, isTrue);
        expect(recoveredEvents.last.answer?.text, '前半句，后半句完整恢复。');
      },
    );
  });

  group('S4 Bug 04 · AiRunController draft reconciliation, TTS & history', () {
    Future<
      ({
        ProviderContainer container,
        _ScriptedAiService ai,
        _RecordingTts tts,
        _ControlledClock clock,
      })
    >
    createWorkspace() async {
      final clock = _ControlledClock();
      final ai = _ScriptedAiService();
      final tts = _RecordingTts();
      final store = _MemoryConversationStore();
      final container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: ai,
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: tts,
        conversationStore: store,
        providerOverrides: [
          assistantClockProvider.overrideWithValue(clock.clock),
        ],
      );
      await container.ai.saveAiApiConfig(
        AiApiConfig.defaultOpenAi.copyWith(
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'test-key',
          model: 'gpt-5.6',
        ),
      );
      await container.voice.setVoiceReplyEnabled(true);
      container.history.openGlobalAssistant();
      return (container: container, ai: ai, tts: tts, clock: clock);
    }

    testWidgets(
      'hides provenance/citations/TTS/history while streaming, replaces draft once without duplication, and ignores late duplicate frames',
      (WidgetTester tester) async {
        final env = await createWorkspace();
        addTearDown(() async {
          env.container.dispose();
          await tester.pump(const Duration(milliseconds: 10));
        });

        env.clock.setSeconds(0);
        final Future<bool> turn = env.container.runs.sendPrompt(
          '攻击牌怎么结算？',
          useGlobalMode: true,
        );
        await tester.pump(const Duration(milliseconds: 50));

        final _RecordedRequest req = env.ai.requests.single;
        req.controller.add(const BoardGameAiStreamEvent(delta: '攻击牌会跳过摸牌，'));
        req.controller.add(const BoardGameAiStreamEvent(delta: '并让下家连走两回合。'));
        await tester.pump(const Duration(milliseconds: 120));

        final List<ChatMessage> midMessages = env.container.history
            .messagesForContext(useGlobalMode: true);
        final ChatMessage draft = midMessages.last;
        expect(draft.state, ChatMessageState.streaming);
        expect(draft.text, '攻击牌会跳过摸牌，并让下家连走两回合。');
        expect(draft.source, isNull);
        expect(draft.citations, isEmpty);
        expect(env.tts.spoken, isEmpty);
        expect(
          filterModelConversationHistory(
            midMessages,
          ).any((m) => m.role == ChatRole.assistant),
          isFalse,
        );

        // Emit terminal answer with replaceDraft=true, plus a late duplicate delta
        // and duplicate terminal event before closing.
        env.clock.setSeconds(9);
        const citation = RuleCitation(
          evidenceId: 'E01',
          sourceId: 'doc-1',
          sourceType: 'rulebook',
          publicationRevision: 7,
          page: 4,
        );
        req.controller.add(
          BoardGameAiStreamEvent(
            isDone: true,
            replaceDraft: true,
            answer: BoardGameAiAnswer(
              text: '攻击牌会跳过摸牌，并让下家连走两回合。',
              source: AnswerSource.rulebook,
              citations: <RuleCitation>[citation],
            ),
          ),
        );
        req.controller.add(const BoardGameAiStreamEvent(delta: '攻击牌会跳过摸牌，'));
        req.controller.add(
          BoardGameAiStreamEvent(
            isDone: true,
            replaceDraft: true,
            answer: BoardGameAiAnswer(
              text: '重复终态不应覆盖',
              source: AnswerSource.rulebook,
            ),
          ),
        );
        await req.controller.close();

        expect(await turn, isTrue);
        env.clock.setSeconds(15);
        await tester.pump(const Duration(milliseconds: 100));

        final ChatMessage committed = env.container.history
            .messagesForContext(useGlobalMode: true)
            .last;
        expect(committed.state, ChatMessageState.complete);
        expect(committed.text, '攻击牌会跳过摸牌，并让下家连走两回合。');
        expect(committed.source, AnswerSource.rulebook);
        expect(committed.citations.map((c) => c.evidenceId), const ['E01']);
        expect(committed.runSummary?.status, AiRunStatus.completed);
        expect(committed.runSummary?.durationMs, 9000);
        expect(env.tts.spoken, const ['攻击牌会跳过摸牌，并让下家连走两回合。']);

        // Conflict turn replaces draft with prefixed header once without doubling.
        env.clock.setSeconds(20);
        final Future<bool> conflictTurn = env.container.runs.sendPrompt(
          '两条规则冲突怎么办？',
          useGlobalMode: true,
        );
        await tester.pump(const Duration(milliseconds: 50));
        final _RecordedRequest req2 = env.ai.requests.last;
        req2.controller.add(
          const BoardGameAiStreamEvent(delta: '版本 A 与版本 B 不一致。'),
        );
        await tester.pump(const Duration(milliseconds: 120));
        env.clock.setSeconds(25);
        req2.controller.add(
          BoardGameAiStreamEvent(
            isDone: true,
            replaceDraft: true,
            answer: BoardGameAiAnswer(
              text: '**规则存在冲突**\n\n版本 A 与版本 B 不一致。',
              source: AnswerSource.insufficient,
              citations: <RuleCitation>[citation],
            ),
          ),
        );
        await req2.controller.close();
        expect(await conflictTurn, isTrue);
        await tester.pump(const Duration(milliseconds: 50));

        final ChatMessage conflictMsg = env.container.history
            .messagesForContext(useGlobalMode: true)
            .last;
        expect(conflictMsg.text, '**规则存在冲突**\n\n版本 A 与版本 B 不一致。');
        expect(conflictMsg.source, AnswerSource.insufficient);
      },
    );

    testWidgets(
      'mid-stream failure after partial delta persists incomplete state without provenance, TTS, or model history inclusion',
      (WidgetTester tester) async {
        final env = await createWorkspace();
        addTearDown(() async {
          env.container.dispose();
          await tester.pump(const Duration(milliseconds: 10));
        });

        env.clock.setSeconds(0);
        final Future<bool> turn = env.container.runs.sendPrompt(
          '跳过牌呢？',
          useGlobalMode: true,
        );
        await tester.pump(const Duration(milliseconds: 50));
        final _RecordedRequest req = env.ai.requests.single;
        req.controller.add(const BoardGameAiStreamEvent(delta: '跳过牌可以立刻结束回合'));
        await tester.pump(const Duration(milliseconds: 120));

        env.clock.setSeconds(6);
        req.controller.add(
          BoardGameAiStreamEvent(
            isFailure: true,
            errorMessage: '连接已中断',
            runEvent: AiRunEvent(
              runId: 'r-inc',
              sequence: 1,
              type: AiRunEventType.incomplete,
              timestamp: env.clock.now,
              stageId: 'answering',
              errorCode: 'failed',
              errorMessage: '连接已中断',
            ),
          ),
        );
        await req.controller.close();

        expect(await turn, isTrue);
        await tester.pump(const Duration(milliseconds: 100));

        final List<ChatMessage> messages = env.container.history
            .messagesForContext(useGlobalMode: true);
        final ChatMessage saved = messages.last;
        expect(saved.state, ChatMessageState.incomplete);
        expect(saved.text, contains('跳过牌可以立刻结束回合'));
        expect(saved.source, isNull);
        expect(saved.citations, isEmpty);
        expect(saved.canRetry, isTrue);
        expect(saved.runSummary?.status, AiRunStatus.incomplete);
        expect(saved.runSummary?.durationMs, 6000);
        expect(env.tts.spoken, isEmpty);
        expect(
          filterModelConversationHistory(
            messages,
          ).any((m) => m.role == ChatRole.assistant),
          isFalse,
        );
      },
    );
  });
}
