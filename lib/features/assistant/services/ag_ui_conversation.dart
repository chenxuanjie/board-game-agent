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
import 'assistant_history_filter.dart';
import 'citation_text_sanitizer.dart';
import 'game_expansions.dart';
import '../../games/models/game_info.dart';

enum RankingOpenResult { opened, alreadyOpen, unavailable }

final class AgUiConversation {
  AgUiConversation(
    http.Client client, {
    required this.openRankings,
    this.bindTools,
    FlutterSecureStorage? receiptStorage,
    this.streamFinalAnswer = true,
    this.inlineCitations = true,
  }) : _runner = AgUiToolRunner(
         AgUiClient(
           client: client,
           endpoint: Uri.parse(
             '${AiApiConfig.accountTransportOrigin}/v1/agent',
           ),
         ),
         requestRetries: 4,
         maxRecoveryAttempts: 5,
         receipts: receiptStorage == null
             ? null
             : _BoardReceipts(receiptStorage),
       );

  static const streamFinalAnswerCapability = 'stream-final-answer';
  static const inlineCitationsCapability = 'inline-citations';
  final bool streamFinalAnswer;
  final bool inlineCitations;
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
    String? correlationId,
  }) async* {
    final dispatcher = bindTools?.call(conversation, prompt, language, history);
    final config = game != null && game.expansions.isNotEmpty
        ? GameExpansions(game, conversation)
        : null;
    final names = {_navigation, ...?dispatcher?.names};
    final evidence = RuleConfirmation();
    final clientRun = _uuid.v4();
    var sequence = 0;
    var attempts = 1;
    var reconnecting = false;
    final output = StringBuffer();
    final sanitizer = CitationTextSanitizerBuffer();
    final localized = language == AppLanguage.zhHans;
    BoardGameAiAnswer answer(String text) {
      final error = evidence.error;
      final sanitized = sanitizeAssistantCitationText(text).trim();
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
        _ => sanitized,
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
            : evidence.webSources.isNotEmpty
            ? AnswerSource.web
            : AnswerSource.generalAdvice,
        citations: evidence.required || error != null
            ? evidence.citations
            : evidence.webSources,
      );
    }

    BoardGameAiStreamEvent activity(
      AiRunEventType type, {
      String? tool,
      String? toolCallId,
      String? status,
      String? detail,
      String? errorCode,
      int? attempt,
      int? maxAttempts,
    }) => BoardGameAiStreamEvent(
      runEvent: AiRunEvent(
        runId: clientRun,
        sequence: sequence++,
        type: type,
        timestamp: DateTime.now(),
        stageId: tool ?? 'answering',
        toolName: tool,
        toolCallId: toolCallId,
        status: status,
        detail: detail,
        errorCode: errorCode,
        attempt: attempt,
        maxAttempts: maxAttempts,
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

    final String threadId = _thread(conversation);
    bool aborted = false;
    if (abortTrigger != null) {
      unawaited(abortTrigger.then((_) => aborted = true));
    }
    bool terminalEmitted = false;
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
      final List<AssistantMessage> filteredHistory =
          filterModelConversationHistory(
                history,
                excludeFromMessageId: messageId,
                currentPrompt: prompt,
              )
              .map(
                (ModelHistoryMessage m) => AssistantMessage(
                  id: m.id,
                  text: m.text,
                  role: m.role == ChatRole.user
                      ? AssistantRole.user
                      : AssistantRole.assistant,
                ),
              )
              .toList(growable: false);
      var answering = false;
      await for (final step in _runner.run(
        thread: threadId,
        messageId: messageId,
        prompt: prompt,
        options: options,
        history: filteredHistory,
        tools: names,
        serverTools: {
          _ranking,
          'get_rule_toc',
          'search_game_rules',
          'read_rule_sections',
          'finalize_rule_evidence',
          if (options?['answer_mode'] == 'smart_supplement') 'web_search_rules',
          if (options?['assistant_scope'] == 'global' &&
              options?['answer_mode'] == 'smart_supplement')
            'general_web_search',
        },
        argumentlessTools: const {_navigation},
        execute: execute,
        abortTrigger: abortTrigger,
        correlationId: correlationId ?? messageId,
        capabilities: {
          if (streamFinalAnswer) streamFinalAnswerCapability,
          if (inlineCitations) inlineCitationsCapability,
        },
      )) {
        if (aborted || terminalEmitted) return;
        if (reconnecting && step is! AgUiReconnecting) {
          reconnecting = false;
          yield activity(AiRunEventType.resumeCompleted, status: 'resumed');
        }
        switch (step) {
          case AgUiRecovered(:final state):
            final Object? stateThread = state['threadId'];
            if (stateThread is String &&
                stateThread.isNotEmpty &&
                stateThread != threadId) {
              throw const FormatException('invalid_recovered_thread');
            }
            evidence.restore(state, messageId);
            final recovered = answer(state['text'] as String);
            terminalEmitted = true;
            // Full recovered text replaces any partial draft rather than
            // appending as a delta so duplicate concatenation can never occur.
            yield BoardGameAiStreamEvent(
              answer: recovered,
              isDone: true,
              replaceDraft: true,
            );
            return;
          case AgUiReconnecting(
            :final attempt,
            :final maxAttempts,
            :final reason,
          ):
            reconnecting = true;
            attempts++;
            final why = _reason(reason, localized);
            final label = localized ? '正在重连' : 'Reconnecting';
            yield activity(
              reason == null
                  ? AiRunEventType.resumeStarted
                  : AiRunEventType.retry,
              attempt: attempt,
              maxAttempts: maxAttempts,
              status: 'reconnecting',
              detail: [?why, '$label $attempt/$maxAttempts'].join(' · '),
            );
          case AgUiResuming():
            yield activity(AiRunEventType.status, status: 'resuming_tool');
          case AgUiDelta(:final text):
            if (evidence.error != null) continue;
            final cleanDelta = sanitizer.add(text);
            if (cleanDelta.isEmpty) continue;
            if (!answering) {
              answering = true;
              yield activity(AiRunEventType.stageStarted);
            }
            output.write(cleanDelta);
            yield BoardGameAiStreamEvent(delta: cleanDelta);
          case AgUiToolStarted(:final name, :final callId):
            evidence.start(name);
            yield activity(
              AiRunEventType.toolStarted,
              tool: name,
              toolCallId: callId,
            );
          case AgUiToolCompleted(
            :final name,
            :final content,
            :final callId,
            :final status,
          ):
            evidence.complete(name, content, messageId: messageId);
            final parsed = parseAgUiToolOutcome(
              name,
              content,
              fallbackStatus: status,
              localized: localized,
            );
            yield activity(
              AiRunEventType.toolCompleted,
              tool: name,
              toolCallId: callId,
              status: parsed.status,
              detail: parsed.detail,
              errorCode: parsed.code,
            );
          case AgUiFinished():
            final flushed = sanitizer.finish();
            if (flushed.isNotEmpty && evidence.error == null) {
              if (!answering) {
                answering = true;
                yield activity(AiRunEventType.stageStarted);
              }
              output.write(flushed);
              yield BoardGameAiStreamEvent(delta: flushed);
            }
            final completed = answer(output.toString());
            if (output.isEmpty) {
              yield BoardGameAiStreamEvent(delta: completed.text);
            }
            terminalEmitted = true;
            yield activity(AiRunEventType.stageCompleted);
            yield BoardGameAiStreamEvent(
              answer: completed,
              isDone: true,
              replaceDraft: true,
            );
            return;
        }
      }
    } catch (error) {
      if (aborted || terminalEmitted) return;
      final failure = AssistantFailure.fromError(error);
      final code = switch (failure) {
        AssistantFailure(statusCode: 404) => 'unavailable',
        AssistantFailure(code: 'expired') => 'expired',
        AssistantFailure(kind: AssistantFailureKind.unauthorized) => 'account',
        AssistantFailure(kind: AssistantFailureKind.busy) => 'busy',
        AssistantFailure(kind: AssistantFailureKind.timeout) => 'timeout',
        AssistantFailure(kind: AssistantFailureKind.interrupted) =>
          'interrupted',
        _ => 'failed',
      };
      final detail = _reason(failure.code, localized);
      final message =
          detail ??
          switch (code) {
            'account' =>
              localized
                  ? '登录已过期，请重新登录'
                  : 'Your session expired. Sign in again.',
            'unavailable' =>
              localized ? '当前后台尚未提供助手接口' : 'The agent endpoint is unavailable.',
            'busy' =>
              localized
                  ? '助手暂时不可用，请稍后重试'
                  : 'The agent is busy. Try again shortly.',
            'expired' =>
              localized
                  ? '工具操作已过期。若已执行，请先在相应页面查看结果。'
                  : 'The tool action expired. Check the app for its result before trying again.',
            _ when failure.kind == AssistantFailureKind.inputTooLarge =>
              localized
                  ? '对话或请求超过长度限制，请缩短内容或新建会话'
                  : 'Context or request limit exceeded',
            _ when failure.kind == AssistantFailureKind.storage =>
              localized ? '无法读写会话检查点' : 'Conversation checkpoint unavailable',
            _ when failure.kind == AssistantFailureKind.protocol =>
              localized
                  ? '响应流缺少有效的结束事件或格式不正确'
                  : 'Missing or invalid stream event',
            _ when failure.kind == AssistantFailureKind.connection =>
              localized
                  ? '与助手服务器的网络连接失败'
                  : 'Could not connect to the assistant server',
            'timeout' =>
              localized ? '助手请求超时，请重试' : 'The agent timed out. Try again.',
            _ =>
              localized
                  ? '助手请求中断，请重试'
                  : 'The agent request was interrupted. Try again.',
          };
      final status = failure.statusCode;
      final diagnostic = status != null
          ? 'HTTP $status'
          : (failure.code == 'agent_run_failed' ? 'agent_run_failed' : null);
      final reason = diagnostic == null ? message : '$message ($diagnostic)';
      final AiRunEventType eventType =
          (code == 'interrupted' || code == 'expired' || output.isNotEmpty)
          ? AiRunEventType.incomplete
          : AiRunEventType.failed;
      yield BoardGameAiStreamEvent(
        isFailure: true,
        errorMessage: reason,
        runEvent: AiRunEvent(
          runId: clientRun,
          sequence: sequence++,
          type: eventType,
          timestamp: DateTime.now(),
          stageId: 'answering',
          errorCode: detail == null ? code : failure.code,
          attempt: attempts,
          errorMessage: reason,
        ),
      );
    }
  }
}

