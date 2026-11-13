import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../../core/localization/app_language.dart';
import '../models/ai_run.dart';
import '../models/answer_source.dart';
import '../models/board_game_ai_answer.dart';
import 'ag_ui_transport.dart';
import 'ai_service.dart';

enum RankingOpenResult { opened, alreadyOpen, unavailable }

final class AgUiConversation {
  AgUiConversation(this._transport, {required this.openRankings});

  final AgUiTransport _transport;
  final Future<RankingOpenResult> Function(Future<void>) openRankings;
  final _threads = <String, String>{};
  final _active = <String, void Function()>{};
  static const _uuid = Uuid();
  static const _navigation = 'open_rankings';
  static const _ranking = 'get_favorite_rankings';

  bool hasThread(String conversation) => _threads.containsKey(conversation);

  Future<void> reset(String conversation) async {
    final thread = _threads.remove(conversation);
    _active[conversation]?.call();
    if (thread != null) await _transport.deleteThread(thread);
  }

  void close() {
    _threads.clear();
    for (final stop in _active.values.toList()) {
      stop();
    }
  }

  Stream<BoardGameAiStreamEvent> stream({
    required String conversation,
    required String messageId,
    required String prompt,
    required AppLanguage language,
    required Future<void>? abortTrigger,
  }) async* {
    final cancelled = Completer<void>();
    var timedOut = false;
    void stop() {
      if (!cancelled.isCompleted) cancelled.complete();
    }

    final deadline = Timer(const Duration(minutes: 3), () {
      timedOut = true;
      stop();
    });

    void checkAbort() {
      if (timedOut) throw const _AgentFailure('timeout');
    }

    if (abortTrigger != null) unawaited(abortTrigger.then((_) => stop()));
    _active[conversation]?.call();
    _active[conversation] = stop;
    final original = _threads.remove(conversation);
    var thread = original ?? _uuid.v4();
    final clientRun = _uuid.v4();
    String? activeRun;
    String? pausedRun;
    var sequence = 0;
    var retryExpiredThread = original != null;
    var requests = 0;
    final output = StringBuffer();
    final toolNames = <String, String>{};
    final executed = <String>{};
    final completedTools = <String>{};
    final localized = language == AppLanguage.zhHans;
    var done = false;

    BoardGameAiStreamEvent activity(
      AiRunEventType type, {
      String? tool,
      String? status,
    }) => BoardGameAiStreamEvent(
      runEvent: AiRunEvent(
        runId: clientRun,
        sequence: sequence++,
        type: type,
        timestamp: DateTime.now(),
        stageId: tool ?? 'answering',
        toolName: tool,
        status: status,
      ),
    );

    Map<String, Object?>? resume;
    try {
      yield activity(AiRunEventType.runStarted);
      var answering = false;
      while (!cancelled.isCompleted && requests < 5) {
        requests++;
        final run = activeRun = _uuid.v4();
        Map<String, dynamic>? finish;
        var started = false;
        final transportAbort = Completer<void>();
        unawaited(
          cancelled.future.then((_) {
            if (!transportAbort.isCompleted) transportAbort.complete();
          }),
        );
        try {
          final input = {
            'threadId': thread,
            'runId': run,
            'messages': resume == null
                ? [
                    {'id': messageId, 'role': 'user', 'content': prompt},
                  ]
                : [],
            'tools': [
              {
                'name': _navigation,
                'description': 'Open the favorite rankings page.',
                'parameters': {
                  'type': 'object',
                  'properties': <String, Object?>{},
                },
              },
            ],
            if (resume != null) 'resume': [resume],
          };
          await for (final event in _transport.run(
            input,
            abort: transportAbort.future,
            stop: () {
              if (!transportAbort.isCompleted) transportAbort.complete();
            },
          )) {
            checkAbort();
            if (cancelled.isCompleted) return;
            if (finish != null) continue;
            switch (event['type']) {
              case 'RUN_STARTED':
                if (started ||
                    event['runId'] != run ||
                    event['threadId'] != thread) {
                  throw const FormatException('agent_protocol');
                }
                started = true;
                pausedRun = null;
              case 'RUN_ERROR':
                throw _AgentFailure(
                  event['code'] == 'agent_timeout' ? 'timeout' : 'failed',
                );
              case 'RUN_FINISHED':
                if (!started ||
                    event['runId'] != run ||
                    event['threadId'] != thread) {
                  throw const FormatException('agent_protocol');
                }
                finish = event;
                if (event['outcome'] case {'type': 'interrupt'}) {
                  pausedRun = run;
                }
              case 'TEXT_MESSAGE_CONTENT' when started:
                final delta = event['delta'];
                if (delta is String && delta.isNotEmpty) {
                  if (!answering) {
                    answering = true;
                    yield activity(AiRunEventType.stageStarted);
                  }
                  output.write(delta);
                  yield BoardGameAiStreamEvent(delta: delta);
                }
              case 'TOOL_CALL_START' when started:
                final id = event['toolCallId'], name = event['toolCallName'];
                if (id is String && (name == _navigation || name == _ranking)) {
                  if (!toolNames.containsKey(id)) {
                    toolNames[id] = name as String;
                    yield activity(AiRunEventType.toolStarted, tool: name);
                  }
                }
              case 'TOOL_CALL_RESULT' when started:
                final id = event['toolCallId'];
                final name = toolNames[id];
                if (id is String && name != null && completedTools.add(id)) {
                  final content = event['content'];
                  yield activity(
                    AiRunEventType.toolCompleted,
                    tool: name,
                    status:
                        content is String &&
                            content.contains('"rankings_unavailable"')
                        ? 'unavailable'
                        : null,
                  );
                }
            }
          }
        } on AgUiHttpError catch (error) {
          activeRun = null;
          if (retryExpiredThread && error.status == 410 && resume == null) {
            retryExpiredThread = false;
            thread = _uuid.v4();
            continue;
          }
          rethrow;
        } finally {
          if (!transportAbort.isCompleted) transportAbort.complete();
        }
        checkAbort();
        if (cancelled.isCompleted) return;
        if (finish == null) throw const FormatException('agent_protocol');
        activeRun = null;
        final outcome = finish['outcome'];
        if (outcome is! Map || outcome['type'] != 'interrupt') {
          if (outcome is Map && outcome['type'] != 'success') {
            throw const FormatException('agent_protocol');
          }
          final text = output.toString().trim();
          if (text.isEmpty) throw const FormatException('agent_protocol');
          _threads[conversation] = thread;
          if (_threads.length > 64) _threads.remove(_threads.keys.first);
          done = true;
          yield activity(AiRunEventType.stageCompleted);
          yield BoardGameAiStreamEvent(
            answer: BoardGameAiAnswer(
              text: text,
              source: AnswerSource.generalAdvice,
            ),
            isDone: true,
          );
          return;
        }
        pausedRun = run;
        final interrupts = outcome['interrupts'];
        if (interrupts is! List ||
            interrupts.length != 1 ||
            interrupts.single is! Map) {
          throw const FormatException('agent_protocol');
        }
        final interrupt = interrupts.single as Map;
        final id = interrupt['id'], callId = interrupt['toolCallId'];
        if (id is! String ||
            callId is! String ||
            interrupt['reason'] != 'client_tool' ||
            toolNames[callId] != _navigation ||
            !executed.add(callId)) {
          throw const FormatException('agent_protocol');
        }
        if (cancelled.isCompleted) return;
        if (requests == 5) {
          throw const _AgentFailure('timeout');
        }
        final result = await openRankings(cancelled.future);
        checkAbort();
        if (cancelled.isCompleted) return;
        final status = switch (result) {
          RankingOpenResult.opened => 'opened',
          RankingOpenResult.alreadyOpen => 'already_open',
          RankingOpenResult.unavailable => 'unavailable',
        };
        completedTools.add(callId);
        yield activity(
          AiRunEventType.toolCompleted,
          tool: _navigation,
          status: status,
        );
        resume = {
          'interruptId': id,
          'status': 'resolved',
          'payload': {'status': status},
        };
      }
    } catch (error) {
      if (cancelled.isCompleted && !timedOut) return;
      final code = timedOut
          ? 'timeout'
          : switch (error) {
              AgUiHttpError(status: 401 || 403) => 'account',
              AgUiHttpError(status: 404) => 'unavailable',
              AgUiHttpError(status: 409 || 429 || 503) => 'busy',
              TimeoutException() || _AgentFailure(code: 'timeout') => 'timeout',
              _ => 'failed',
            };
      final message = switch (code) {
        'account' =>
          localized ? '登录已过期，请重新登录' : 'Your session expired. Sign in again.',
        'unavailable' =>
          localized ? '当前后台尚未提供助手接口' : 'The agent endpoint is unavailable.',
        'busy' =>
          localized ? '助手暂时不可用，请稍后重试' : 'The agent is busy. Try again shortly.',
        'timeout' =>
          localized ? '助手请求超时，请重试' : 'The agent timed out. Try again.',
        _ =>
          localized
              ? '助手请求中断，请重试'
              : 'The agent request was interrupted. Try again.',
      };
      yield BoardGameAiStreamEvent(isFailure: true, errorMessage: message);
    } finally {
      deadline.cancel();
      stop();
      if (identical(_active[conversation], stop)) _active.remove(conversation);
      final pending = pausedRun ?? activeRun;
      if (!done && pending != null) await _transport.cancel(thread, pending);
    }
  }
}

final class _AgentFailure implements Exception {
  const _AgentFailure(this.code);
  final String code;
}
