import 'package:flutter/foundation.dart' show mapEquals;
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
import 'game_expansions.dart';
import '../../games/models/game_info.dart';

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
    GameInfo? game,
  }) async* {
    final dispatcher = bindTools?.call(conversation, prompt, language, history);
    const setting = 'set_game_expansions';
    final config = game != null && game.expansions.isNotEmpty
        ? GameExpansions(game, conversation)
        : null;
    final names = {
      _navigation,
      ...?dispatcher?.names,
      if (config != null) setting,
    };
    final evidence = RuleConfirmation();
    final clientRun = _uuid.v4();
    var sequence = 0;
    final output = StringBuffer();
    final localized = language == AppLanguage.zhHans;
    BoardGameAiAnswer answer(String text) {
      final error = evidence.error;
      final body = switch (error) {
        'ruleset_unavailable' => _unavailableEdition(language),
        'rules_unavailable' =>
          localized
              ? '该桌游的新版规则库尚未录入。'
              : 'Rules are not yet available for this game.',
        'invalid_confirmation' || 'rule_evidence_validation_failed' =>
          localized
              ? '规则依据校验失败，暂时无法给出裁定。'
              : 'The evidence could not be verified.',
        _ => text.trim(),
      };
      if (body.isEmpty) throw const FormatException('agent_protocol');
      final status = evidence.status;
      final prefix = switch (status) {
        'clarify' => localized ? '需要补充条件' : 'Clarification needed',
        'conflict' => localized ? '规则存在冲突' : 'Conflicting rules',
        'insufficient' => localized ? '依据不足' : 'Insufficient evidence',
        _ => '',
      };
      return BoardGameAiAnswer(
        text: prefix.isEmpty || error != null ? body : '**$prefix**\n\n$body',
        source: evidence.verified
            ? AnswerSource.rulebook
            : evidence.required || error != null
            ? AnswerSource.insufficient
            : AnswerSource.generalAdvice,
        citations: evidence.citations,
      );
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
      if (name == setting && config != null) {
        var active = true;
        unawaited(abort.then((_) => active = false));
        final receipt = await config.save(arguments, current: () => active);
        return (status: receipt['code'] as String, payload: receipt);
      }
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
      if (config != null) {
        final snapshot = await config.load();
        options = {
          ...?options,
          'configuration_version': snapshot.version,
          'enabled_expansion_ids': snapshot.ids,
        };
      }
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
        serverTools: {
          _ranking,
          'get_rule_toc',
          'search_game_rules',
          'read_rule_sections',
          'finalize_rule_evidence',
          if (options?['answer_mode'] == 'smart_supplement') 'web_search_rules',
        },
        argumentlessTools: const {_navigation},
        execute: execute,
        abortTrigger: abortTrigger,
      )) {
        switch (step) {
          case AgUiRecovered(:final state):
            evidence.restore(state, messageId);
            final recovered = answer(state['text'] as String);
            yield BoardGameAiStreamEvent(
              delta: recovered.text,
              answer: recovered,
              isDone: true,
            );
            return;
          case AgUiResuming():
            break;
          case AgUiDelta(:final text):
            if (evidence.error != null) continue;
            if (!answering) {
              answering = true;
              yield activity(AiRunEventType.stageStarted);
            }
            output.write(text);
            yield BoardGameAiStreamEvent(delta: text);
          case AgUiToolStarted(:final name):
            evidence.start(name);
            yield activity(AiRunEventType.toolStarted, tool: name);
          case AgUiToolCompleted(:final name, :final content, :final status):
            evidence.complete(name, content, messageId: messageId);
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
            final completed = answer(output.toString());
            if (output.isEmpty) {
              yield BoardGameAiStreamEvent(delta: completed.text);
            }
            yield activity(AiRunEventType.stageCompleted);
            yield BoardGameAiStreamEvent(answer: completed, isDone: true);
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

String _unavailableEdition(AppLanguage language) =>
    language == AppLanguage.zhHans
    ? '当前知识库未收录你指定的规则印次。'
    : 'The current knowledge base does not cover the requested rule edition.';

final class RuleConfirmation {
  static const _sources = {
    'search_game_rules',
    'read_rule_sections',
    'web_search_rules',
  };
  static const _finalize = 'finalize_rule_evidence';
  final _candidates = <String, RuleCitation>{};
  String? _error;
  String? status;
  bool required = false;
  List<RuleCitation> citations = const [];
  bool get verified =>
      status == 'answered' && citations.isNotEmpty && error == null;
  String? get error =>
      _error ?? (required && status == null ? 'invalid_confirmation' : null);

  void start(String name) {
    if (!_sources.contains(name) && name != _finalize) return;
    if (status != null && name != _finalize) {
      throw const FormatException('evidence_frozen');
    }
    required = true;
  }

  void complete(String name, Object? payload, {String? messageId}) {
    if (!_sources.contains(name) &&
        name != _finalize &&
        name != 'get_rule_toc') {
      return;
    }
    if (payload is String) payload = jsonDecode(payload);
    if (payload is! Map) return;
    final code = payload['code'];
    if (code == 'ruleset_unavailable' || code == 'rules_unavailable') {
      _error = code as String;
      return;
    }
    if (payload['status'] != 'succeeded') return;
    final data = payload['data'];
    if (data is! Map) return;
    if (status != null) return;
    if (name == _finalize && code == 'rule_evidence_finalized' && required) {
      _confirm(
        data,
        recovering:
            messageId != null &&
            payload['replayMessageId'] == messageId &&
            _candidates.isEmpty,
      );
    } else if (_sources.contains(name) && code == 'rule_evidence') {
      if (_error == 'rules_unavailable') _error = null;
      for (final item in data['citations'] as List? ?? const []) {
        final citation = RuleCitation.fromMap(
          (item as Map).cast<String, dynamic>(),
        );
        final id = citation.evidenceId;
        if (id != null && id.isNotEmpty) _candidates[id] = citation;
      }
    }
  }

  void restore(Map state, String messageId) {
    if (state['state'] != 'completed' || state['messageId'] != messageId) {
      throw const FormatException('invalid_recovered_turn');
    }
    _error = state['evidenceError'] as String?;
    required = state['answerStatus'] != null || _error != null;
    if (required) _confirm(state, recovering: true);
  }

  void _confirm(Map data, {required bool recovering}) {
    final value = data['answerStatus'];
    final ids = data['usedEvidenceIds'];
    final entries = data['citations'];
    final revision = data['publicationRevision'];
    if (!const {
          'answered',
          'clarify',
          'conflict',
          'insufficient',
        }.contains(value) ||
        ids is! List ||
        entries is! List ||
        ids.length != entries.length ||
        ids.toSet().length != ids.length ||
        (ids.isNotEmpty && revision is! int) ||
        (value == 'answered' && ids.isEmpty) ||
        (value == 'conflict' && ids.length < 2)) {
      return;
    }
    final checked = <RuleCitation>[];
    for (final (i, item) in entries.indexed) {
      if (item is! Map || ids[i] is! String || (ids[i] as String).isEmpty) {
        return;
      }
      final c = RuleCitation.fromMap(item.cast<String, dynamic>());
      if (c.evidenceId != ids[i] || c.publicationRevision != revision) return;
      if (!recovering && !mapEquals(_candidates[ids[i]]?.toMap(), c.toMap())) {
        return;
      }
      checked.add(c);
    }
    status = value as String;
    citations = List.unmodifiable(checked);
  }
}
