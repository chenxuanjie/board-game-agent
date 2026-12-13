import 'dart:async';
import 'dart:convert';

import 'package:app_ai_assistant/logic.dart';
import 'package:http/http.dart' as http;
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
import '../models/ai_api_config.dart';
import 'ai_service.dart';

enum RankingOpenResult { opened, alreadyOpen, unavailable }

final class AgUiConversation {
  AgUiConversation(
    http.Client client, {
    required this.openRankings,
    this.bindTools,
    FlutterSecureStorage? receiptStorage,
  }) : _runner = AgUiToolRunner(
         AgUiClient(
           client: client,
           endpoint: Uri.parse(
             '${AiApiConfig.accountTransportOrigin}/v1/agent',
           ),
         ),
         receipts: receiptStorage == null
             ? null
             : _BoardReceipts(receiptStorage),
       );

  final AgUiToolRunner _runner;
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

  Future<AiHealthResult> checkConnection() async {
    final watch = Stopwatch()..start();
    try {
      final info = await _runner.control.status('health');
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

  static const _uuid = Uuid();
  static const _navigation = 'open_rankings';
  static const _ranking = 'get_favorite_rankings';

  Future<void> reset(String conversation) =>
      _runner.reset(_thread(conversation));

  void close() => _runner.close();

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
    final clientRun = _uuid.v4();
    var sequence = 0;
    final output = StringBuffer();
    final localized = language == AppLanguage.zhHans;
    var receivedEvidence = false;
    String? evidenceError;
    bool rulesetUnavailable() => evidenceError == 'ruleset_unavailable';
    void recordCitations(Object? entries) {
      if (entries is! List) return;
      for (final item in entries) {
        if (item is! Map<String, dynamic>) continue;
        final citation = RuleCitation.fromMap(item);
        citations['${citation.sourceId}:${citation.page}:${citation.lineStart}:${citation.section}'] =
            citation;
      }
    }

    void recordEvidence(Object? payload) {
      if (payload is String) {
        try {
          payload = jsonDecode(payload);
        } on FormatException {
          return;
        }
      }
      if (payload is! Map) return;
      final code = payload['code'];
      if (code == 'ruleset_unavailable' ||
          (!receivedEvidence &&
              (code == 'game_not_found_or_ambiguous' ||
                  code == 'no_rule_evidence'))) {
        evidenceError = code as String;
      }
      if (payload['code'] != 'rule_evidence' ||
          payload['status'] != 'succeeded') {
        return;
      }
      receivedEvidence = true;
      evidenceError = null;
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

    Future<AgUiToolResult> execute(
      String name,
      String callId,
      Map<String, dynamic> arguments,
      Future<void> abort,
    ) async {
      if (name == _navigation) {
        final String status;
        if (dispatcher != null && dispatcher.names.contains(name)) {
          final receipt = await dispatcher
              .prepare(name, callId, arguments)
              .execute(abort);
          status = receipt.succeeded ? receipt.code : 'unavailable';
        } else {
          status = switch (await openRankings(abort)) {
            RankingOpenResult.opened => 'opened',
            RankingOpenResult.alreadyOpen => 'already_open',
            RankingOpenResult.unavailable => 'unavailable',
          };
        }
        return (status: status, payload: {'status': status});
      }
      final result = await dispatcher!
          .prepare(name, callId, arguments)
          .execute(abort);
      return (
        status: result.succeeded ? result.code : 'unavailable',
        payload: result.toJson(),
      );
    }

    try {
      yield activity(AiRunEventType.runStarted);
      var answering = false;
      await for (final step in _runner.run(
        thread: _thread(conversation),
        messageId: messageId,
        prompt: prompt,
        options: options,
        history: history
            .takeWhile((m) => m.id != messageId)
            .where((m) => m.state == ChatMessageState.complete)
            .map(
              (m) => AssistantMessage(
                id: m.id,
                text: m.text,
                role: m.role == ChatRole.user
                    ? AssistantRole.user
                    : AssistantRole.assistant,
              ),
            ),
        tools: names,
        serverTools: const {_ranking},
        argumentlessTools: const {_navigation},
        execute: execute,
        abortTrigger: abortTrigger,
      )) {
        switch (step) {
          case AgUiRecovered(:final state):
            recordCitations(state['citations']);
            final unavailable = state['evidenceError'] == 'ruleset_unavailable';
            final text = unavailable
                ? _unavailableEdition(language)
                : only && citations.isEmpty
                ? _insufficientText(language, state['evidenceError'] as String?)
                : state['text'] as String;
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

          case AgUiResuming(:final payload):
            recordEvidence(payload);
          case AgUiDelta(:final text):
            if ((only && !receivedEvidence) || rulesetUnavailable()) continue;
            if (!answering) {
              answering = true;
              yield activity(AiRunEventType.stageStarted);
            }
            output.write(text);
            yield BoardGameAiStreamEvent(delta: text);
          case AgUiToolStarted(:final name):
            yield activity(AiRunEventType.toolStarted, tool: name);
          case AgUiToolCompleted(:final name, :final content, :final status):
            recordEvidence(content);
            yield activity(
              AiRunEventType.toolCompleted,
              tool: name,
              status:
                  status ??
                  (content is String &&
                          content.contains('"rankings_unavailable"')
                      ? 'unavailable'
                      : null),
            );
          case AgUiFinished():
            final text = rulesetUnavailable()
                ? _unavailableEdition(language)
                : only && !receivedEvidence
                ? _insufficientText(language, evidenceError)
                : output.toString().trim();
            if (text.isEmpty) throw const FormatException('agent_protocol');
            if (rulesetUnavailable() || (only && !receivedEvidence)) {
              yield BoardGameAiStreamEvent(delta: text);
            }
            yield activity(AiRunEventType.stageCompleted);
            yield BoardGameAiStreamEvent(
              answer: BoardGameAiAnswer(
                text: text,
                source: receivedEvidence
                    ? AnswerSource.rulebook
                    : (only || rulesetUnavailable()
                          ? AnswerSource.insufficient
                          : AnswerSource.generalAdvice),
                citations: citations.values.toList(),
              ),
              isDone: true,
            );
            return;
        }
      }
    } catch (error) {
      final failure = AssistantFailure.fromError(error);
      final code = switch (failure) {
        AssistantFailure(statusCode: 404) => 'unavailable',
        AssistantFailure(code: 'expired') => 'expired',
        AssistantFailure(kind: AssistantFailureKind.unauthorized) => 'account',
        AssistantFailure(kind: AssistantFailureKind.busy) => 'busy',
        AssistantFailure(kind: AssistantFailureKind.timeout) => 'timeout',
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
    }
  }
}

final class _BoardReceipts implements AgUiReceiptStore {
  const _BoardReceipts(this.storage);
  final FlutterSecureStorage storage;

  String _key(String thread) => 'board_agent_receipt.$thread';

  @override
  Future<String?> read(String thread) => storage.read(key: _key(thread));

  @override
  Future<void> delete(String thread) => storage.delete(key: _key(thread));

  @override
  Future<void> write(String thread, String value) =>
      storage.write(key: _key(thread), value: value);
}

String _insufficientText(AppLanguage language, [String? code]) {
  if (code == 'game_not_found_or_ambiguous') {
    return language == AppLanguage.zhHans
        ? '未识别到目标桌游。请在问题中写明桌游名，或先选择桌游。'
        : 'Name the game in your question or select it first.';
  }
  if (code == 'no_rule_evidence') {
    return language == AppLanguage.zhHans
        ? '当前规则资料未覆盖这个问题。可以 补充问题细节，或切换为智能补充。'
        : 'The current rules do not cover this question. Try a more specific question or allow AI supplementation.';
  }
  return language == AppLanguage.zhHans
      ? '现有规则资料不足，无法确认。'
      : 'The available rules do not establish an answer.';
}

String _unavailableEdition(AppLanguage language) =>
    language == AppLanguage.zhHans
    ? '当前知识库未收录你指定的规则印次。'
    : 'The current knowledge base does not cover the requested rule edition.';