// Only expose bounded public diagnostics. Never echo server bodies or tokens.
String? _reason(String? code, bool zh) {
  if (code == null) return null;
  if (RegExp(r'^http_[45]\d\d$').hasMatch(code)) {
    final status = code.substring(5);
    final label = switch (status) {
      '401' || '403' => zh ? '模型服务鉴权失败' : 'Provider authentication failed',
      '429' => zh ? '模型请求达到速率限制' : 'Provider rate limit',
      '502' || '504' => zh ? '上游网关错误' : 'Upstream gateway error',
      '503' => zh ? '模型服务暂时无法处理请求' : 'Provider unavailable',
      _ => zh ? '模型请求失败' : 'Model request failed',
    };
    return '$label (HTTP $status)';
  }
  final text = switch (code) {
    'agent_model_not_configured' => '后台未配置默认模型',
    'agent_unavailable' => '助手后台未就绪',
    'agent_thread_busy' || 'agent_run_busy' => '本对话仍有请求正在执行',
    'agent_thread_limit' => '会话达到上限',
    'agent_timeout' => '本轮回答超时',
    'connection' || 'upstream_connection' => '模型服务连接失败',
    'timeout' || 'upstream_timeout' => '等待上游模型响应超时',
    'run_timeout' => '本轮回答超过时限',
    'stream_parity_mismatch' => '流式内容与最终回答不一致',
    'evidence_validation_failed' => '规则依据校验失败',
    'storage_error' => '保存对话失败',
    'protocol_error' || 'upstream_response' => '模型返回的内容不符合响应协议',
    'context_length_exceeded' => '对话超过模型上下文限制',
    'insufficient_quota' || 'billing_hard_limit_reached' => '模型服务额度不足',
    'invalid_api_key' => '上游模型密钥无效',
    'model_not_found' => '指定模型不存在或无权使用',
    'content_policy_violation' => '模型服务因内容政策拒绝请求',
    'invalid_request_error' => '模型请求参数不正确',
    _ => null,
  };
  return text == null
      ? null
      : zh
      ? '$text ($code)'
      : code.replaceAll('_', ' ');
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
  final _web = <String, RuleCitation>{};
  List<RuleCitation> get webSources => _web.values.toList(growable: false);

  void _addWeb(Object? entries) {
    if (entries is! List) return;
    for (final item in entries.whereType<Map>()) {
      final url = item['url'];
      if (url is! String) continue;
      final uri = Uri.tryParse(url);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        continue;
      }
      final title = item['title'];
      _web[url] = RuleCitation(
        sourceType: 'web_search',
        sourceId: url,
        permalink: url,
        url: url,
        title: title is String && title.trim().isNotEmpty ? title : uri.host,
      );
    }
  }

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
        name != 'get_rule_toc' &&
        name != 'general_web_search') {
      return;
    }
    if (payload is String) {
      try {
        payload = jsonDecode(payload);
      } on FormatException {
        return;
      }
    }
    if (payload is! Map) return;
    final code = payload['code'];
    if (name == 'general_web_search') {
      final data = payload['data'];
      if (payload['status'] == 'succeeded' &&
          code == 'public_web' &&
          data is Map) {
        _addWeb(data['citations']);
      }
      return;
    }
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
    _addWeb(state['webSources']);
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
    final passages = data['passages'] is Map ? (data['passages'] as Map) : null;
    final checked = <RuleCitation>[];
    for (final (i, item) in entries.indexed) {
      if (item is! Map || ids[i] is! String || (ids[i] as String).isEmpty) {
        return;
      }
      var c = RuleCitation.fromMap(item.cast<String, dynamic>());
      if (c.evidenceId != ids[i] || c.publicationRevision != revision) return;
      if (!recovering && !mapEquals(_candidates[ids[i]]?.toMap(), c.toMap())) {
        return;
      }
      final rawPassage = passages?[ids[i]];
      if (rawPassage is Map) {
        c = c.withPassage(rawPassage.cast<String, dynamic>());
      }
      checked.add(c);
    }
    status = value as String;
    citations = List.unmodifiable(checked);
  }
}

