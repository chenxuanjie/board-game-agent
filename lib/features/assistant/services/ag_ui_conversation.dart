import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';
import 'package:crypto/crypto.dart';
import 'package:app_ai_assistant/model_access.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/localization/app_language.dart';
import '../models/ai_run.dart';
import '../models/answer_source.dart';
import '../models/board_game_ai_answer.dart';
import '../models/chat_message.dart';
import '../models/rule_citation.dart';
import 'ag_ui_transport.dart';
import 'agent_tool_dispatcher.dart';
import 'ai_service.dart';

enum RankingOpenResult { opened, alreadyOpen, unavailable }

final class AgUiConversation {
  AgUiConversation(
    this._transport, {
    required this.openRankings,
    this.bindTools,
    this.receiptStorage,
  });

  final AgUiTransport _transport;
  final FlutterSecureStorage? receiptStorage;
  final AgentToolDispatcher Function(
    String conversation,
    String prompt,
    AppLanguage language,
    List<ChatMessage> history,
  )?
  bindTools;
  final Future<RankingOpenResult> Function(Future<void>) openRankings;
  String _thread(String conversation) =>
      sha256.convert(utf8.encode(conversation)).toString();

  String _receiptKey(String thread) => 'board_agent_receipt.$thread';

  Future<AiHealthResult> checkConnection() async {
    final watch = Stopwatch()..start();
    try {
      final info = await _transport.status('health');
      final ready = info?['status'] == 'ready';
      return AiHealthResult(
        success: ready,
        message: ready ? 'Agent ready' : 'Agent unavailable',
        latency: watch.elapsed,
      );
    } on Exception {
      return AiHealthResult(
        success: false,
        message: 'Agent unavailable',
        latency: watch.elapsed,
      );
    }
  }

  final _active = <String, void Function()>{};
  static const _uuid = Uuid();
  static const _navigation = 'open_rankings';
  static const _ranking = 'get_favorite_rankings';

  Future<void> reset(String conversation) async {
    final thread = _thread(conversation);
    _active[conversation]?.call();
    await _transport.deleteThread(thread);
    await receiptStorage?.delete(key: _receiptKey(thread));
  }

