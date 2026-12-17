import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_ai_assistant/model_access.dart' show AiModel;
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_conversation.dart';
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
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:powersync/powersync.dart' show PowerSyncDatabase;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';
import 'support/workspace_fixture.dart';

class _ControlledClock {
  DateTime now = DateTime.utc(2026, 12, 16, 12, 0, 0);
  Duration mono = Duration.zero;

  late final AssistantClock clock = AssistantClock(
    utcNow: () => now,
    monotonicElapsed: () => mono,
  );

  void setSeconds(int seconds) {
    now = DateTime.utc(2026, 12, 16, 12, 0, 0).add(Duration(seconds: seconds));
    mono = Duration(seconds: seconds);
  }
}

class _ControllableTts extends TtsService {
  final List<String> spoken = <String>[];
  final List<Completer<void>> gates = <Completer<void>>[];
  int stopCount = 0;
  bool throwOnSpeak = false;
  bool holdSpeak = false;

  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize(AppLanguage language) async {}

  @override
  Future<void> setLanguage(AppLanguage language) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    if (throwOnSpeak) {
      throw StateError('tts engine unavailable');
    }
    if (holdSpeak) {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
    }
  }

  @override
  Future<void> stop() async {
    stopCount++;
    for (final Completer<void> gate in gates) {
      if (!gate.isCompleted) gate.complete();
    }
  }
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
  _RecordedRequest({
    required this.prompt,
    required this.history,
    required this.controller,
  });

  final String prompt;
  final List<ChatMessage> history;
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
    requests.add(
      _RecordedRequest(
        prompt: prompt,
        history: List<ChatMessage>.unmodifiable(conversationHistory),
        controller: controller,
      ),
    );
    return controller.stream;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('S2 Bug 10 & 16 · message state persistence, copyWith clearing & history filter', () {
    test('ChatMessage preserves all 5 states, fails closed on unknown state, and supports explicit clearing', () {
      final DateTime ts = DateTime.utc(2026, 12, 16, 12, 0, 0);
      for (final ChatMessageState state in ChatMessageState.values) {
        final ChatMessage msg = ChatMessage(
          id: 'm-${state.name}',
          role: ChatRole.assistant,
          text: 'fragment',
          timestamp: ts,
          state: state,
          canRetry: state != ChatMessageState.complete,
          retryPrompt: state != ChatMessageState.complete ? 'q' : null,
        );
        final Map<String, dynamic> serialized = msg.toMap();
        expect(serialized['state'], state.name);
        final ChatMessage restored = ChatMessage.fromMap(serialized);
        expect(restored.state, state);
      }

      // Unknown future state fails closed to incomplete (never complete).
      final ChatMessage unknown = ChatMessage.fromMap(<String, dynamic>{
        'id': 'future',
        'role': 'assistant',
        'text': 'partial',
        'timestamp': ts.toIso8601String(),
        'state': 'future_pending_state',
      });
      expect(unknown.state, ChatMessageState.incomplete);

      // Legacy record omitting `state` remains readable as complete.
      final ChatMessage legacy = ChatMessage.fromMap(<String, dynamic>{
        'id': 'legacy',
        'role': 'assistant',
        'text': 'old reply',
        'timestamp': ts.toIso8601String(),
      });
      expect(legacy.state, ChatMessageState.complete);

      // Explicit clearing in copyWith removes nullable fields cleanly.
      final ChatMessage withMeta = ChatMessage(
        id: 'm1',
        role: ChatRole.assistant,
        text: 'body',
        timestamp: ts,
        source: AnswerSource.rulebook,
        retryPrompt: 'q1',
        runSummary: AiRunSummary(
          assistantMessageId: 'm1',
          status: AiRunStatus.completed,
          durationMs: 12000,
        ),
      );
      final ChatMessage cleared = withMeta.copyWith(
        clearSource: true,
        clearRetryPrompt: true,
        clearRunSummary: true,
        citations: const <RuleCitation>[],
      );
      expect(cleared.source, isNull);
      expect(cleared.retryPrompt, isNull);
      expect(cleared.runSummary, isNull);
      expect(cleared.citations, isEmpty);
    });

    test('unified model history filter excludes non-complete turns, strips citations, collapses retry duplicates, and keeps prompt once', () {
      final DateTime ts = DateTime.utc(2026, 12, 16, 12, 0, 0);
      final List<ChatMessage> raw = <ChatMessage>[
        ChatMessage(id: 'u1', role: ChatRole.user, text: '第一问', timestamp: ts),
        ChatMessage(
          id: 'a1',
          role: ChatRole.assistant,
          text: '合法回答\uE200cite\uE202E01\uE201',
          timestamp: ts,
          state: ChatMessageState.complete,
        ),
        ChatMessage(id: 'u2', role: ChatRole.user, text: '攻击牌？', timestamp: ts),
        ChatMessage(
          id: 'a2-cancelled',
          role: ChatRole.assistant,
          text: '半句被打断的回答',
          timestamp: ts,
          state: ChatMessageState.cancelled,
          canRetry: true,
          retryPrompt: '攻击牌？',
        ),
        ChatMessage(id: 'u2-dup', role: ChatRole.user, text: '攻击牌？', timestamp: ts),
        ChatMessage(
          id: 'a2-incomplete',
          role: ChatRole.assistant,
          text: '中断片段',
          timestamp: ts,
          state: ChatMessageState.incomplete,
          canRetry: true,
          retryPrompt: '攻击牌？',
        ),
        ChatMessage(id: 'u2-retry', role: ChatRole.user, text: '攻击牌？', timestamp: ts),
        ChatMessage(
          id: 'a2-failed',
          role: ChatRole.assistant,
          text: '请求超时',
          timestamp: ts,
          state: ChatMessageState.failed,
          canRetry: true,
          retryPrompt: '攻击牌？',
        ),
        ChatMessage(
          id: 'a2-streaming',
          role: ChatRole.assistant,
          text: '流式草稿',
          timestamp: ts,
          state: ChatMessageState.streaming,
        ),
        ChatMessage(
          id: 'u3',
          role: ChatRole.user,
          text: '补充：2019 英文版',
          timestamp: ts,
        ),
      ];

      // BYOK path (appendCurrentPrompt: true)
      final List<ModelHistoryMessage> byok = filterModelConversationHistory(
        raw,
        currentPrompt: '补充：2019 英文版',
        appendCurrentPrompt: true,
      );
      expect(byok.map((m) => (m.role, m.text)).toList(), <(ChatRole, String)>[
        (ChatRole.user, '第一问'),
        (ChatRole.assistant, '合法回答'),
        (ChatRole.user, '攻击牌？'),
        (ChatRole.user, '补充：2019 英文版'),
      ]);

      // AG-UI path (excludeFromMessageId: 'u3', current prompt sent separately)
      final List<ModelHistoryMessage> agui = filterModelConversationHistory(
        raw,
        excludeFromMessageId: 'u3',
        currentPrompt: '补充：2019 英文版',
      );
      expect(agui.map((m) => (m.role, m.text)).toList(), <(ChatRole, String)>[
        (ChatRole.user, '第一问'),
        (ChatRole.assistant, '合法回答'),
        (ChatRole.user, '攻击牌？'),
      ]);

      // AG-UI retry of the exact same prompt removes trailing duplicate user message.
      final List<ModelHistoryMessage> aguiRetry = filterModelConversationHistory(
        raw,
        excludeFromMessageId: 'u2-retry',
        currentPrompt: '攻击牌？',
      );
      expect(
        aguiRetry.map((m) => (m.role, m.text)).toList(),
        <(ChatRole, String)>[
          (ChatRole.user, '第一问'),
          (ChatRole.assistant, '合法回答'),
        ],
      );
    });

    test('cold restart converts persisted streaming draft to incomplete without promoting to complete', () async {
      final _MemoryConversationStore store = _MemoryConversationStore();
      final DateTime ts = DateTime.utc(2026, 12, 16, 12, 0, 0);
      final AiConversation crashed = AiConversation(
        id: 'global',
        title: '通用 AI 助手',
        scope: AiConversationScope.global,
        createdAt: ts,
        updatedAt: ts,
        messages: <ChatMessage>[
          ChatMessage(
            id: 'u1',
            role: ChatRole.user,
            text: '炸弹猫怎么赢？',
            timestamp: ts,
          ),
          ChatMessage(
            id: 'a1',
            role: ChatRole.assistant,
            text: '正在输出的半句\uE200cite\uE202E01\uE201',
            timestamp: ts.add(const Duration(seconds: 1)),
            state: ChatMessageState.streaming,
            source: AnswerSource.rulebook,
            citations: const <RuleCitation>[
              RuleCitation(sourceId: 's1', sourceType: 'rulebook', page: 1),
            ],
          ),
        ],
      );
      store.stored = jsonEncode(<String, dynamic>{
        'version': 4,
        'selectedConversationId': 'global',
        'conversations': <String, dynamic>{'global': crashed.toMap()},
      });

      final ProviderContainer container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: _ScriptedAiService(),
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: _ControllableTts(),
        conversationStore: store,
      );
      addTearDown(container.dispose);
      await container.history.restore();

      final ChatMessage restored = container.history
          .messagesForContext(useGlobalMode: true)
          .last;
      expect(restored.state, ChatMessageState.incomplete);
      expect(restored.text, '正在输出的半句');
      expect(restored.source, isNull);
      expect(restored.citations, isEmpty);
      expect(restored.canRetry, isTrue);
      expect(restored.retryPrompt, '炸弹猫怎么赢？');
      expect(isAssistantMessageHistoryEligible(restored), isFalse);
    });

    test('BoardPersonalStore keeps cloud messages within complete/failed while preserving local state and AiRunSummary out of ps_crud', () async {
      final Directory dir = await Directory.systemTemp.createTemp(
        'board-s2-personal-',
      );
      final PowerSyncDatabase db = PowerSyncDatabase(
        schema: boardPersonalSchema,
        path: '${dir.path}/personal.sqlite',
      );
      await db.initialize();
      final BoardPersonalStore store = BoardPersonalStore(
        database: db,
        datasetId: 'personal-s2',
      );
      addTearDown(() async {
        await store.close();
        await dir.delete(recursive: true);
      });

      await store.loadConversations();
      final DateTime ts = DateTime.utc(2026, 12, 16, 12, 0, 0);
      final AiConversation conv = AiConversation(
        id: 'conversation:s2',
        title: 'S2 持久化',
        scope: AiConversationScope.global,
        createdAt: ts,
        updatedAt: ts.add(const Duration(seconds: 20)),
        messages: <ChatMessage>[
          ChatMessage(id: 'u1', role: ChatRole.user, text: '第一问', timestamp: ts),
          ChatMessage(
            id: 'a1',
            role: ChatRole.assistant,
            text: '第一答',
            timestamp: ts.add(const Duration(seconds: 10)),
            state: ChatMessageState.complete,
            runSummary: AiRunSummary(
              assistantMessageId: 'a1',
              attemptNumber: 1,
              status: AiRunStatus.completed,
              durationMs: 10000,
              verifiedCitationCount: 2,
              steps: <AiRunSummaryStep>[
                AiRunSummaryStep(
                  key: 'tool:c1',
                  stageId: 'search_game_rules',
                  toolName: 'search_game_rules',
                  toolCallId: 'c1',
                  status: 'succeeded',
                  detail: '找到 2 条相关规则',
                ),
              ],
            ),
          ),
          ChatMessage(
            id: 'a2',
            role: ChatRole.assistant,
            text: '半句取消',
            timestamp: ts.add(const Duration(seconds: 15)),
            state: ChatMessageState.cancelled,
            canRetry: true,
            retryPrompt: '第二问',
            runSummary: AiRunSummary(
              assistantMessageId: 'a2',
              attemptNumber: 1,
              status: AiRunStatus.cancelled,
              durationMs: 5000,
            ),
          ),
          ChatMessage(
            id: 'a3',
            role: ChatRole.assistant,
            text: '中断草稿',
            timestamp: ts.add(const Duration(seconds: 18)),
            state: ChatMessageState.streaming,
          ),
        ],
      );
      await store.saveConversations(
        jsonEncode(<String, dynamic>{
          'version': 4,
          'conversations': <String, dynamic>{conv.id: conv.toMap()},
        }),
      );

      // Cloud `messages` table must only contain `complete` or `failed`.
      final List<Map<String, dynamic>> rawRows = await store.records('messages');
      final Map<String, Object?> statesById = <String, Object?>{
        for (final Map<String, dynamic> r in rawRows) r['id'] as String: r['state'],
      };
      expect(statesById['conversation:s2|a1'], 'complete');
      expect(statesById['conversation:s2|a2'], 'failed');
      expect(statesById['conversation:s2|a3'], 'failed');

      // Sync upload queue must NEVER leak `runSummary` or local-only metadata.
      final List<Map<String, dynamic>> crud = await db.getAll(
        'SELECT data FROM ps_crud',
      );
      expect(jsonEncode(crud), isNot(contains('runSummary')));
      expect(jsonEncode(crud), isNot(contains('找到 2 条相关规则')));

      // Local reload restores exact fine-grained states and per-message summaries.
      final Map<String, dynamic> reloadedJson =
          jsonDecode(await store.loadConversations()) as Map<String, dynamic>;
      final AiConversation reloaded = AiConversation.fromMap(
        Map<String, dynamic>.from(
          (reloadedJson['conversations'] as Map)[conv.id] as Map,
        ),
      );
      expect(reloaded.messages[1].state, ChatMessageState.complete);
      expect(reloaded.messages[1].runSummary?.durationMs, 10000);
      expect(reloaded.messages[1].runSummary?.steps.single.detail, '找到 2 条相关规则');
      expect(reloaded.messages[2].state, ChatMessageState.cancelled);
      expect(reloaded.messages[2].runSummary?.status, AiRunStatus.cancelled);
      expect(reloaded.messages[3].state, ChatMessageState.streaming);
    });
  });

  group('S2 Bug 09 · recovery replaces draft without concatenation & distinguishes tool resume vs reconnect', () {
    test('AgUiConversation recovery replaces partial draft with zero concatenation and emits resumeStarted vs resuming_tool', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlutterSecureStorage.setMockInitialValues(<String, String>{});
      var statusChecks = 0;
      final MockClient client = MockClient((http.Request req) async {
        if (req.method == 'GET') {
          statusChecks++;
          if (statusChecks == 1) return http.Response('', 404);
          return http.Response(
            jsonEncode(<String, Object?>{
              'state': 'completed',
              'messageId': 'u1',
              'text': '完整恢复后的裁定\uE200cite\uE202E01\uE201',
              'answerStatus': 'answered',
              'publicationRevision': 3,
              'usedEvidenceIds': <String>['E01'],
              'citations': <Map<String, Object?>>[
                <String, Object?>{
                  'evidenceId': 'E01',
                  'sourceId': 'doc-1',
                  'sourceType': 'rulebook',
                  'publicationRevision': 3,
                  'page': 2,
                },
              ],
            }),
            200,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        final Map<String, dynamic> body =
            jsonDecode(req.body) as Map<String, dynamic>;
        final Map<String, Object?> ids = <String, Object?>{
          'threadId': body['threadId'],
          'runId': body['runId'],
        };
        final List<Map<String, Object?>> frames = <Map<String, Object?>>[
          <String, Object?>{'type': 'RUN_STARTED', ...ids},
          <String, Object?>{
            'type': 'TEXT_MESSAGE_CONTENT',
            'delta': '部分前导片段',
          },
          // Ends abruptly without RUN_FINISHED -> triggers reconnect + recovery.
        ];
        return http.Response(
          frames.map((f) => 'data: ${jsonEncode(f)}\n\n').join(),
          200,
          headers: <String, String>{
            'content-type': 'text/event-stream; charset=utf-8',
          },
        );
      });

      final AgUiConversation agent = AgUiConversation(
        client,
        openRankings: (_) async => RankingOpenResult.unavailable,
        receiptStorage: const FlutterSecureStorage(),
      );
      addTearDown(agent.close);

      final List<BoardGameAiStreamEvent> events = await agent
          .stream(
            conversation: 'alice:chat',
            messageId: 'u1',
            prompt: '规则？',
            language: AppLanguage.zhHans,
            abortTrigger: null,
          )
          .toList();

      expect(
        events.any((e) => e.runEvent?.type == AiRunEventType.resumeStarted),
        isTrue,
      );
      final BoardGameAiStreamEvent terminal = events.last;
      expect(terminal.isDone, isTrue);
      expect(terminal.replaceDraft, isTrue);
      // Recovered event must NOT echo recovered text in `delta` (would duplicate).
      expect(terminal.delta, isEmpty);
      expect(terminal.answer?.text, '完整恢复后的裁定');
      expect(terminal.answer?.citations.single.evidenceId, 'E01');
    });

    testWidgets('replaceDraft recovery replaces partial draft in controller without duplicating text or double-speaking', (WidgetTester tester) async {
      final _ControlledClock controlled = _ControlledClock();
      final _ScriptedAiService aiService = _ScriptedAiService();
      final _ControllableTts tts = _ControllableTts();
      final ProviderContainer container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: aiService,
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: tts,
        conversationStore: _MemoryConversationStore(),
        providerOverrides: [
          assistantClockProvider.overrideWithValue(controlled.clock),
        ],
      );
      addTearDown(container.dispose);

      await container.ai.saveAiApiConfig(
        AiApiConfig.defaultOpenAi.copyWith(
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'test-key',
          model: 'gpt-5.6',
        ),
      );
      container.history.openGlobalAssistant();
      await container.voice.setVoiceReplyEnabled(true);

      final Future<bool> sendFuture = container.runs.sendPrompt(
        '攻击牌？',
        useGlobalMode: true,
      );
      await tester.pump(const Duration(milliseconds: 50));

      final _RecordedRequest req = aiService.requests.single;
      req.controller.add(const BoardGameAiStreamEvent(delta: '部分前导片段'));
      await tester.pump(const Duration(milliseconds: 60));

      controlled.setSeconds(14);
      req.controller.add(
        BoardGameAiStreamEvent(
          isDone: true,
          replaceDraft: true,
          answer: BoardGameAiAnswer(
            text: '完整恢复后的裁定',
            source: AnswerSource.rulebook,
          ),
        ),
      );
      // Late duplicate terminal after recovery must be ignored.
      req.controller.add(
        BoardGameAiStreamEvent(
          isDone: true,
          answer: BoardGameAiAnswer(
            text: '迟到重复正文',
            source: AnswerSource.generalAdvice,
          ),
        ),
      );
      await req.controller.close();
      expect(await sendFuture, isTrue);
      await tester.pump(const Duration(milliseconds: 50));

      final ChatMessage committed = container.history
          .messagesForContext(useGlobalMode: true)
          .last;
      expect(committed.state, ChatMessageState.complete);
      expect(committed.text, '完整恢复后的裁定');
      expect(committed.text, isNot(contains('部分前导片段')));
      expect(tts.spoken, <String>['完整恢复后的裁定']);
    });
  });

  group('S2 Bug 10 & 11 · cancel lock, TTS decoupling, and non-blocking speech', () {
    testWidgets('stopping mid-sentence or after citation confirmation never produces a complete verdict; stopping after completion only stops TTS', (WidgetTester tester) async {
      final _ControlledClock controlled = _ControlledClock();
      final _ScriptedAiService aiService = _ScriptedAiService();
      final _ControllableTts tts = _ControllableTts()..holdSpeak = true;
      final ProviderContainer container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: aiService,
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: tts,
        conversationStore: _MemoryConversationStore(),
        providerOverrides: [
          assistantClockProvider.overrideWithValue(controlled.clock),
        ],
      );
      addTearDown(container.dispose);

      await container.ai.saveAiApiConfig(
        AiApiConfig.defaultOpenAi.copyWith(
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'test-key',
          model: 'gpt-5.6',
        ),
      );
      container.history.openGlobalAssistant();
      await container.voice.setVoiceReplyEnabled(true);

      // 1. Mid-sentence stop + late terminal answer race -> stays cancelled, zero citations!
      final Future<bool> turn1 = container.runs.sendPrompt(
        '攻击牌怎么结算？',
        useGlobalMode: true,
      );
      await tester.pump(const Duration(milliseconds: 50));
      final _RecordedRequest r1 = aiService.requests.last;
      r1.controller.add(
        BoardGameAiStreamEvent(
          runEvent: AiRunEvent(
            runId: 'run-1',
            sequence: 1,
            type: AiRunEventType.toolCompleted,
            timestamp: controlled.now,
            stageId: 'finalize_rule_evidence',
            toolName: 'finalize_rule_evidence',
            toolCallId: 'c-fin',
            status: 'succeeded',
            detail: '确认采用 1 条依据',
          ),
        ),
      );
      r1.controller.add(const BoardGameAiStreamEvent(delta: '攻击牌会使下家'));
      await tester.pump(const Duration(milliseconds: 60));

      controlled.setSeconds(7);
      await container.runs.stopGenerating(useGlobalMode: true);
      // Late answer arrives right after user clicked stop.
      r1.controller.add(
        BoardGameAiStreamEvent(
          isDone: true,
          answer: BoardGameAiAnswer(
            text: '完整裁定不应该生效',
            source: AnswerSource.rulebook,
            citations: const <RuleCitation>[
              RuleCitation(sourceId: 'doc', sourceType: 'rulebook', page: 2),
            ],
          ),
        ),
      );
      expect(await turn1, isTrue);
      unawaited(r1.controller.close());
      await tester.pump(const Duration(milliseconds: 50));

      final ChatMessage stoppedMsg = container.history
          .messagesForContext(useGlobalMode: true)
          .last;
      expect(stoppedMsg.state, ChatMessageState.cancelled);
      expect(stoppedMsg.text, '攻击牌会使下家');
      expect(stoppedMsg.source, isNull);
      expect(stoppedMsg.citations, isEmpty);
      expect(stoppedMsg.canRetry, isTrue);
      expect(stoppedMsg.runSummary?.status, AiRunStatus.cancelled);
      expect(stoppedMsg.runSummary?.durationMs, 7000);
      expect(tts.spoken, isEmpty);

      // 2. Complete turn while TTS hangs forever -> sendPrompt resolves immediately,
      //    next prompt can be sent immediately, and stopping TTS never cancels new turn!
      controlled.setSeconds(10);
      final Future<bool> turn2 = container.runs.sendPrompt(
        '跳过牌呢？',
        useGlobalMode: true,
      );
      await tester.pump(const Duration(milliseconds: 50));
      final _RecordedRequest r2 = aiService.requests.last;
      // Cancelled turn1 must NOT enter model history for turn2!
      expect(
        filterModelConversationHistory(
          r2.history,
          currentPrompt: '跳过牌呢？',
          appendCurrentPrompt: true,
        ).any((m) => m.text.contains('攻击牌会使下家')),
        isFalse,
      );

      controlled.setSeconds(19);
      r2.controller.add(
        BoardGameAiStreamEvent(
          isDone: true,
          answer: BoardGameAiAnswer(
            text: '跳过牌立刻结束当前回合且不用摸牌。',
            source: AnswerSource.rulebook,
          ),
        ),
      );
      await r2.controller.close();
      // Must return immediately even though `_ControllableTts` never completes!
      expect(await turn2, isTrue);
      await tester.pump(const Duration(milliseconds: 50));
      expect(container.runs.isSendingForContext(useGlobalMode: true), isFalse);
      expect(tts.spoken, <String>['跳过牌立刻结束当前回合且不用摸牌。']);
      final ChatMessage committedTurn2 = container.history
          .messagesForContext(useGlobalMode: true)
          .last;
      expect(committedTurn2.state, ChatMessageState.complete);
      expect(container.voice.isSpeakingMessage(committedTurn2.id), isTrue);

      // Clicking stop after completion only stops TTS; committed message stays complete!
      await container.runs.stopGenerating(useGlobalMode: true);
      await tester.pump(const Duration(milliseconds: 50));
      expect(committedTurn2.state, ChatMessageState.complete);
      expect(container.voice.isSpeakingMessage(committedTurn2.id), isFalse);

      // Start speaking turn2 again (hangs), then immediately send turn3 while TTS plays!
      unawaited(container.voice.toggleSpeech(committedTurn2));
      await tester.pump(const Duration(milliseconds: 20));
      expect(container.voice.isSpeakingMessage(committedTurn2.id), isTrue);

      controlled.setSeconds(25);
      final Future<bool> turn3 = container.runs.sendPrompt(
        '拆除牌呢？',
        useGlobalMode: true,
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(container.runs.isSendingForContext(useGlobalMode: true), isTrue);
      // Starting a new prompt automatically stops the old TTS.
      expect(container.voice.isSpeakingMessage(committedTurn2.id), isFalse);

      // Manually stopping TTS during turn3 must NEVER cancel turn3!
      await container.voice.stopSpeaking();
      expect(container.runs.isSendingForContext(useGlobalMode: true), isTrue);

      // TTS throwing an error on turn3 completion leaves turn3 as complete.
      tts.throwOnSpeak = true;
      controlled.setSeconds(30);
      final _RecordedRequest r3 = aiService.requests.last;
      r3.controller.add(
        BoardGameAiStreamEvent(
          isDone: true,
          answer: BoardGameAiAnswer(
            text: '拆除牌可以化解炸弹猫。',
            source: AnswerSource.rulebook,
          ),
        ),
      );
      await r3.controller.close();
      expect(await turn3, isTrue);
      await tester.pump(const Duration(milliseconds: 50));
      final ChatMessage turn3Msg = container.history
          .messagesForContext(useGlobalMode: true)
          .last;
      expect(turn3Msg.state, ChatMessageState.complete);
      expect(container.voice.isSpeakingMessage(turn3Msg.id), isFalse);
    });
  });

  group('S2 Bug 14 · per-message summaries follow each message across retries, switches, and restarts', () {
    for (final bool desktop in <bool>[true, false]) {
      testWidgets(
        '3 consecutive turns with turn-2 interrupt+retry keep isolated durations, expand states, and survive switch & restart (desktop=$desktop)',
        (WidgetTester tester) async {
          final _ControlledClock controlled = _ControlledClock();
          final _ScriptedAiService aiService = _ScriptedAiService();
          final _MemoryConversationStore store = _MemoryConversationStore();

          Future<ProviderContainer> buildWorkspace({bool configure = true}) async {
            final ProviderContainer c = createTestWorkspace(
              preferencesService: PreferencesService(),
              aiService: aiService,
              gameManifestService: FixtureGameManifestService(),
              remoteAssetService: RemoteAssetService(),
              speechService: SpeechService(),
              ttsService: _ControllableTts(),
              conversationStore: store,
              providerOverrides: [
                assistantClockProvider.overrideWithValue(controlled.clock),
              ],
            );
            if (configure) {
              await c.ai.saveAiApiConfig(
                AiApiConfig.defaultOpenAi.copyWith(
                  baseUrl: 'https://example.invalid/v1',
                  apiKey: 'test-key',
                  model: 'gpt-5.6',
                ),
              );
              await c.voice.setVoiceReplyEnabled(false);
            }
            return c;
          }

          final ProviderContainer container = await buildWorkspace();
          addTearDown(container.dispose);
          container.history.openGlobalAssistant();

          await tester.binding.setSurfaceSize(
            desktop ? const Size(1280, 900) : const Size(390, 900),
          );
          addTearDown(() => tester.binding.setSurfaceSize(null));

          Future<void> mount(ProviderContainer active) async {
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: active,
                child: MaterialApp(
                  theme: AppTheme.buildTheme(active.palette),
                  builder: (BuildContext context, Widget? child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(disableAnimations: true),
                    child: child!,
                  ),
                  home: desktop
                      ? const Scaffold(body: DesktopAssistantPane())
                      : const AssistantChatScreen(useGlobalMode: true),
                ),
              ),
            );
            await tester.pumpAndSettle();
          }

          await mount(container);

          // Turn 1: takes 12 seconds with 1 tool step.
          controlled.setSeconds(0);
          final Future<bool> t1 = container.runs.sendPrompt(
            '第一轮问题',
            useGlobalMode: true,
          );
          await tester.pump(const Duration(milliseconds: 50));
          final _RecordedRequest r1 = aiService.requests.last;
          r1.controller.add(
            BoardGameAiStreamEvent(
              runEvent: AiRunEvent(
                runId: 'r1',
                sequence: 1,
                type: AiRunEventType.toolStarted,
                timestamp: controlled.now,
                stageId: 'search_game_rules',
                toolName: 'search_game_rules',
                toolCallId: 't1-c1',
              ),
            ),
          );
          r1.controller.add(
            BoardGameAiStreamEvent(
              runEvent: AiRunEvent(
                runId: 'r1',
                sequence: 2,
                type: AiRunEventType.toolCompleted,
                timestamp: controlled.now,
                stageId: 'search_game_rules',
                toolName: 'search_game_rules',
                toolCallId: 't1-c1',
                status: 'succeeded',
                detail: '第一轮命中 2 条规则',
              ),
            ),
          );
          controlled.setSeconds(12);
          r1.controller.add(
            BoardGameAiStreamEvent(
              isDone: true,
              answer: BoardGameAiAnswer(
                text: '第一轮回答正文',
                source: AnswerSource.rulebook,
              ),
            ),
          );
          await r1.controller.close();
          expect(await t1, isTrue);
          await tester.pumpAndSettle();

          // Turn 2: interrupted at 8s, then retried and succeeds in 15s.
          controlled.setSeconds(20);
          final Future<bool> t2Fail = container.runs.sendPrompt(
            '第二轮问题',
            useGlobalMode: true,
          );
          await tester.pump(const Duration(milliseconds: 50));
          final _RecordedRequest r2a = aiService.requests.last;
          controlled.setSeconds(28);
          r2a.controller.add(
            BoardGameAiStreamEvent(
              isFailure: true,
              errorMessage: '连接中断',
              runEvent: AiRunEvent(
                runId: 'r2a',
                sequence: 1,
                type: AiRunEventType.incomplete,
                timestamp: controlled.now,
                errorCode: 'interrupted',
                errorMessage: '连接中断',
              ),
            ),
          );
          await r2a.controller.close();
          expect(await t2Fail, isTrue);
          await tester.pumpAndSettle();

          final ChatMessage turn2Interrupted = container.history
              .messagesForContext(useGlobalMode: true)
              .last;
          expect(turn2Interrupted.state, ChatMessageState.incomplete);
          expect(turn2Interrupted.runSummary?.attemptNumber, 1);

          // Retry Turn 2 -> attemptNumber becomes 2, takes 15s.
          controlled.setSeconds(30);
          final Future<bool> t2Retry = container.runs.retryMessage(
            turn2Interrupted,
            useGlobalMode: true,
          );
          await tester.pump(const Duration(milliseconds: 50));
          final _RecordedRequest r2b = aiService.requests.last;
          r2b.controller.add(
            BoardGameAiStreamEvent(
              runEvent: AiRunEvent(
                runId: 'r2b',
                sequence: 1,
                type: AiRunEventType.toolCompleted,
                timestamp: controlled.now,
                stageId: 'search_game_rules',
                toolName: 'search_game_rules',
                toolCallId: 't2-c1',
                status: 'succeeded',
                detail: '第二轮命中 3 条规则',
              ),
            ),
          );
          controlled.setSeconds(45);
          r2b.controller.add(
            BoardGameAiStreamEvent(
              isDone: true,
              answer: BoardGameAiAnswer(
                text: '第二轮重试回答正文',
                source: AnswerSource.rulebook,
              ),
            ),
          );
          await r2b.controller.close();
          expect(await t2Retry, isTrue);
          await tester.pumpAndSettle();

          // Turn 3: takes 22s.
          controlled.setSeconds(50);
          final Future<bool> t3 = container.runs.sendPrompt(
            '第三轮问题',
            useGlobalMode: true,
          );
          await tester.pump(const Duration(milliseconds: 50));
          final _RecordedRequest r3 = aiService.requests.last;
          controlled.setSeconds(72);
          r3.controller.add(
            BoardGameAiStreamEvent(
              isDone: true,
              answer: BoardGameAiAnswer(
                text: '第三轮回答正文',
                source: AnswerSource.rulebook,
              ),
            ),
          );
          await r3.controller.close();
          expect(await t3, isTrue);
          await tester.pumpAndSettle();

          final List<ChatMessage> assistantMsgs = container.history
              .messagesForContext(useGlobalMode: true)
              .where((m) => m.role == ChatRole.assistant)
              .toList();
          expect(assistantMsgs, hasLength(3));
          expect(assistantMsgs[0].runSummary?.durationMs, 12000);
          expect(assistantMsgs[0].runSummary?.attemptNumber, 1);
          expect(assistantMsgs[1].runSummary?.durationMs, 15000);
          expect(assistantMsgs[1].runSummary?.attemptNumber, 2);
          expect(assistantMsgs[2].runSummary?.durationMs, 22000);
          expect(assistantMsgs[2].runSummary?.attemptNumber, 1);

          // Each message shows its own duration simultaneously.
          expect(find.text('用时 12 秒'), findsOneWidget);
          expect(find.text('用时 15 秒'), findsOneWidget);
          expect(find.text('用时 22 秒'), findsOneWidget);

          // Expanding Turn 1 only expands Turn 1 (isolated expand state!).
          final Finder turn1Toggle = find.descendant(
            of: find.byKey(
              ValueKey<String>('assistant-run-activity-${assistantMsgs[0].id}'),
            ),
            matching: find.byKey(
              const ValueKey<String>('assistant-run-summary-toggle'),
            ),
          );
          await tester.ensureVisible(turn1Toggle);
          await tester.pumpAndSettle();
          await tester.tap(turn1Toggle);
          await tester.pumpAndSettle();
          expect(find.text('第一轮命中 2 条规则'), findsOneWidget);
          expect(find.text('第二轮命中 3 条规则'), findsNothing);

          // Switch to a second conversation and back: summaries & Turn 1 expand state must stay isolated and intact.
          final String firstConversationId =
              container.history.selectedConversation!.id;
          container.history.createConversation(useGlobalMode: true);
          await tester.pumpAndSettle();
          expect(find.text('用时 12 秒'), findsNothing);
          container.history.selectConversation(firstConversationId);
          await tester.pumpAndSettle();
          expect(find.text('用时 12 秒'), findsOneWidget);
          expect(find.text('用时 15 秒'), findsOneWidget);
          expect(find.text('用时 22 秒'), findsOneWidget);
          expect(find.text('第一轮命中 2 条规则'), findsOneWidget);
          expect(find.text('第二轮命中 3 条规则'), findsNothing);

          // Commit persistence, simulate app restart into a brand new container!
          await container.history.commitConversationState();
          expect(store.stored, isNotNull);
          expect(store.stored!, contains('第一轮命中 2 条规则'));
          expect(store.stored!, isNot(contains('"reasoning"')));

          final ProviderContainer restarted = await buildWorkspace(
            configure: false,
          );
          addTearDown(restarted.dispose);
          await restarted.history.restore();
          restarted.history.openGlobalAssistant();
          await mount(restarted);

          expect(find.text('用时 12 秒'), findsOneWidget);
          expect(find.text('用时 15 秒'), findsOneWidget);
          expect(find.text('用时 22 秒'), findsOneWidget);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 10));
        },
      );
    }
  });

  testWidgets('MessageBubble shows stopped/interrupted badges and hides verified source on non-complete states', (WidgetTester tester) async {
    final AppCopy copy = AppCopy(AppLanguage.zhHans);
    final DateTime ts = DateTime.utc(2026, 12, 16, 12, 0, 0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              MessageBubble(
                message: ChatMessage(
                  id: 'c1',
                  role: ChatRole.assistant,
                  text: '半句被打断内容',
                  timestamp: ts,
                  state: ChatMessageState.cancelled,
                  source: AnswerSource.rulebook,
                  canRetry: true,
                  retryPrompt: 'q',
                ),
                onSpeak: () {},
                onCopy: () {},
                onRetry: () {},
                palette: PaletteRegistry.spatialCinema,
                copy: copy,
              ),
              MessageBubble(
                message: ChatMessage(
                  id: 'i1',
                  role: ChatRole.assistant,
                  text: '中断片段',
                  timestamp: ts,
                  state: ChatMessageState.incomplete,
                  source: AnswerSource.rulebook,
                  canRetry: true,
                  retryPrompt: 'q',
                ),
                onSpeak: () {},
                onCopy: () {},
                onRetry: () {},
                palette: PaletteRegistry.spatialCinema,
                copy: copy,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('已停止生成'), findsOneWidget);
    expect(find.text('回答已中断'), findsOneWidget);
    // Verified rulebook badge must NEVER appear on cancelled/incomplete messages.
    expect(find.text(copy.answerSourceRulebook), findsNothing);
    // Speak button must NEVER appear on non-complete messages.
    expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
  });
}
