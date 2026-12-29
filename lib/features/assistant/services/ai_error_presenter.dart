import 'dart:async';
import 'dart:io';

import 'package:app_ai_assistant/ai_service.dart' show AiServiceError;
import 'package:app_ai_assistant/model_access.dart';

import '../../../core/localization/app_language.dart';

/// Converts unstable provider/client errors into short, actionable product copy.
class AiErrorPresentation {
  const AiErrorPresentation({required this.code, required this.message});

  final String code;
  final String message;

  static String describe(
    Object error, {
    AppLanguage language = AppLanguage.zhHans,
  }) {
    final result = from(error, language: language);
    final status = RegExp(
      r'\bHTTP\s+([45]\d\d)\b',
      caseSensitive: false,
    ).firstMatch(_flatten(error))?.group(1);
    if (status == null || result.message.contains('HTTP $status')) {
      return result.message;
    }
    return '${result.message} (HTTP $status)';
  }

  static AiErrorPresentation from(
    Object error, {
    AppLanguage language = AppLanguage.zhHans,
  }) {
    final bool chinese = language == AppLanguage.zhHans;
    AiErrorPresentation serviceError(AiServiceError failure) =>
        AiErrorPresentation(
          code: switch (failure) {
            AiServiceError.signedOut => 'account_required',
            AiServiceError.sessionExpired => 'account_expired',
            AiServiceError.invalidKey => 'authentication',
            AiServiceError.modelUnavailable => 'model_unavailable',
            AiServiceError.timeout => 'network_timeout',
            AiServiceError.accountUnavailable => 'provider_unavailable',
            AiServiceError.catalogUnavailable => 'catalog_unavailable',
            AiServiceError.rejected => 'request_rejected',
            AiServiceError.saveFailed => 'save_failed',
            AiServiceError.checkFailed => 'check_failed',
          },
          message: failure.message((zh, en) => chinese ? zh : en),
        );
    if (error is AiServiceError) return serviceError(error);
    final String value = _flatten(error).toLowerCase();
    final specific = switch (value) {
      _
          when value.contains('max_output_tokens') ||
              value.contains('length_limit') =>
        ('output_limit', '回答达到模型输出长度上限', 'Model output limit reached'),
      _ when value.contains('content_filter') => (
        'content_filter',
        '回答被模型内容过滤器拦截',
        'Response blocked by a content filter',
      ),
      _ when value.contains('model_overloaded') => (
        'model_overloaded',
        '模型当前负载过高',
        'Model overloaded',
      ),
      _ when value.contains('connection reset') => (
        'connection_reset',
        '连接被对端重置',
        'Connection reset by peer',
      ),
      _ when value.contains('failed host lookup') || value.contains('dns') => (
        'dns',
        '无法解析模型服务域名',
        'Could not resolve the provider hostname',
      ),
      _ when value.contains('certificate_verify_failed') => (
        'certificate',
        '模型服务证书验证失败',
        'Provider certificate verification failed',
      ),
      _
          when value.contains('insufficient_quota') ||
              value.contains('billing_hard_limit') =>
        ('insufficient_quota', '模型服务额度不足', 'Provider quota exhausted'),
      _ when value.contains('context_length_exceeded') => (
        'context_length_exceeded',
        '对话超过模型上下文限制',
        'Context length exceeded',
      ),
      _ when value.contains('content_policy_violation') => (
        'content_policy_violation',
        '模型服务因内容政策拒绝请求',
        'Rejected by provider content policy',
      ),
      _ when value.contains('invalid_request_error') => (
        'invalid_request_error',
        '模型请求参数不正确',
        'Invalid model request',
      ),
      _
          when value.contains('stream ended') ||
              value.contains('streaming response was empty') =>
        (
          'stream_interrupted',
          '响应流提前结束，未收到完整回答',
          'Stream closed before the answer was complete',
        ),
      _ => null,
    };
    if (specific != null) {
      return AiErrorPresentation(
        code: specific.$1,
        message: chinese ? specific.$2 : specific.$3,
      );
    }
    if (value.contains('knowledge_integrity')) {
      return AiErrorPresentation(
        code: 'knowledge_integrity',
        message: chinese
            ? '资料已更新或校验失败，请刷新资料库后重试'
            : 'The published file changed or failed verification. Refresh the library and retry',
      );
    }
    if (value.contains('knowledge_unavailable')) {
      return AiErrorPresentation(
        code: 'knowledge_unavailable',
        message: chinese
            ? '当前发布的资料正文暂不可用，请刷新资料库后重试'
            : 'The published file is unavailable. Refresh the library and retry',
      );
    }
    if (value.contains('knowledge_preparation_timeout')) {
      return AiErrorPresentation(
        code: 'knowledge_preparation_timeout',
        message: chinese
            ? '资料准备超时，请稍后重试'
            : 'Preparing the published files timed out. Please retry',
      );
    }
    if (value.contains('request_too_large') ||
        _hasStatus(value, 413) ||
        value.contains('request exceeds') && value.contains('size limit')) {
      return AiErrorPresentation(
        code: 'request_too_large',
        message: chinese
            ? '资料和对话超出本次请求容量，请减少资料或新建对话'
            : 'The files and conversation exceed this request limit. Use fewer files or start a new conversation',
      );
    }
    if (value.contains('请先登录后使用默认ai服务') ||
        value.contains('请先登录后使用 默认ai服务') ||
        value.contains('请先登录后使用 loomex') ||
        value.contains('请先登录后使用loomex')) {
      return serviceError(AiServiceError.signedOut);
    }
    if (value.contains('loomex_upstream_auth_failed')) {
      return AiErrorPresentation(
        code: 'upstream_auth_failed',
        message: chinese
            ? '默认AI服务鉴权失败，请联系管理员检查服务端配置'
            : 'Default AI Service authentication failed. Check server configuration',
      );
    }
    if (value.contains('loomex_upstream_bad_response')) {
      return AiErrorPresentation(
        code: 'upstream_bad_response',
        message: chinese
            ? '默认AI服务返回异常，请更换模型或稍后重试'
            : 'Default AI Service returned a bad response. Try another model or retry later',
      );
    }
    if (value.contains('loomex_upstream_timeout')) {
      return AiErrorPresentation(
        code: 'network_timeout',
        message: chinese ? '网络请求超时' : 'The network request timed out',
      );
    }
    if (value.contains('loomex_session_expired') ||
        (value.contains('/ai/loomex/') ||
                value.contains('loomex.account.invalid')) &&
            (_hasStatus(value, 401) || _hasStatus(value, 403))) {
      return serviceError(AiServiceError.sessionExpired);
    }
    final bool authenticationCode =
        value.contains('invalid_api_key') ||
        value.contains('invalid api key') ||
        value.contains('authentication_error') ||
        value.contains('unauthorized');
    final bool modelCode =
        value.contains('model_not_found') ||
        value.contains('model_unavailable');
    final bool rateLimitCode =
        value.contains('rate_limit') || value.contains('rate limited');
    final bool timeoutCode =
        value.contains('timeout') || value.contains('timed_out');
    final bool serverCode =
        value.contains('server_error') || value.contains('internal_error');
    if (error is AiConfigurationException) {
      return AiErrorPresentation(
        code: 'configuration',
        message: chinese ? '接口配置不完整' : 'The API configuration is incomplete',
      );
    }
    if (error is AiProtocolException ||
        value.contains('invalid json') ||
        value.contains('parse') ||
        value.contains('protocol')) {
      return AiErrorPresentation(
        code: 'protocol_parse',
        message: chinese
            ? '服务返回格式无法解析'
            : 'The provider returned an unreadable response',
      );
    }
    if (authenticationCode ||
        _hasStatus(value, 401) ||
        _hasStatus(value, 403) ||
        value.contains('unauthorized') ||
        value.contains('forbidden') ||
        value.contains('invalid api key') ||
        value.contains('authentication')) {
      return AiErrorPresentation(
        code: 'authentication',
        message: chinese
            ? '鉴权失败，请检查 API 密钥'
            : 'Authentication failed; check the API key',
      );
    }
    if (modelCode ||
        _hasStatus(value, 404) ||
        value.contains('model not found') ||
        value.contains('unknown model') ||
        value.contains('does not exist')) {
      return serviceError(AiServiceError.modelUnavailable);
    }
    if (rateLimitCode ||
        _hasStatus(value, 429) ||
        value.contains('rate limit') ||
        value.contains('too many requests') ||
        value.contains('quota')) {
      return AiErrorPresentation(
        code: 'rate_limited',
        message: chinese
            ? '请求过于频繁，请稍后再试'
            : 'Too many requests; try again shortly',
      );
    }
    if (serverCode ||
        _hasStatus(value, 500) ||
        _hasStatus(value, 502) ||
        _hasStatus(value, 503) ||
        _hasStatus(value, 504) ||
        value.contains('service unavailable') ||
        value.contains('server error') ||
        value.contains('overloaded')) {
      return AiErrorPresentation(
        code: 'provider_unavailable',
        message: chinese
            ? '服务商暂时不可用'
            : 'The provider is temporarily unavailable',
      );
    }
    if (timeoutCode ||
        _hasStatus(value, 408) ||
        _hasStatus(value, 425) ||
        error is TimeoutException ||
        value.contains('timeout') ||
        value.contains('timed out') ||
        value.contains('deadline exceeded')) {
      return AiErrorPresentation(
        code: 'network_timeout',
        message: chinese ? '网络请求超时' : 'The network request timed out',
      );
    }
    final status = RegExp(r'\bhttp\s+([45]\d\d)\b').firstMatch(value)?.group(1);
    if (status != null) {
      return AiErrorPresentation(
        code: 'http_$status',
        message: chinese
            ? '模型请求失败 (HTTP $status)'
            : 'Model request failed (HTTP $status)',
      );
    }
    if (error is SocketException ||
        error is AiTransportException ||
        value.contains('connection') ||
        value.contains('network') ||
        value.contains('socket') ||
        value.contains('dns')) {
      return AiErrorPresentation(
        code: 'network_offline',
        message: chinese ? '网络连接不可用' : 'The network connection is unavailable',
      );
    }
    return AiErrorPresentation(
      code: 'unknown',
      message: chinese
          ? '请求失败，服务未提供可识别的错误原因'
          : 'Request failed without a recognized error code',
    );
  }

  static String _flatten(Object error) {
    if (error is AiClientException && error.cause != null) {
      return '${error.message} ${error.cause}';
    }
    return '$error';
  }

  static bool _hasStatus(String value, int status) => RegExp(
    '(^|[^0-9])$status'
    r'([^0-9]|$)',
  ).hasMatch(value);
}
