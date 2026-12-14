import 'dart:async';
import 'dart:convert';

import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';
import 'package:app_core/http_client.dart';
import 'package:http/http.dart' as http;

import '../../identity/state/account_runtime.dart';
import '../models/ai_api_config.dart';

/// Account requests use the application API; BYOK keeps its existing transport.
/// SDK parsing, retries and aborts remain in the shared model adapters.
final class AccountAiHttpClient extends http.BaseClient {
  AccountAiHttpClient({required this.account, required http.Client byok})
    : _byok = byok;
  final AccountRuntime Function() account;
  final http.Client _byok;
  final _cancel = <void Function()>{};
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw http.ClientException('AI transport is closed');
    if (request.url.origin != AiApiConfig.accountTransportOrigin) {
      return _byok.send(request);
    }
    final service = account();
    final scope = service.currentAccountScope;
    final origin = service.connection.configuration?.origin;
    if (scope == null ||
        origin == null ||
        !service.dataScopeReady ||
        !service.isSignedIn) {
      throw http.ClientException('请先登录后使用 Loomex');
    }
    final operation = request.url.path.replaceFirst(RegExp(r'^/v1/'), '');
    final route = operation == 'models' && request.method == 'GET'
        ? 'agent/models'
        : operation;
    final allowed = switch (request.method) {
      'POST' =>
        operation == 'agent' ||
            RegExp(r'^agent/[a-f0-9]{64}/renew$').hasMatch(operation) ||
            RegExp(
              r'^agent/[A-Za-z0-9_-]{1,96}/runs/[A-Za-z0-9_-]{1,96}/cancel$',
            ).hasMatch(operation),
      'GET' ||
      'DELETE' => RegExp(r'^agent/[A-Za-z0-9_-]{1,96}$').hasMatch(route),
      _ => false,
    };
    if (!request.url.path.startsWith('/v1/') ||
        request.url.hasQuery ||
        request.url.hasFragment ||
        request.url.userInfo.isNotEmpty ||
        !allowed) {
      throw http.ClientException('Loomex operation is unavailable');
    }
    bool valid() =>
        !_closed &&
        identical(account(), service) &&
        service.currentAccountScope == scope &&
        service.dataScopeReady &&
        service.isSignedIn;
    final transport = createAppHttpClient();
    final abort = Completer<void>();
    late final void Function() cleanup;
    void cancel() {
      if (!abort.isCompleted) abort.complete();
      cleanup();
    }

    void changed() {
      if (!valid()) cancel();
    }

    final subscription = service.providers.listen(
      accountStatusProvider,
      (_, _) => changed(),
    );
    var cleaned = false;
    cleanup = () {
      if (cleaned) return;
      cleaned = true;
      subscription.close();
      _cancel.remove(cancel);
      transport.close();
    };
    _cancel.add(cancel);
    final sourceAbort = request is http.Abortable ? request.abortTrigger : null;
    if (sourceAbort != null) unawaited(sourceAbort.then((_) => cancel()));
    final prefix = service.usesWebAccount ? '/api' : '';
    return sendAssistantAccountRequest(
      request: request,
      client: transport,
      applicationId: 'board_game_agent',
      target: origin.resolve('$prefix/v1/apps/board_game_agent/ai/$route'),
      accessToken: service.auth.accessToken,
      guard: () {
        if (!valid() || abort.isCompleted) {
          throw http.ClientException('Loomex request cancelled');
        }
      },
      streaming: operation == 'agent',
      maxBytes: 512 * 1024,
      abortTrigger: abort.future,
      preserveModelHeaders: true,
      release: cleanup,
      onDenied: (status) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'error': {
                  'message': 'loomex_session_expired',
                  'type': 'authentication_error',
                  'code': 'loomex_session_expired',
                },
              }),
            ),
          ),
          status,
          headers: {'content-type': 'application/json'},
        );
      },
    );
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final cancel in _cancel.toList()) {
      cancel();
    }
    _byok.close();
  }
}
