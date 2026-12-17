import 'dart:async';
import 'dart:convert';

import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/ai_run.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_conversation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/state/assistant_turn_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('S3 · AG-UI heartbeat, correlation header, and client timing diagnostics', () {
    test(
      'AgUiConversation forwards X-Correlation-Id and ignores SSE comment heartbeats without emitting early text',
      () async {
        final seenCorrelationIds = <String?>[];
        final client = MockClient.streaming((request, bodyStream) async {
          seenCorrelationIds.add(request.headers['x-correlation-id']);
          final payload =
              jsonDecode(await bodyStream.bytesToString())
                  as Map<String, dynamic>;
          final scope = {
            'threadId': payload['threadId'],
            'runId': payload['runId'],
          };
          final controller = StreamController<List<int>>();
          Future<void>(() async {
            controller.add(
              utf8.encode(
                'data: ${jsonEncode({'type': 'RUN_STARTED', ...scope})}\n\n',
              ),
            );
            controller.add(utf8.encode(': heartbeat\n\n'));
            controller.add(utf8.encode(': heartbeat\n\n'));
            controller.add(
              utf8.encode(
                'data: ${jsonEncode({'type': 'TEXT_MESSAGE_CONTENT', 'messageId': 'm1', 'delta': '最终正文'})}\n\n',
              ),
            );
            controller.add(
              utf8.encode(
                'data: ${jsonEncode({'type': 'RUN_FINISHED', ...scope})}\n\n',
              ),
            );
            await controller.close();
          });
          return http.StreamedResponse(
            controller.stream,
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        });

        final conversation = AgUiConversation(
          client,
          openRankings: (_) async => RankingOpenResult.unavailable,
        );
        final events = await conversation
            .stream(
              conversation: 'global',
              messageId: 'msg-corr-123',
              prompt: '测试心跳',
              language: AppLanguage.zhHans,
              abortTrigger: null,
            )
            .toList();

        expect(seenCorrelationIds, ['msg-corr-123']);
        final deltas = events
            .where((BoardGameAiStreamEvent e) => e.delta.isNotEmpty)
            .map((e) => e.delta)
            .toList();
        expect(deltas, ['最终正文']);
        expect(
          events.where((e) => e.runEvent?.type == AiRunEventType.stageStarted),
          hasLength(1),
        );
        expect(events.last.isDone, isTrue);
        expect(events.last.answer?.text, '最终正文');
      },
    );

    test(
      'AssistantTurnDiagnostics records shared correlationId and keeps firstVisibleTextMs null (never 0) when cancelled/failed before text',
      () {
        var elapsed = Duration.zero;
        final clock = AssistantClock(
          utcNow: () => DateTime.utc(2026, 12, 16, 12, 0, 0).add(elapsed),
          monotonicElapsed: () => elapsed,
        );
        final diagnostics = AssistantTurnDiagnostics(clock: clock);

        // 1. Cancelled before first text (placeholder '已停止生成' must NOT fake firstVisibleTextMs!).
        diagnostics.startTurn(
          turnId: 'turn-cancel',
          conversationId: 'global',
          assistantMessageId: 'a-cancel',
          attempt: 1,
          correlationId: 'u-corr-cancel',
        );
        elapsed = const Duration(seconds: 3);
        diagnostics.recordStopped('turn-cancel');
        diagnostics.recordTerminalArrived(
          'turn-cancel',
          status: 'cancelled',
          bodyLength: 0,
          errorCategory: 'user_cancelled',
        );
        diagnostics.recordMessageReplaced('turn-cancel', bodyLength: 5);
        diagnostics.recordListPublished('turn-cancel');

        final cancelTrace = diagnostics.traceForTurn('turn-cancel')!;
        expect(cancelTrace.correlationId, 'u-corr-cancel');
        expect(cancelTrace.firstVisibleTextMs, isNull);
        expect(cancelTrace.firstTextMissingReason, 'user_cancelled');
        expect(cancelTrace.stoppedMs, 3000);
        expect(cancelTrace.terminalArrivedMs, 3000);

        // 2. Buffered whole-body completion records firstVisibleTextMs on commit, speech excluded from terminal time.
        elapsed = const Duration(seconds: 10);
        diagnostics.startTurn(
          turnId: 'turn-buffered',
          conversationId: 'global',
          assistantMessageId: 'a-buffered',
          attempt: 1,
          correlationId: 'u-corr-buffered',
        );
        elapsed = const Duration(seconds: 22);
        diagnostics.recordTerminalArrived(
          'turn-buffered',
          status: 'completed',
          bodyLength: 42,
        );
        diagnostics.recordMessageReplaced('turn-buffered', bodyLength: 42);
        diagnostics.recordListPublished('turn-buffered');
        elapsed = const Duration(seconds: 25);
        diagnostics.recordSpeechStarted('turn-buffered');

        final bufferedTrace = diagnostics.traceForTurn('turn-buffered')!;
        expect(bufferedTrace.correlationId, 'u-corr-buffered');
        expect(bufferedTrace.firstVisibleTextMs, 12000);
        expect(bufferedTrace.firstTextMissingReason, isNull);
        expect(bufferedTrace.terminalArrivedMs, 12000);
        expect(bufferedTrace.speechStartedMs, 15000);
      },
    );
  });
}
