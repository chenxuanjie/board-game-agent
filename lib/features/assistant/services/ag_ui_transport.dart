import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:openai_dart/openai_dart.dart' show SseParser;

import '../models/ai_api_config.dart';

final class AgUiTransport {
  AgUiTransport(this._client);

  final http.Client _client;
  static final _endpoint = Uri.parse(
    '${AiApiConfig.accountTransportOrigin}/v1/agent',
  );

  Stream<Map<String, dynamic>> run(
    Map<String, Object?> payload, {
    required Future<void> abort,
    required void Function() stop,
  }) async* {
    final request =
        http.AbortableRequest('POST', _endpoint, abortTrigger: abort)
          ..headers.addAll({
            'accept': 'text/event-stream',
            'content-type': 'application/json',
          })
          ..body = jsonEncode(payload);
    final response = await _client
        .send(request)
        .timeout(
          const Duration(seconds: 25),
          onTimeout: () {
            stop();
            throw TimeoutException('agent_timeout');
          },
        );
    if (response.statusCode != 200) {
      stop();
      throw AgUiHttpError(response.statusCode);
    }
    if (!(response.headers['content-type'] ?? '').startsWith(
      'text/event-stream',
    )) {
      stop();
      throw const FormatException('agent_protocol');
    }
    var bytes = 0;
    final bounded = response.stream
        .map((chunk) {
          bytes += chunk.length;
          if (bytes > 4 * 1024 * 1024) {
            stop();
            throw const FormatException('agent_protocol');
          }
          return chunk;
        })
        .timeout(const Duration(seconds: 95));
    yield* const SseParser().parse(bounded);
  }

  Future<void> cancel(String thread, String run) =>
      _cleanup('POST', '$thread/runs/$run/cancel');

  Future<void> deleteThread(String thread) => _cleanup('DELETE', thread);

  Future<void> _cleanup(String method, String path) async {
    final abort = Completer<void>();
    final timer = Timer(const Duration(seconds: 3), abort.complete);
    try {
      final response = await _client
          .send(
            http.AbortableRequest(
              method,
              _endpoint.replace(path: '${_endpoint.path}/$path'),
              abortTrigger: abort.future,
            ),
          )
          .timeout(const Duration(seconds: 3));
      await response.stream.drain<void>().timeout(const Duration(seconds: 3));
    } on Exception {
      // The server also expires abandoned threads.
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }
}

final class AgUiHttpError implements Exception {
  const AgUiHttpError(this.status);
  final int status;
}
