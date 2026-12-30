import 'package:board_game_agent/features/assistant/models/ai_run.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/state/assistant_turn_diagnostics.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/ui/shared/assistant/ai_run_activity.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final AppCopy copy = AppCopy(AppLanguage.zhHans);

  AiRunEvent event({
    required int sequence,
    required AiRunEventType type,
    String? stageId,
    AiStageResult? stageResult,
    String? detail,
    int? attempt,
    int? maxAttempts,
  }) {
    return AiRunEvent(
      runId: 'run-1',
      sequence: sequence,
      type: type,
      timestamp: DateTime(2026, 9, 1, 12, 0, sequence),
      stageId: stageId,
      stageResult: stageResult,
      detail: detail,
      attempt: attempt,
      maxAttempts: maxAttempts,
    );
  }

  testWidgets('shows only the current safe activity while running', (
    WidgetTester tester,
  ) async {
    final List<AiRunEvent> events = <AiRunEvent>[
      event(sequence: 0, type: AiRunEventType.runStarted),
      event(
        sequence: 1,
        type: AiRunEventType.stageStarted,
        stageId: 'official',
      ),
      event(
        sequence: 2,
        type: AiRunEventType.responseStreamStarted,
        attempt: 1,
        maxAttempts: 3,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );

    // The activity is a flat list: the stage appears once, without a global
    // run heading wrapping it.
    expect(find.text('正在查阅官方规则'), findsOneWidget);
    expect(find.text('从当前桌游资料中查找依据'), findsOneWidget);
    expect(find.text('rules_lookup'), findsNothing);
    expect(find.text('Agent Run'), findsNothing);
    expect(find.text('执行摘要'), findsNothing);
    expect(find.text('实时运行'), findsNothing);
    expect(find.text('连接过程'), findsNothing);
    expect(find.text('正在重连'), findsNothing);
    await tester.tap(find.text('正在查阅官方规则'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('正在查阅官方规则'), findsOneWidget);
    expect(find.text('从当前桌游资料中查找依据'), findsNothing);
  });

  testWidgets('does not show a reconnect card for a healthy response stream', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: <AiRunEvent>[
              event(sequence: 0, type: AiRunEventType.runStarted),
              event(
                sequence: 1,
                type: AiRunEventType.responseStreamStarted,
                attempt: 1,
                maxAttempts: 3,
              ),
            ],
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );

    expect(find.text('连接过程'), findsNothing);
    expect(find.text('正在重连'), findsNothing);
    expect(find.text('resume'), findsNothing);
  });

  testWidgets('ignores a late run failure after response.completed', (
    WidgetTester tester,
  ) async {
    final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
    final List<AiRunEvent> events = <AiRunEvent>[
      AiRunEvent(
        runId: 'run-late-error',
        sequence: 0,
        type: AiRunEventType.runStarted,
        timestamp: startedAt,
      ),
      AiRunEvent(
        runId: 'run-late-error',
        sequence: 1,
        type: AiRunEventType.stageStarted,
        timestamp: startedAt.add(const Duration(milliseconds: 1)),
        stageId: 'answering',
      ),
      AiRunEvent(
        runId: 'run-late-error',
        sequence: 2,
        type: AiRunEventType.stageCompleted,
        timestamp: startedAt.add(const Duration(milliseconds: 2)),
        stageId: 'answering',
        stageResult: AiStageResult(
          stageId: 'answering',
          scope: const AiKnowledgeScope.general(),
          status: AiStageStatus.answered,
        ),
      ),
      AiRunEvent(
        runId: 'run-late-error',
        sequence: 3,
        type: AiRunEventType.completed,
        timestamp: startedAt.add(const Duration(milliseconds: 3)),
      ),
      // A transport close error delivered after the terminal event must not
      // turn this completed run into a second failure card.
      AiRunEvent(
        runId: 'run-late-error',
        sequence: 4,
        type: AiRunEventType.failed,
        timestamp: startedAt.add(const Duration(milliseconds: 4)),
        errorMessage: 'connection reset after completion',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: false,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );

    expect(find.text('回答未完成'), findsNothing);
    expect(find.text('resume 失败'), findsNothing);
  });

  testWidgets('merges a failed reconnect into the streamed stage', (
    WidgetTester tester,
  ) async {
    final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
    final List<AiRunEvent> events = <AiRunEvent>[
      AiRunEvent(
        runId: 'run-merged-failure',
        sequence: 0,
        type: AiRunEventType.runStarted,
        timestamp: startedAt,
      ),
      AiRunEvent(
        runId: 'run-merged-failure',
        sequence: 1,
        type: AiRunEventType.stageStarted,
        timestamp: startedAt.add(const Duration(milliseconds: 1)),
        stageId: 'answering',
      ),
      AiRunEvent(
        runId: 'run-merged-failure',
        sequence: 2,
        type: AiRunEventType.responseStreamFailed,
        timestamp: startedAt.add(const Duration(milliseconds: 2)),
        detail: '响应尚未完成，连接已中断',
        attempt: 1,
        maxAttempts: 3,
      ),
      AiRunEvent(
        runId: 'run-merged-failure',
        sequence: 3,
        type: AiRunEventType.resumeStarted,
        timestamp: startedAt.add(const Duration(milliseconds: 3)),
        detail: '重新连接事件流（第 2 / 3 次）',
        attempt: 2,
        maxAttempts: 3,
      ),
      AiRunEvent(
        runId: 'run-merged-failure',
        sequence: 4,
        type: AiRunEventType.stageCompleted,
        timestamp: startedAt.add(const Duration(milliseconds: 4)),
        stageId: 'answering',
        stageResult: const AiStageResult(
          stageId: 'answering',
          scope: AiKnowledgeScope.general(),
          status: AiStageStatus.incomplete,
          errorMessage: 'network disconnected',
        ),
      ),
      AiRunEvent(
        runId: 'run-merged-failure',
        sequence: 5,
        type: AiRunEventType.failed,
        timestamp: startedAt.add(const Duration(milliseconds: 5)),
        errorMessage: 'network disconnected',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: false,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('回答未完成'), findsOneWidget);
    expect(find.text('resume 失败'), findsNothing);
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('第 1 次尝试'), findsOneWidget);
    expect(find.textContaining('第 2 次尝试'), findsOneWidget);
  });

  testWidgets('does not invent a retry limit when the event omits it', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiRunActivity(
            events: <AiRunEvent>[
              event(sequence: 0, type: AiRunEventType.runStarted),
              event(
                sequence: 1,
                type: AiRunEventType.stageStarted,
                stageId: 'answering',
              ),
              event(
                sequence: 2,
                type: AiRunEventType.responseStreamFailed,
                attempt: 2,
              ),
            ],
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );
    expect(find.textContaining('第 2 次尝试'), findsOneWidget);
    expect(find.textContaining('共 3 次'), findsNothing);
  });

  testWidgets(
    'keeps reconnect details in the latest stage when active is gone',
    (WidgetTester tester) async {
      final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
      final List<AiRunEvent> events = <AiRunEvent>[
        AiRunEvent(
          runId: 'run-lost-active',
          sequence: 0,
          type: AiRunEventType.runStarted,
          timestamp: startedAt,
        ),
        AiRunEvent(
          runId: 'run-lost-active',
          sequence: 1,
          type: AiRunEventType.stageStarted,
          timestamp: startedAt.add(const Duration(milliseconds: 1)),
          stageId: 'answering',
        ),
        // This terminal stage snapshot models a rebuild that has lost the
        // renderer's active pointer while the same Run is still reconnecting.
        AiRunEvent(
          runId: 'run-lost-active',
          sequence: 2,
          type: AiRunEventType.stageCompleted,
          timestamp: startedAt.add(const Duration(milliseconds: 2)),
          stageId: 'answering',
          stageResult: const AiStageResult(
            stageId: 'answering',
            scope: AiKnowledgeScope.general(),
            status: AiStageStatus.incomplete,
          ),
        ),
        AiRunEvent(
          runId: 'run-lost-active',
          sequence: 3,
          type: AiRunEventType.resumeStarted,
          timestamp: startedAt.add(const Duration(milliseconds: 3)),
          detail: '重新连接事件流（第 2 / 3 次）',
          attempt: 2,
          maxAttempts: 3,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: AiRunActivity(
              events: events,
              isRunning: true,
              palette: PaletteRegistry.spatialCinema,
              copy: copy,
            ),
          ),
        ),
      );

      expect(find.text('resume'), findsNothing);
      expect(find.text('回答未完成'), findsOneWidget);
      expect(find.textContaining('第 2 次尝试'), findsOneWidget);
    },
  );

  testWidgets('folds a temporary connection row into a later stage', (
    WidgetTester tester,
  ) async {
    final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
    final List<AiRunEvent> events = <AiRunEvent>[
      AiRunEvent(
        runId: 'run-late-stage',
        sequence: 0,
        type: AiRunEventType.responseStreamFailed,
        timestamp: startedAt,
        detail: '网络连接不可用',
        attempt: 1,
        maxAttempts: 3,
      ),
      AiRunEvent(
        runId: 'run-late-stage',
        sequence: 1,
        type: AiRunEventType.stageStarted,
        timestamp: startedAt.add(const Duration(milliseconds: 1)),
        stageId: 'answering',
      ),
      AiRunEvent(
        runId: 'run-late-stage',
        sequence: 2,
        type: AiRunEventType.resumeStarted,
        timestamp: startedAt.add(const Duration(milliseconds: 2)),
        detail: '重新连接事件流（第 2 / 3 次）',
        attempt: 2,
        maxAttempts: 3,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );

    expect(find.text('resume'), findsNothing);
    expect(find.text('正在生成回答'), findsOneWidget);
    expect(find.textContaining('第 1 次尝试'), findsOneWidget);
    expect(find.textContaining('第 2 次尝试'), findsOneWidget);
  });

  testWidgets('keeps the completed activity as a flat stage list', (
    WidgetTester tester,
  ) async {
    final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
    final List<AiRunEvent> runningEvents = <AiRunEvent>[
      AiRunEvent(
        runId: 'run-2',
        sequence: 0,
        type: AiRunEventType.runStarted,
        timestamp: startedAt,
      ),
      AiRunEvent(
        runId: 'run-2',
        sequence: 1,
        type: AiRunEventType.stageStarted,
        timestamp: startedAt.add(const Duration(seconds: 1)),
        stageId: 'official',
      ),
    ];
    final List<AiRunEvent> completedEvents = <AiRunEvent>[
      ...runningEvents,
      AiRunEvent(
        runId: 'run-2',
        sequence: 2,
        type: AiRunEventType.stageCompleted,
        timestamp: startedAt.add(const Duration(seconds: 2)),
        stageId: 'official',
        stageResult: AiStageResult(
          stageId: 'official',
          scope: const AiKnowledgeScope.official(gameId: 'game-1'),
          status: AiStageStatus.answered,
          inspectedSources: const <RuleCitation>[
            RuleCitation(
              sourceType: 'official',
              sourceId: 'rules-book',
              title: '波多黎各规则书',
            ),
          ],
          citations: const <RuleCitation>[
            RuleCitation(
              sourceType: 'official',
              sourceId: 'rules-book',
              title: '波多黎各规则书',
              page: 5,
              section: '贸易阶段',
              quote: '船长阶段开始时，船长选择一种商品。',
            ),
          ],
        ),
      ),
      AiRunEvent(
        runId: 'run-2',
        sequence: 3,
        type: AiRunEventType.completed,
        timestamp: startedAt.add(const Duration(seconds: 3)),
      ),
    ];

    Widget buildActivity({
      required List<AiRunEvent> events,
      required bool isRunning,
    }) {
      return MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: isRunning,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      );
    }

    await tester.pumpWidget(
      buildActivity(events: runningEvents, isRunning: true),
    );
    expect(find.text('正在查阅官方规则'), findsOneWidget);

    await tester.pumpWidget(
      buildActivity(events: completedEvents, isRunning: false),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('用时'), findsOneWidget);
    expect(find.text('已查阅官方规则'), findsNothing);
    expect(find.textContaining('资料：波多黎各规则书'), findsNothing);
    expect(find.text('回答已完成'), findsNothing);
    expect(find.text('已完成 · 3s'), findsNothing);
    expect(find.text('查看过程'), findsNothing);

    await tester.tap(find.textContaining('用时'));
    await tester.pumpAndSettle();
    expect(find.text('已查阅官方规则'), findsOneWidget);
    expect(find.textContaining('资料：波多黎各规则书'), findsOneWidget);
    expect(find.text('章节：贸易阶段'), findsOneWidget);
    expect(find.text('页码：第 5 页'), findsOneWidget);
    expect(find.textContaining('引用：船长阶段开始时'), findsOneWidget);

    await tester.tap(find.textContaining('用时'));
    await tester.pumpAndSettle();
    expect(find.textContaining('资料：波多黎各规则书'), findsNothing);
  });

  testWidgets('does not show a later stage before the active stage completes', (
    WidgetTester tester,
  ) async {
    final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
    final List<AiRunEvent> outOfOrderEvents = <AiRunEvent>[
      AiRunEvent(
        runId: 'run-3',
        sequence: 0,
        type: AiRunEventType.runStarted,
        timestamp: startedAt,
      ),
      AiRunEvent(
        runId: 'run-3',
        sequence: 1,
        type: AiRunEventType.stageStarted,
        timestamp: startedAt.add(const Duration(milliseconds: 1)),
        stageId: 'official',
      ),
      // A stale or batched notification must not make the next stage appear
      // while the current stage is still running.
      AiRunEvent(
        runId: 'run-3',
        sequence: 2,
        type: AiRunEventType.stageStarted,
        timestamp: startedAt.add(const Duration(milliseconds: 2)),
        stageId: 'community',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: outOfOrderEvents,
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );

    expect(find.text('正在查阅官方规则'), findsOneWidget);
    expect(find.text('正在查阅社区资料'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: <AiRunEvent>[
              ...outOfOrderEvents,
              AiRunEvent(
                runId: 'run-3',
                sequence: 3,
                type: AiRunEventType.stageCompleted,
                timestamp: startedAt.add(const Duration(milliseconds: 3)),
                stageId: 'official',
                stageResult: AiStageResult(
                  stageId: 'official',
                  scope: const AiKnowledgeScope.official(gameId: 'game-1'),
                  status: AiStageStatus.insufficient,
                ),
              ),
            ],
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );

    expect(find.text('正在查阅社区资料'), findsOneWidget);
  });

  testWidgets('expands during reconnect and collapses after it succeeds', (
    WidgetTester tester,
  ) async {
    final List<AiRunEvent> reconnectingEvents = <AiRunEvent>[
      event(sequence: 0, type: AiRunEventType.runStarted),
      event(
        sequence: 1,
        type: AiRunEventType.stageStarted,
        stageId: 'official',
      ),
      AiRunEvent(
        runId: 'run-1',
        sequence: 2,
        type: AiRunEventType.responseStreamStarted,
        timestamp: DateTime(2026, 9, 1, 12, 0, 2),
        attempt: 1,
        maxAttempts: 3,
      ),
      AiRunEvent(
        runId: 'run-1',
        sequence: 3,
        type: AiRunEventType.responseStreamFailed,
        timestamp: DateTime(2026, 9, 1, 12, 0, 3),
        status: 'timeout',
        detail: 'response.completed 尚未到达',
        attempt: 1,
        maxAttempts: 3,
        lastSequence: 18,
        partialOutputRetained: true,
      ),
      AiRunEvent(
        runId: 'run-1',
        sequence: 4,
        type: AiRunEventType.resumeStarted,
        timestamp: DateTime(2026, 9, 1, 12, 0, 4),
        attempt: 2,
        maxAttempts: 3,
        lastSequence: 18,
        replay: false,
        duplicateUserMessagePrevented: true,
        detail: '从 sequence 18 继续监听（第 2 / 3 次）',
      ),
    ];
    final List<AiRunEvent> recoveredEvents = <AiRunEvent>[
      ...reconnectingEvents,
      AiRunEvent(
        runId: 'run-1',
        sequence: 5,
        type: AiRunEventType.resumeCompleted,
        timestamp: DateTime(2026, 9, 1, 12, 0, 5),
        attempt: 2,
        maxAttempts: 3,
        lastSequence: 19,
        sequenceNumber: 19,
        replay: false,
        duplicateUserMessagePrevented: true,
        detail: '已重新建立事件流，继续监听 sequence 19',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: reconnectingEvents,
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('正在查阅官方规则'), findsOneWidget);
    expect(find.text('resume'), findsNothing);
    expect(find.textContaining('响应尚未完成，连接已中断'), findsOneWidget);
    expect(find.textContaining('已重新建立事件流，继续监听 sequence 19'), findsNothing);
    expect(find.textContaining('第 1 次尝试'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: recoveredEvents,
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('正在查阅官方规则'), findsOneWidget);
    expect(find.text('resume'), findsNothing);
    expect(find.textContaining('第 1 次尝试'), findsOneWidget);
    // Reconnect details remain inside the same stage while the run is active.
    expect(find.textContaining('已重新建立事件流'), findsOneWidget);
    expect(find.textContaining('已重新建立事件流'), findsOneWidget);
  });

  testWidgets('collapses completed details but keeps them user-expandable', (
    WidgetTester tester,
  ) async {
    final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
    final AiRunEvent started = AiRunEvent(
      runId: 'run-collapse',
      sequence: 0,
      type: AiRunEventType.stageStarted,
      timestamp: startedAt,
      stageId: 'official',
    );
    final AiRunEvent completed = AiRunEvent(
      runId: 'run-collapse',
      sequence: 1,
      type: AiRunEventType.stageCompleted,
      timestamp: startedAt.add(const Duration(seconds: 1)),
      stageId: 'official',
      stageResult: AiStageResult(
        stageId: 'official',
        scope: const AiKnowledgeScope.official(gameId: 'game-1'),
        status: AiStageStatus.answered,
      ),
    );

    Widget buildActivity({
      required List<AiRunEvent> events,
      required bool isRunning,
    }) {
      return MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: isRunning,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      );
    }

    await tester.pumpWidget(
      buildActivity(events: <AiRunEvent>[started], isRunning: true),
    );
    expect(find.text('从当前桌游资料中查找依据'), findsOneWidget);

    await tester.pumpWidget(
      buildActivity(events: <AiRunEvent>[started, completed], isRunning: true),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('正在整理回答'), findsOneWidget);
    expect(find.text('资料：波多黎各规则书'), findsNothing);

    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('资料：波多黎各规则书'), findsNothing);
  });

  testWidgets('failed protocol details stay visible while the run retries', (
    WidgetTester tester,
  ) async {
    final List<AiRunEvent> events = <AiRunEvent>[
      event(sequence: 0, type: AiRunEventType.runStarted),
      AiRunEvent(
        runId: 'run-1',
        sequence: 1,
        type: AiRunEventType.responseStreamFailed,
        timestamp: DateTime(2026, 9, 1, 12, 0, 1),
        detail: 'response.completed 尚未到达',
        attempt: 1,
        maxAttempts: 3,
        lastSequence: 18,
        partialOutputRetained: true,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: true,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );
    expect(find.textContaining('第 1 次尝试'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: false,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('正在恢复连接'), findsOneWidget);
    expect(find.textContaining('第 1 次尝试'), findsNothing);
    await tester.tap(find.text('正在恢复连接'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 1 次尝试'), findsOneWidget);
  });

  testWidgets(
    'terminal completion collapses details even when it arrives with the final answer',
    (WidgetTester tester) async {
      final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
      final List<AiRunEvent> runningEvents = <AiRunEvent>[
        AiRunEvent(
          runId: 'run-terminal',
          sequence: 0,
          type: AiRunEventType.stageStarted,
          timestamp: startedAt,
          stageId: 'official',
        ),
        AiRunEvent(
          runId: 'run-terminal',
          sequence: 1,
          type: AiRunEventType.responseStreamFailed,
          timestamp: startedAt.add(const Duration(milliseconds: 1)),
          detail: '响应流中断，准备重连',
          attempt: 1,
          maxAttempts: 3,
        ),
        AiRunEvent(
          runId: 'run-terminal',
          sequence: 2,
          type: AiRunEventType.resumeStarted,
          timestamp: startedAt.add(const Duration(milliseconds: 2)),
          detail: '从 sequence 3 继续监听（第 2 / 3 次）',
          attempt: 2,
          maxAttempts: 3,
        ),
      ];
      final List<AiRunEvent> completedEvents = <AiRunEvent>[
        ...runningEvents,
        AiRunEvent(
          runId: 'run-terminal',
          sequence: 3,
          type: AiRunEventType.resumeCompleted,
          timestamp: startedAt.add(const Duration(milliseconds: 3)),
          attempt: 2,
          maxAttempts: 3,
          detail: '已重新建立事件流，继续监听 sequence 4',
        ),
        AiRunEvent(
          runId: 'run-terminal',
          sequence: 4,
          type: AiRunEventType.stageCompleted,
          timestamp: startedAt.add(const Duration(milliseconds: 4)),
          stageId: 'official',
          stageResult: AiStageResult(
            stageId: 'official',
            scope: const AiKnowledgeScope.official(gameId: 'game-1'),
            status: AiStageStatus.answered,
          ),
        ),
        AiRunEvent(
          runId: 'run-terminal',
          sequence: 5,
          type: AiRunEventType.status,
          timestamp: startedAt.add(const Duration(milliseconds: 5)),
          status: 'response_completed',
        ),
        AiRunEvent(
          runId: 'run-terminal',
          sequence: 6,
          type: AiRunEventType.completed,
          timestamp: startedAt.add(const Duration(milliseconds: 6)),
        ),
      ];

      Widget buildActivity(List<AiRunEvent> events, bool isRunning) {
        return MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: AiRunActivity(
              events: events,
              isRunning: isRunning,
              palette: PaletteRegistry.spatialCinema,
              copy: copy,
            ),
          ),
        );
      }

      await tester.pumpWidget(buildActivity(runningEvents, true));
      expect(find.textContaining('第 1 次尝试'), findsOneWidget);

      await tester.pumpWidget(buildActivity(completedEvents, false));
      await tester.pumpAndSettle();
      expect(find.textContaining('用时'), findsOneWidget);
      expect(find.text('resume'), findsNothing);
      await tester.tap(find.textContaining('用时'));
      await tester.pumpAndSettle();
      expect(find.text('已查阅官方规则'), findsAtLeastNWidgets(1));
      expect(find.text('resume'), findsNothing);
      expect(find.textContaining('第 1 次尝试'), findsOneWidget);
    },
  );

  testWidgets('shows only citation facts that are present', (
    WidgetTester tester,
  ) async {
    final DateTime startedAt = DateTime(2026, 9, 1, 12, 0);
    final List<AiRunEvent> events = <AiRunEvent>[
      AiRunEvent(
        runId: 'run-facts',
        sequence: 0,
        type: AiRunEventType.stageStarted,
        timestamp: startedAt,
        stageId: 'official',
      ),
      AiRunEvent(
        runId: 'run-facts',
        sequence: 1,
        type: AiRunEventType.stageCompleted,
        timestamp: startedAt.add(const Duration(seconds: 1)),
        stageId: 'official',
        stageResult: const AiStageResult(
          stageId: 'official',
          scope: AiKnowledgeScope.official(gameId: 'game-1'),
          status: AiStageStatus.insufficient,
          inspectedSources: <RuleCitation>[
            RuleCitation(
              sourceType: 'official',
              sourceId: 'rules-book',
              title: '规则书',
            ),
          ],
        ),
      ),
      AiRunEvent(
        runId: 'run-facts',
        sequence: 2,
        type: AiRunEventType.completed,
        timestamp: startedAt.add(const Duration(seconds: 2)),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AiRunActivity(
            events: events,
            isRunning: false,
            palette: PaletteRegistry.spatialCinema,
            copy: copy,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('用时'));
    await tester.pumpAndSettle();

    expect(find.text('资料：规则书'), findsOneWidget);
    expect(find.textContaining('页码：'), findsNothing);
    expect(find.textContaining('章节：'), findsNothing);
    expect(find.textContaining('引用：'), findsNothing);
    expect(find.textContaining('detail:'), findsNothing);
  });

  test(
    'formatAssistantElapsed covers 0, 1, 12, 41, 59, 60, 68, and 3665 seconds',
    () {
      expect(
        formatAssistantElapsed(Duration.zero, isChinese: true, active: true),
        '已用 0 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 1),
          isChinese: true,
          active: true,
        ),
        '已用 1 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 12),
          isChinese: true,
          active: false,
        ),
        '用时 12 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 41),
          isChinese: true,
          active: false,
        ),
        '用时 41 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 59),
          isChinese: true,
          active: true,
        ),
        '已用 59 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 60),
          isChinese: true,
          active: true,
        ),
        '已用 1 分 00 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 68),
          isChinese: true,
          active: true,
        ),
        '已用 1 分 08 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 3665),
          isChinese: true,
          active: true,
        ),
        '已用 1 小时 01 分 05 秒',
      );
      expect(
        formatAssistantElapsed(
          const Duration(seconds: 68),
          isChinese: false,
          active: false,
        ),
        'Duration 1m 08s',
      );
    },
  );

  testWidgets(
    'live Codex timer ticks across 0/6/18/40s, freezes at 41s, and stays frozen after +30s',
    (WidgetTester tester) async {
      DateTime now = DateTime.utc(2026, 12, 16, 12, 0, 0);
      Duration mono = Duration.zero;
      final AssistantClock clock = AssistantClock(
        utcNow: () => now,
        monotonicElapsed: () => mono,
      );
      void advanceToSeconds(int seconds) {
        now = DateTime.utc(
          2026,
          12,
          16,
          12,
          0,
          0,
        ).add(Duration(seconds: seconds));
        mono = Duration(seconds: seconds);
      }

      Widget harness({
        required List<AiRunEvent> events,
        required bool isRunning,
        AiRunStatus? runStatus,
        Duration? frozenElapsed,
        bool hasVisibleBody = true,
        bool? initialExpanded,
      }) {
        return MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: AiRunActivity(
              events: events,
              isRunning: isRunning,
              runStatus: runStatus,
              localTurnId: 'turn-41',
              startedAt: DateTime.utc(2026, 12, 16, 12, 0, 0),
              startedMonotonic: Duration.zero,
              frozenElapsed: frozenElapsed,
              hasVisibleBody: hasVisibleBody,
              initialExpanded: initialExpanded,
              clock: clock,
              palette: PaletteRegistry.spatialCinema,
              copy: copy,
            ),
          ),
        );
      }

      // 0s: accepted prompt, before any server tool arrives.
      await tester.pumpWidget(
        harness(events: const <AiRunEvent>[], isRunning: true),
      );
      expect(find.text('正在准备回答'), findsOneWidget);
      expect(find.text(' · 已用 0 秒'), findsOneWidget);

      // 6s: search_game_rules running.
      advanceToSeconds(6);
      final List<AiRunEvent> searchRunning = <AiRunEvent>[
        AiRunEvent(
          runId: 'server-run',
          sequence: 0,
          type: AiRunEventType.runStarted,
          timestamp: now,
        ),
        AiRunEvent(
          runId: 'server-run',
          sequence: 1,
          type: AiRunEventType.toolStarted,
          timestamp: now,
          stageId: 'search_game_rules',
          toolName: 'search_game_rules',
          toolCallId: 'c1',
        ),
      ];
      await tester.pumpWidget(harness(events: searchRunning, isRunning: true));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('正在检索规则库'), findsOneWidget);
      expect(find.text(' · 已用 6 秒'), findsOneWidget);

      // 18s: search done, finalize running.
      advanceToSeconds(18);
      final List<AiRunEvent> finalizeRunning = <AiRunEvent>[
        ...searchRunning,
        AiRunEvent(
          runId: 'server-run',
          sequence: 2,
          type: AiRunEventType.toolCompleted,
          timestamp: now,
          stageId: 'search_game_rules',
          toolName: 'search_game_rules',
          toolCallId: 'c1',
          status: 'succeeded',
          detail: '找到 4 条相关规则',
        ),
        AiRunEvent(
          runId: 'server-run',
          sequence: 3,
          type: AiRunEventType.toolStarted,
          timestamp: now,
          stageId: 'finalize_rule_evidence',
          toolName: 'finalize_rule_evidence',
          toolCallId: 'c2',
        ),
      ];
      await tester.pumpWidget(
        harness(events: finalizeRunning, isRunning: true),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('正在核对引用依据'), findsOneWidget);
      expect(find.text(' · 已用 18 秒'), findsOneWidget);

      // 40s: all tools completed, model still generating -> waiting indicator stays alive!
      advanceToSeconds(40);
      final List<AiRunEvent> allToolsDone = <AiRunEvent>[
        ...finalizeRunning,
        AiRunEvent(
          runId: 'server-run',
          sequence: 4,
          type: AiRunEventType.toolCompleted,
          timestamp: now,
          stageId: 'finalize_rule_evidence',
          toolName: 'finalize_rule_evidence',
          toolCallId: 'c2',
          status: 'succeeded',
          detail: '确认采用 3 条依据',
        ),
      ];
      await tester.pumpWidget(harness(events: allToolsDone, isRunning: true));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('正在整理回答'), findsOneWidget);
      expect(find.text(' · 已用 40 秒'), findsOneWidget);
      expect(
        tester
            .getSize(
              find.byKey(const ValueKey('assistant-run-summary-divider')),
            )
            .width,
        greaterThan(0),
      );
      // Active run is expanded by default and shows completed steps.
      expect(find.text('已找到相关规则'), findsOneWidget);
      expect(find.text('找到 4 条相关规则'), findsOneWidget);
      expect(find.text('已核对引用依据'), findsOneWidget);
      expect(find.text('确认采用 3 条依据'), findsOneWidget);
      // Collapsing and re-expanding during generation keeps timer intact.
      await tester.tap(
        find.byKey(const ValueKey<String>('assistant-run-summary-toggle')),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(' · 已用 40 秒'), findsOneWidget);
      expect(find.text('已找到相关规则'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('assistant-run-summary-toggle')),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(' · 已用 40 秒'), findsOneWidget);
      expect(find.text('已找到相关规则'), findsOneWidget);
      expect(find.text('找到 4 条相关规则'), findsOneWidget);
      expect(find.text('已核对引用依据'), findsOneWidget);
      expect(find.text('确认采用 3 条依据'), findsOneWidget);

      // 41s: completed with visible body -> collapses and freezes at 用时 41 秒.
      advanceToSeconds(41);
      final List<AiRunEvent> completedEvents = <AiRunEvent>[
        ...allToolsDone,
        AiRunEvent(
          runId: 'server-run',
          sequence: 5,
          type: AiRunEventType.completed,
          timestamp: now,
        ),
      ];
      await tester.pumpWidget(
        harness(
          events: completedEvents,
          isRunning: false,
          runStatus: AiRunStatus.completed,
          frozenElapsed: const Duration(seconds: 41),
          hasVisibleBody: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('用时 41 秒'), findsOneWidget);
      expect(find.text('已找到相关规则'), findsNothing);

      // Advance clock by 30s after completion: displayed duration stays frozen.
      advanceToSeconds(71);
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('用时 41 秒'), findsOneWidget);
    },
  );

  testWidgets(
    'missing body at 41s completion never renders green success summary and exposes retry',
    (WidgetTester tester) async {
      bool retried = false;
      final DateTime started = DateTime.utc(2026, 12, 16, 12, 0, 0);
      final List<AiRunEvent> completedEvents = <AiRunEvent>[
        AiRunEvent(
          runId: 'run-empty',
          sequence: 0,
          type: AiRunEventType.runStarted,
          timestamp: started,
        ),
        AiRunEvent(
          runId: 'run-empty',
          sequence: 1,
          type: AiRunEventType.completed,
          timestamp: started.add(const Duration(seconds: 41)),
        ),
      ];

      // Syncing state when terminal arrived before body.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiRunActivity(
              events: completedEvents,
              isRunning: false,
              runStatus: AiRunStatus.completed,
              frozenElapsed: const Duration(seconds: 41),
              hasVisibleBody: false,
              isSyncingBody: true,
              palette: PaletteRegistry.spatialCinema,
              copy: copy,
            ),
          ),
        ),
      );
      expect(find.text('正在同步回答'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsNothing);

      // Confirmed missing body -> explicit incomplete failure + retry.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiRunActivity(
              events: completedEvents,
              isRunning: false,
              runStatus: AiRunStatus.completed,
              frozenElapsed: const Duration(seconds: 41),
              hasVisibleBody: false,
              isSyncingBody: false,
              onRetry: () => retried = true,
              palette: PaletteRegistry.spatialCinema,
              copy: copy,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未收到完整回答'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('assistant-run-summary-retry')),
      );
      expect(retried, isTrue);
    },
  );

  testWidgets(
    'stopping, reduced motion, narrow width, and legacy timestamp-less history behave safely',
    (WidgetTester tester) async {
      final AssistantClock clock = AssistantClock(
        utcNow: () => DateTime.utc(2026, 12, 16, 12, 0, 12),
        monotonicElapsed: () => const Duration(seconds: 12),
      );

      // Reduced motion + stopping + narrow width (220px).
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(220, 600),
              disableAnimations: true,
            ),
            child: Scaffold(
              body: SizedBox(
                width: 220,
                child: AiRunActivity(
                  events: const <AiRunEvent>[],
                  isRunning: true,
                  isStopping: true,
                  startedMonotonic: Duration.zero,
                  clock: clock,
                  palette: PaletteRegistry.spatialCinema,
                  copy: copy,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('正在停止'), findsOneWidget);
      expect(find.text(' · 已用 12 秒'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.timelapse_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Cancelled terminal displays 已停止 · 用时 12 秒.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiRunActivity(
              events: const <AiRunEvent>[],
              isRunning: false,
              runStatus: AiRunStatus.cancelled,
              frozenElapsed: const Duration(seconds: 12),
              clock: clock,
              palette: PaletteRegistry.spatialCinema,
              copy: copy,
            ),
          ),
        ),
      );
      expect(find.text('已停止'), findsOneWidget);
      expect(find.text(' · 用时 12 秒'), findsOneWidget);

      // Legacy history without trustworthy timestamps omits elapsed duration.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiRunActivity(
              events: <AiRunEvent>[
                AiRunEvent(
                  runId: 'legacy-1',
                  sequence: 0,
                  type: AiRunEventType.completed,
                  timestamp: DateTime.utc(2025, 1, 1),
                ),
              ],
              isRunning: false,
              runStatus: AiRunStatus.completed,
              startedAt: DateTime.utc(2025, 1, 1, 12, 5),
              completedAt: DateTime.utc(2025, 1, 1, 12, 0),
              clock: clock,
              palette: PaletteRegistry.spatialCinema,
              copy: copy,
            ),
          ),
        ),
      );
      expect(find.text('已完成'), findsOneWidget);
      expect(find.textContaining('用时'), findsNothing);
    },
  );

  testWidgets(
    'tool outcomes distinguish failure/empty/unavailable/retry without green checks or duplicate subtitles',
    (WidgetTester tester) async {
      final DateTime base = DateTime.utc(2026, 12, 16, 12, 0);
      final List<AiRunEvent> toolEvents = <AiRunEvent>[
        AiRunEvent(
          runId: 'run-tools',
          sequence: 0,
          type: AiRunEventType.runStarted,
          timestamp: base,
        ),
        // 1. Out-of-order completion before start + duplicate completion for same callId.
        AiRunEvent(
          runId: 'run-tools',
          sequence: 1,
          type: AiRunEventType.toolCompleted,
          timestamp: base.add(const Duration(seconds: 1)),
          stageId: 'search_game_rules',
          toolName: 'search_game_rules',
          toolCallId: 'call-1',
          status: 'empty',
        ),
        AiRunEvent(
          runId: 'run-tools',
          sequence: 2,
          type: AiRunEventType.toolStarted,
          timestamp: base.add(const Duration(seconds: 1)),
          stageId: 'search_game_rules',
          toolName: 'search_game_rules',
          toolCallId: 'call-1',
        ),
        AiRunEvent(
          runId: 'run-tools',
          sequence: 3,
          type: AiRunEventType.toolCompleted,
          timestamp: base.add(const Duration(seconds: 2)),
          stageId: 'search_game_rules',
          toolName: 'search_game_rules',
          toolCallId: 'call-1',
          status: 'succeeded',
          detail: 'duplicate should be ignored',
        ),
        // 2. Retry of same tool name succeeds -> prior empty/failed step stays preserved!
        AiRunEvent(
          runId: 'run-tools',
          sequence: 4,
          type: AiRunEventType.toolStarted,
          timestamp: base.add(const Duration(seconds: 3)),
          stageId: 'search_game_rules',
          toolName: 'search_game_rules',
          toolCallId: 'call-2',
        ),
        AiRunEvent(
          runId: 'run-tools',
          sequence: 5,
          type: AiRunEventType.toolCompleted,
          timestamp: base.add(const Duration(seconds: 4)),
          stageId: 'search_game_rules',
          toolName: 'search_game_rules',
          toolCallId: 'call-2',
          status: 'succeeded',
          detail: '找到 3 条相关规则',
        ),
        // 3. Web search unverified -> NOT green check!
        AiRunEvent(
          runId: 'run-tools',
          sequence: 6,
          type: AiRunEventType.toolStarted,
          timestamp: base.add(const Duration(seconds: 5)),
          stageId: 'web_search_rules',
          toolName: 'web_search_rules',
          toolCallId: 'call-web',
        ),
        AiRunEvent(
          runId: 'run-tools',
          sequence: 7,
          type: AiRunEventType.toolCompleted,
          timestamp: base.add(const Duration(seconds: 6)),
          stageId: 'web_search_rules',
          toolName: 'web_search_rules',
          toolCallId: 'call-web',
          status: 'unavailable',
          errorCode: 'web_search_unverified',
        ),
        // 4. Finalize fails with invalid_rule_evidence -> error icon, no raw JSON!
        AiRunEvent(
          runId: 'run-tools',
          sequence: 8,
          type: AiRunEventType.toolStarted,
          timestamp: base.add(const Duration(seconds: 7)),
          stageId: 'finalize_rule_evidence',
          toolName: 'finalize_rule_evidence',
          toolCallId: 'call-fin-1',
        ),
        AiRunEvent(
          runId: 'run-tools',
          sequence: 9,
          type: AiRunEventType.toolCompleted,
          timestamp: base.add(const Duration(seconds: 8)),
          stageId: 'finalize_rule_evidence',
          toolName: 'finalize_rule_evidence',
          toolCallId: 'call-fin-1',
          status: 'failed',
          errorCode: 'invalid_rule_evidence',
          detail: '{"status":"failed","code":"invalid_rule_evidence"}',
        ),
        // 5. Finalize retry returns insufficient -> warning icon (NOT green check!).
        AiRunEvent(
          runId: 'run-tools',
          sequence: 10,
          type: AiRunEventType.toolStarted,
          timestamp: base.add(const Duration(seconds: 9)),
          stageId: 'finalize_rule_evidence',
          toolName: 'finalize_rule_evidence',
          toolCallId: 'call-fin-2',
        ),
        AiRunEvent(
          runId: 'run-tools',
          sequence: 11,
          type: AiRunEventType.toolCompleted,
          timestamp: base.add(const Duration(seconds: 10)),
          stageId: 'finalize_rule_evidence',
          toolName: 'finalize_rule_evidence',
          toolCallId: 'call-fin-2',
          status: 'insufficient',
          detail: '当前资料依据不足',
        ),
        AiRunEvent(
          runId: 'run-tools',
          sequence: 12,
          type: AiRunEventType.completed,
          timestamp: base.add(const Duration(seconds: 11)),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiRunActivity(
                events: toolEvents,
                isRunning: false,
                runStatus: AiRunStatus.completed,
                frozenElapsed: const Duration(seconds: 11),
                initialExpanded: true,
                palette: PaletteRegistry.spatialCinema,
                copy: copy,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Prior empty call preserved alongside later successful retry.
      expect(find.text('未找到适用规则'), findsOneWidget);
      expect(find.text('已找到相关规则'), findsOneWidget);
      expect(find.text('找到 3 条相关规则'), findsOneWidget);
      expect(find.text('duplicate should be ignored'), findsNothing);
      // Web search unverified and finalize failed / insufficient rendered accurately.
      expect(find.text('未能核实外部资料'), findsOneWidget);
      expect(find.text('引用校验失败'), findsOneWidget);
      expect(find.text('当前资料依据不足'), findsOneWidget);
      // Raw JSON never leaks.
      expect(find.textContaining('invalid_rule_evidence'), findsNothing);
      // Only the single explicitly succeeded step gets a green checkmark!
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsNWidgets(3));
      // No duplicated generic title/subtitle.
      expect(find.text('已查询应用资料'), findsNothing);
    },
  );
}