  void close() {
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
    List<ChatMessage> history = const [],
    Map<String, Object?>? options,
  }) async* {
    final dispatcher = bindTools?.call(conversation, prompt, language, history);
    final only = options?['knowledge_only'] == true;
    final names = options?['indexed_context'] != null
        ? <String>{}
        : only
        ? {
            if (dispatcher?.names.contains('get_rule_evidence') == true)
              'get_rule_evidence',
          }
        : {_navigation, ...?dispatcher?.names};
    final citations = <String, RuleCitation>{};
    final cancelled = Completer<void>();
    var timedOut = false;
    var explicitlyStopped = false;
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

    void cancelRun() {
      explicitlyStopped = true;
      stop();
    }

    if (abortTrigger != null) unawaited(abortTrigger.then((_) => cancelRun()));
    _active[conversation]?.call();
    _active[conversation] = cancelRun;
    final thread = _thread(conversation);
    final receiptKey = _receiptKey(thread);
    final clientRun = _uuid.v4();
    String? activeRun;
    String? pausedRun;
    var sequence = 0;
    var requests = 0;
    final output = StringBuffer();
    final toolNames = <String, String>{};
    final executed = <String>{};
    final completedTools = <String>{};
    final localized = language == AppLanguage.zhHans;
    var done = false;
    var receivedEvidence = false;
    var rulesetUnavailable = false;
    void recordCitations(Object? entries) {
      if (entries is! List) return;
      for (final item in entries) {
        if (item is! Map<String, dynamic>) continue;
        final citation = RuleCitation.fromMap(item);
        citations['${citation.sourceId}:${citation.page}'] = citation;
      }
    }

    void recordEvidence(Object? payload) {
      if (payload is! Map) return;
      rulesetUnavailable |= payload['code'] == 'ruleset_unavailable';
      if (payload['code'] != 'rule_evidence' ||
          payload['status'] != 'succeeded') {
        return;
      }
      receivedEvidence = true;
      final data = payload['data'];
      if (data is Map && data['matches'] is List) {
        for (final match in data['matches'] as List) {
          if (match is Map) recordCitations(match['citations']);
        }
      }
    }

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
      if (receiptStorage != null) {
        final state = await _transport.status(thread);
        if (cancelled.isCompleted) return;
        if (state?['messageId'] == messageId) {
          if (state?['state'] == 'completed' && state?['text'] is String) {
            recordCitations(state!['citations']);
            final unavailable = state['evidenceError'] == 'ruleset_unavailable';
            final text = unavailable
                ? _unavailableEdition(language)
                : only && citations.isEmpty
                ? _insufficientText(language)
                : state['text'] as String;
            done = true;
            yield BoardGameAiStreamEvent(
              delta: text,
              answer: BoardGameAiAnswer(
                text: text,
                source: citations.isNotEmpty
                    ? AnswerSource.rulebook
                    : (only || unavailable
                          ? AnswerSource.insufficient
                          : AnswerSource.generalAdvice),
                citations: citations.values.toList(),
              ),
              isDone: true,
            );
            return;
          }
          if (state?['state'] == 'expired') {
            throw const _AgentFailure('expired');
          }
          if (state?['state'] == 'waiting') {
            final saved = await receiptStorage!.read(key: receiptKey);
            final pending = state?['interrupt'] as Map?;
            final cached = saved == null ? null : jsonDecode(saved) as Map;
            if (state?['receipt'] case final Map<String, dynamic> receipt) {
              resume = receipt;
            } else if (cached?['messageId'] == messageId &&
                cached?['receipt'] is Map<String, dynamic> &&
                cached?['receipt']['interruptId'] == pending?['id']) {
              resume = cached!['receipt'] as Map<String, dynamic>;
            } else if (pending?['id'] case final String id) {
              resume = {'interruptId': id, 'status': 'cancelled'};
            }
          }
        }
        recordEvidence(resume?['payload']);
      }
      var renewed = false;
      while (!cancelled.isCompleted && requests < 9) {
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
            if (resume == null && options != null) 'options': options,
            if (resume == null && history.isNotEmpty)
              'history': _priorHistory(history, messageId),
            if (resume == null)
              'tools': [
                for (final name in names)
                  {
                    'name': name,
                    'description': name,
                    'parameters': {'type': 'object'},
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
                  if ((only && !receivedEvidence) || rulesetUnavailable) {
                    continue;
                  }
                  if (!answering) {
                    answering = true;
                    yield activity(AiRunEventType.stageStarted);
                  }
                  output.write(delta);
                  yield BoardGameAiStreamEvent(delta: delta);
                }
              case 'TOOL_CALL_START' when started:
                final id = event['toolCallId'], name = event['toolCallName'];
                if (id is String &&
                    name is String &&
                    (names.contains(name) || name == _ranking)) {
                  if (!toolNames.containsKey(id)) {
                    toolNames[id] = name;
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
          if (error.detail == 'agent_thread_limit' &&
              resume == null &&
              !renewed) {
            renewed = true;
            await _transport.deleteThread(thread, rotate: true);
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
          final text = rulesetUnavailable
              ? _unavailableEdition(language)
              : only && !receivedEvidence
              ? _insufficientText(language)
              : output.toString().trim();
          if (text.isEmpty) throw const FormatException('agent_protocol');
          done = true;
          unawaited(
            receiptStorage?.delete(key: receiptKey).catchError((Object _) {}),
          );
          if (rulesetUnavailable || (only && !receivedEvidence)) {
            yield BoardGameAiStreamEvent(delta: text);
          }
          yield activity(AiRunEventType.stageCompleted);
          yield BoardGameAiStreamEvent(
            answer: BoardGameAiAnswer(
              text: text,
              source: receivedEvidence
                  ? AnswerSource.rulebook
                  : (only || rulesetUnavailable
                        ? AnswerSource.insufficient
                        : AnswerSource.generalAdvice),
              citations: citations.values.toList(),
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
            !names.contains(toolNames[callId]) ||
            !executed.add(callId)) {
          throw const FormatException('agent_protocol');
        }
        if (cancelled.isCompleted) return;
        if (requests == 9) {
          throw const _AgentFailure('timeout');
        }
        final name = toolNames[callId]!;
        final Map<String, Object?> payload;
        final String status;
        if (name == _navigation) {
          if (dispatcher != null && dispatcher.names.contains(_navigation)) {
            final receipt = await dispatcher
                .prepare(_navigation, callId, const {})
                .execute(cancelled.future);
            status = receipt.succeeded ? receipt.code : 'unavailable';
          } else {
            final result = await openRankings(cancelled.future);
            status = switch (result) {
              RankingOpenResult.opened => 'opened',
              RankingOpenResult.alreadyOpen => 'already_open',
              RankingOpenResult.unavailable => 'unavailable',
            };
          }
          payload = {'status': status};
        } else {
          final metadata = interrupt['metadata'];
          final raw = metadata is Map && metadata['langgraph'] is Map
              ? (metadata['langgraph'] as Map)['raw']
              : null;
          if (raw is! Map ||
              raw['tool'] != name ||
              raw['arguments'] is! Map<String, dynamic>) {
            throw const FormatException('agent_tool_arguments');
          }
          final prepared = dispatcher!.prepare(
            name,
            callId,
            raw['arguments'] as Map<String, dynamic>,
          );
          final result = await prepared.execute(cancelled.future);
          payload = result.toJson();
          if (utf8.encode(jsonEncode(payload)).length > 90 * 1024) {
            throw const FormatException('agent_tool_result_size');
          }
          status = result.succeeded ? result.code : 'unavailable';
          recordEvidence(payload);
        }
        checkAbort();
        if (cancelled.isCompleted) return;
        completedTools.add(callId);
        yield activity(
          AiRunEventType.toolCompleted,
          tool: name,
          status: status,
        );
        resume = {'interruptId': id, 'status': 'resolved', 'payload': payload};
        await receiptStorage?.write(
          key: receiptKey,
          value: jsonEncode({'messageId': messageId, 'receipt': resume}),
        );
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
              _AgentFailure(code: 'expired') => 'expired',
              _ => 'failed',
            };
      final message = switch (code) {
        'account' =>
          localized ? '登录已过期，请重新登录' : 'Your session expired. Sign in again.',
        'unavailable' =>
          localized ? '当前后台尚未提供助手接口' : 'The agent endpoint is unavailable.',
        'busy' =>
          localized ? '助手暂时不可用，请稍后重试' : 'The agent is busy. Try again shortly.',
        'expired' =>
          localized
              ? '工具操作已过期。若已执行，请先在相应页面查看结果。'
              : 'The tool action expired. Check the app for its result before trying again.',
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
      if (identical(_active[conversation], cancelRun)) {
        _active.remove(conversation);
      }
      final pending = pausedRun ?? activeRun;
      if (!done &&
          pending != null &&
          (explicitlyStopped || receiptStorage == null)) {
        await _transport.cancel(thread, pending);
      }
    }
  }
}

final class _AgentFailure implements Exception {
  const _AgentFailure(this.code);
  final String code;
}

String _insufficientText(AppLanguage language) => language == AppLanguage.zhHans
    ? '现有规则资料不足，无法确认。'
    : 'The available rules do not establish an answer.';

List<Map<String, String>> _priorHistory(
  List<ChatMessage> history,
  String currentId,
) {
  final messages = <Map<String, String>>[];
  var bytes = 0;
  final previous = history.takeWhile((message) => message.id != currentId);
  for (final message in previous.toList().reversed) {
    if (message.state != ChatMessageState.complete ||
        message.text.trim().isEmpty ||
        !RegExp(r'^[A-Za-z0-9_-]{1,96}$').hasMatch(message.id)) {
      continue;
    }
    final size = utf8.encode(message.text).length;
    if (size > 8000 || bytes + size > 24000 || messages.length == 12) break;
    bytes += size;
    messages.add({
      'id': message.id,
      'role': message.role.name,
      'content': message.text,
    });
  }
  return messages.reversed.toList();
}

String _unavailableEdition(AppLanguage language) =>
    language == AppLanguage.zhHans
    ? '当前知识库未收录你指定的规则印次。'
    : 'The current knowledge base does not cover the requested rule edition.';