typedef AgUiToolOutcome = ({String status, String? code, String? detail});

const Set<String> _unavailableToolCodes = <String>{
  'rankings_unavailable',
  'ruleset_unavailable',
  'rules_unavailable',
  'web_search_unavailable',
  'web_search_scope_unavailable',
  'web_search_unverified',
  'tool_unavailable',
  'rule_confirmation_unavailable',
  'expansion_unavailable',
  'expansion_ruleset_unavailable',
  'unavailable',
};

const Set<String> _explicitClientSuccessStatuses = <String>{
  'succeeded',
  'ok',
  'opened',
  'already_open',
  'data_read',
  'saved',
  'updated',
  'added',
  'removed',
  'posted',
  'deleted',
  'voted',
  'withdrawn',
};

/// Parses a raw AG-UI tool result into a safe, user-facing outcome without
/// leaking raw JSON or assuming completion implies success.
AgUiToolOutcome parseAgUiToolOutcome(
  String toolName,
  Object? content, {
  String? fallbackStatus,
  required bool localized,
}) {
  String text(String zh, String en) => localized ? zh : en;

  Map<Object?, Object?>? payload;
  if (content is Map) {
    payload = content;
  } else if (content is String) {
    final String trimmed = content.trim();
    if (trimmed.isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          payload = decoded;
        } else {
          return (
            status: 'failed',
            code: 'malformed_tool_result',
            detail: text('返回格式无法识别', 'Unreadable tool response'),
          );
        }
      } on FormatException {
        return (
          status: 'failed',
          code: 'malformed_tool_result',
          detail: text('返回格式无法识别', 'Unreadable tool response'),
        );
      }
    }
  }

  final String? payloadStatus = payload?['status'] is String
      ? (payload!['status'] as String).trim()
      : null;
  final String? code = payload?['code'] is String
      ? (payload!['code'] as String).trim()
      : null;
  final String? normalizedFallback = fallbackStatus?.trim();

  if (code == 'cancelled' ||
      payloadStatus == 'cancelled' ||
      normalizedFallback == 'cancelled') {
    return (status: 'cancelled', code: 'cancelled', detail: null);
  }

  if (code != null && _unavailableToolCodes.contains(code)) {
    final String? detail = switch (code) {
      'ruleset_unavailable' => text('当前知识库未收录该印次', 'Edition not in library'),
      'rules_unavailable' => text('规则库暂未收录该桌游', 'Rules not yet indexed'),
      'rankings_unavailable' => text('排行榜暂不可用', 'Rankings unavailable'),
      _ => null,
    };
    return (status: 'unavailable', code: code, detail: detail);
  }

  if (payloadStatus == 'unavailable' || normalizedFallback == 'unavailable') {
    return (status: 'unavailable', code: code ?? 'unavailable', detail: null);
  }

  if (payloadStatus == 'failed' || payloadStatus == 'error') {
    final String? detail = switch (code) {
      'rule_evidence_withdrawn' => text(
        '部分引用资料已更新或撤回',
        'Referenced source is no longer available',
      ),
      'permission_denied' => text('当前无法执行该操作', 'Action not permitted'),
      'invalid_arguments' => text('查询参数无效', 'Invalid request parameters'),
      _ => null,
    };
    return (status: 'failed', code: code, detail: detail);
  }

  final bool explicitlySucceeded =
      payloadStatus == 'succeeded' ||
      (payloadStatus != null &&
          _explicitClientSuccessStatuses.contains(payloadStatus)) ||
      (payloadStatus == null &&
          normalizedFallback != null &&
          _explicitClientSuccessStatuses.contains(normalizedFallback));

  if (!explicitlySucceeded) {
    return (status: 'unknown', code: code, detail: null);
  }

  final Map<Object?, Object?>? data = payload?['data'] is Map
      ? payload!['data'] as Map<Object?, Object?>
      : null;

  int listLength(String key) {
    final Object? value = data?[key];
    return value is List ? value.length : 0;
  }

  int countRuleMatches() {
    if (data == null) return 0;
    final bool hasMatchLists =
        data.containsKey('official_matches') ||
        data.containsKey('community_matches') ||
        data.containsKey('web_matches');
    if (hasMatchLists) {
      final int matches =
          listLength('official_matches') +
          listLength('community_matches') +
          listLength('web_matches');
      if (matches > 0) return matches;
    }
    return listLength('citations');
  }

  switch (toolName) {
    case 'finalize_rule_evidence':
      if (data == null) {
        return (status: 'failed', code: 'invalid_rule_evidence', detail: null);
      }
      final String? answerStatus = data['answerStatus'] as String?;
      final int citationCount = listLength('citations') > 0
          ? listLength('citations')
          : listLength('usedEvidenceIds');
      switch (answerStatus) {
        case 'answered':
          if (citationCount <= 0) {
            return (
              status: 'failed',
              code: 'invalid_rule_evidence',
              detail: null,
            );
          }
          return (
            status: 'succeeded',
            code: code,
            detail: text(
              '确认采用 $citationCount 条依据',
              'Confirmed $citationCount ${citationCount == 1 ? 'source' : 'sources'}',
            ),
          );
        case 'insufficient':
          return (
            status: 'insufficient',
            code: code,
            detail: text('当前资料依据不足', 'Insufficient evidence'),
          );
        case 'clarify':
          return (
            status: 'clarify',
            code: code,
            detail: text('需要补充条件', 'Clarification needed'),
          );
        case 'conflict':
          return (
            status: 'conflict',
            code: code,
            detail: citationCount > 0
                ? text(
                    '发现规则冲突（$citationCount 条依据）',
                    'Conflicting rules ($citationCount sources)',
                  )
                : text('发现规则冲突', 'Conflicting rules'),
          );
        default:
          return (
            status: 'failed',
            code: 'invalid_rule_evidence',
            detail: null,
          );
      }
    case 'search_game_rules':
      final int count = countRuleMatches();
      if (count <= 0) {
        return (status: 'empty', code: code, detail: null);
      }
      return (
        status: 'succeeded',
        code: code,
        detail: text(
          '找到 $count 条相关规则',
          'Found $count relevant ${count == 1 ? 'rule' : 'rules'}',
        ),
      );
    case 'read_rule_sections':
      final int count = countRuleMatches();
      if (count <= 0) {
        return (status: 'empty', code: code, detail: null);
      }
      return (
        status: 'succeeded',
        code: code,
        detail: text(
          '已阅读 $count 个相关章节',
          'Read $count ${count == 1 ? 'section' : 'sections'}',
        ),
      );
    case 'get_rule_toc':
      final int count = listLength('sections');
      if (count <= 0) {
        return (status: 'empty', code: code, detail: null);
      }
      return (
        status: 'succeeded',
        code: code,
        detail: text(
          '共 $count 个目录章节',
          '$count ${count == 1 ? 'section' : 'sections'}',
        ),
      );
    case 'general_web_search':
    case 'web_search_rules':
      final int count = listLength('citations') > 0
          ? listLength('citations')
          : listLength('web_matches');
      if (count <= 0) {
        return (
          status: 'unavailable',
          code: 'web_search_unverified',
          detail: null,
        );
      }
      return (
        status: 'succeeded',
        code: code,
        detail: toolName == 'general_web_search'
            ? text('找到 $count 条网页来源', 'Found $count web sources')
            : text(
                '核实了 $count 条外部资料',
                'Verified $count external ${count == 1 ? 'source' : 'sources'}',
              ),
      );
    default:
      return (status: 'succeeded', code: code, detail: null);
  }
}
