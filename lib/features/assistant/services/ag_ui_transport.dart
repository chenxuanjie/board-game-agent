import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:app_ai_assistant/model_access.dart' show decodeModelEvents;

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
      String? detail;
      try {
        final body = await response.stream.bytesToString().timeout(
          const Duration(seconds: 3),
        );
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['detail'] is String) {
          detail = decoded['detail'] as String;
        }
      } on Exception {
        // Older backends may not return a JSON error.
      } finally {
        stop();
      }
      throw AgUiHttpError(response.statusCode, detail);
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
    yield* decodeModelEvents(bounded);
  }

  Future<Map<String, dynamic>?> status(String thread) async {
    final abort = Completer<void>();
    final timer = Timer(const Duration(seconds: 5), abort.complete);
    try {
      final response = await _client
          .send(
            http.AbortableRequest(
              'GET',
              _endpoint.replace(path: '${_endpoint.path}/$thread'),
              abortTrigger: abort.future,
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 404 || response.statusCode == 410) return null;
      if (response.statusCode != 200) throw AgUiHttpError(response.statusCode);
      final body = await response.stream.bytesToString().timeout(
        const Duration(seconds: 5),
      );
      return jsonDecode(body) as Map<String, dynamic>;
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }

  Future<void> cancel(String thread, String run) =>
      _cleanup('POST', '$thread/runs/$run/cancel');

  Future<void> deleteThread(String thread, {bool rotate = false}) =>
      rotate ? _cleanup('POST', '$thread/renew') : _cleanup('DELETE', thread);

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
  const AgUiHttpError(this.status, [this.detail]);
  final int status;
  final String? detail;
}
