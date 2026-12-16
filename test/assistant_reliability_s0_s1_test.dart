import 'dart:async';

import 'package:app_ai_assistant/model_access.dart' show AiModel;
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_run.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/assistant/state/assistant_turn_diagnostics.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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

class _HoldingTts extends TtsService {
  final List<String> spoken = <String>[];
  Completer<void>? pendingSpeak;

  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize(AppLanguage language) async {}

  @override
  Future<void> setLanguage(AppLanguage language) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    final Completer<void>? gate = pendingSpeak;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
  }

  @override
  Future<void> stop() async {
    final Completer<void>? gate = pendingSpeak;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }
}

class _ScriptedAiService extends Fake implements AiService {
  StreamController<BoardGameAiStreamEvent>? activeController;
  int callCount = 0;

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
    callCount++;
    final StreamController<BoardGameAiStreamEvent> controller =
        StreamController<BoardGameAiStreamEvent>();
    activeController = controller;
    return controller.stream;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  for (final bool desktop in <bool>[true, false]) {
    testWidgets(
      '40s waiting -> 41s atomic body+timer commit, TTS excluded from duration, and S0 trace recorded (desktop=$desktop)',
      (WidgetTester tester) async {
        final _ControlledClock controlled = _ControlledClock();
        final _ScriptedAiService aiService = _ScriptedAiService();
        final _HoldingTts tts = _HoldingTts();
        final ProviderContainer container = createTestWorkspace(
          preferencesService: PreferencesService(),
          aiService: aiService,
          gameManifestService: FixtureGameManifestService(),
          remoteAssetService: RemoteAssetService(),
          speechService: SpeechService(),
          ttsService: tts,
          conversationStore: const ConversationStore(browserStorage: true),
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

        await tester.binding.setSurfaceSize(
          desktop ? const Size(1280, 800) : const Size(390, 844),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.buildTheme(container.palette),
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

        // Start turn at t = 0s.
        final Future<bool> sendFuture = container.runs.sendPrompt(
          '攻击牌是什么效果？',
          useGlobalMode: true,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // 0s: summary bar immediately visible, no blank bubble.
        expect(find.text('正在准备回答'), findsOneWidget);
        expect(find.text(' · 已用 0 秒'), findsOneWidget);
        expect(find.text('正在回答…'), findsNothing);

        // 6s: server runStarted replaces client-* runId; timer MUST NOT reset!
        controlled.setSeconds(6);
        aiService.activeController!.add(
          BoardGameAiStreamEvent(
            runEvent: AiRunEvent(
              runId: 'server-run-1',
              sequence: 0,
              type: AiRunEventType.runStarted,
              timestamp: controlled.now,
            ),
          ),
        );
        aiService.activeController!.add(
          BoardGameAiStreamEvent(
            runEvent: AiRunEvent(
              runId: 'server-run-1',
              sequence: 1,
              type: AiRunEventType.toolStarted,
              timestamp: controlled.now,
              stageId: 'search_game_rules',
              toolName: 'search_game_rules',
              toolCallId: 'tool-1',
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('正在检索规则库'), findsOneWidget);
        expect(find.text(' · 已用 6 秒'), findsOneWidget);

        // 40s: all tools complete, model still generating -> continuous waiting feedback!
        controlled.setSeconds(40);
        aiService.activeController!.add(
          BoardGameAiStreamEvent(
            runEvent: AiRunEvent(
              runId: 'server-run-1',
              sequence: 2,
              type: AiRunEventType.toolCompleted,
              timestamp: controlled.now,
              stageId: 'search_game_rules',
              toolName: 'search_game_rules',
              toolCallId: 'tool-1',
              status: 'succeeded',
              detail: '找到 4 条相关规则',
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('正在整理回答'), findsOneWidget);
        expect(find.text(' · 已用 40 秒'), findsOneWidget);
        // Active run is expanded by default so completed steps are immediately visible.
        expect(find.text('已找到相关规则'), findsOneWidget);
        expect(find.text('找到 4 条相关规则'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('assistant-run-summary-toggle')),
            matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
          ),
          findsOneWidget,
        );

        // 41s: final answer arrives; TTS hangs for 24s -> timer freezes at 41s and body is visible immediately!
        controlled.setSeconds(41);
        final Completer<void> ttsGate = Completer<void>();
        tts.pendingSpeak = ttsGate;
        aiService.activeController!.add(
          BoardGameAiStreamEvent(
            isDone: true,
            answer: BoardGameAiAnswer(
              text:
                  '的**攻击牌（Attack）**基本效果\uE200cite\uE202E9a1b2c3d4e01\uE201：立刻结束你的回合。',
              source: AnswerSource.rulebook,
              citations: const <RuleCitation>[
                RuleCitation(
                  sourceType: 'rulebook',
                  sourceId: 'ek-1',
                  title: '炸弹猫咪规则书',
                  sourceAuthority: 'official',
                  editionScope: 'verified',
                  edition: '2019 英文原版（EK-2023-24-r4）',
                  page: 2,
                  section: '2019 英文原版（EK-2023-24-r4） / 行动牌 / 攻击牌（Attack）',
                ),
              ],
            ),
          ),
        );
        await aiService.activeController!.close();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Same frame: body + frozen 41s duration visible and auto-collapsed even while TTS is still playing!
        expect(find.text('用时 41 秒'), findsOneWidget);
        expect(find.text('已找到相关规则'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('assistant-run-summary-toggle')),
            matching: find.byIcon(Icons.chevron_right_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('的攻击牌（Attack）基本效果：立刻结束你的回合。', findRichText: true),
          findsOneWidget,
        );
        expect(tts.spoken, hasLength(1));
        expect(tts.spoken.single, isNot(contains('\uE200')));
        expect(tts.spoken.single, isNot(contains('E9a1b2c3d4e01')));

        // Advance clock +24s while TTS is still running -> duration stays frozen at 41s.
        controlled.setSeconds(65);
        await tester.pump(const Duration(seconds: 24));
        expect(find.text('用时 41 秒'), findsOneWidget);

        ttsGate.complete();
        expect(await sendFuture, isTrue);
        await tester.pumpAndSettle();
        expect(find.text('用时 41 秒'), findsOneWidget);

        // Verify S0 anonymous diagnostics recorded full milestones & tool timings.
        final AssistantTurnDiagnostics diagnostics = container.read(
          assistantTurnDiagnosticsProvider,
        );
        expect(diagnostics.recentTraces, hasLength(1));
        final AssistantTurnTrace trace = diagnostics.recentTraces.single;
        expect(trace.terminalStatus, 'completed');
        expect(trace.finalBodyNonEmpty, isTrue);
        expect(trace.terminalArrivedMs, 41000);
        expect(trace.messageReplacedMs, 41000);
        expect(trace.speechStartedMs, 41000);
        expect(trace.firstLayoutMs, isNotNull);
        expect(trace.firstVisibleInViewportMs, isNotNull);
        expect(trace.toolTimings, hasLength(1));
        expect(trace.toolTimings.single.toolCallId, 'tool-1');
        expect(trace.toolTimings.single.durationMs, 34000);
        expect(aiService.callCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'empty body after citation sanitization never shows green completion and offers retry',
    (WidgetTester tester) async {
      final _ControlledClock controlled = _ControlledClock();
      final _ScriptedAiService aiService = _ScriptedAiService();
      final _HoldingTts tts = _HoldingTts();
      final ProviderContainer container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: aiService,
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: tts,
        conversationStore: const ConversationStore(browserStorage: true),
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
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.buildTheme(container.palette),
            builder: (BuildContext context, Widget? child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: DesktopAssistantPane()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Future<bool> sendFuture = container.runs.sendPrompt(
        '测试空正文',
        useGlobalMode: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      controlled.setSeconds(41);
      aiService.activeController!.add(
        BoardGameAiStreamEvent(
          isDone: true,
          answer: BoardGameAiAnswer(
            text: '\uE200cite\uE202E9a1b2c3d4e01\uE201',
            source: AnswerSource.rulebook,
          ),
        ),
      );
      await aiService.activeController!.close();
      await sendFuture;
      await tester.pumpAndSettle();

      expect(find.text('未收到完整回答'), findsOneWidget);
      expect(find.text('用时 41 秒'), findsNothing);
      expect(find.text(' · 用时 41 秒'), findsOneWidget);
      expect(find.byTooltip('重试'), findsOneWidget);

      final AssistantTurnTrace trace = container
          .read(assistantTurnDiagnosticsProvider)
          .recentTraces
          .single;
      expect(trace.terminalStatus, 'incomplete');
      expect(trace.finalBodyNonEmpty, isFalse);
      expect(trace.errorCategory, 'empty_body');

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'stopping transitions to 正在停止 immediately and settles to 已停止 · 用时 12 秒',
    (WidgetTester tester) async {
      final _ControlledClock controlled = _ControlledClock();
      final _ScriptedAiService aiService = _ScriptedAiService();
      final _HoldingTts tts = _HoldingTts();
      final ProviderContainer container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: aiService,
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: tts,
        conversationStore: const ConversationStore(browserStorage: true),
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
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.buildTheme(container.palette),
            builder: (BuildContext context, Widget? child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const AssistantChatScreen(useGlobalMode: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Future<bool> sendFuture = container.runs.sendPrompt(
        '测试停止',
        useGlobalMode: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      controlled.setSeconds(12);
      await container.runs.stopGenerating(useGlobalMode: true);
      await sendFuture;
      await tester.pumpAndSettle();

      expect(find.text('已停止'), findsOneWidget);
      expect(find.text(' · 用时 12 秒'), findsOneWidget);

      final AssistantTurnTrace trace = container
          .read(assistantTurnDiagnosticsProvider)
          .recentTraces
          .single;
      expect(trace.terminalStatus, 'cancelled');
      expect(trace.stoppedMs, 12000);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
