import 'dart:async';
import 'dart:convert';

typedef AgentToolHandler =
    Future<AgentToolResult> Function(
      Map<String, dynamic> arguments,
      Future<void> abort,
    );

class AgentTool {
  const AgentTool({
    required this.name,
    required this.validate,
    required this.authorize,
    required this.execute,
    this.timeout = const Duration(seconds: 5),
  });

  final String name;
  final bool Function(Map<String, dynamic>) validate;
  final bool Function() authorize;
  final AgentToolHandler execute;
  final Duration timeout;
}

class AgentToolResult {
  const AgentToolResult.success(this.code, {this.data}) : succeeded = true;

  const AgentToolResult.failure(this.code) : succeeded = false, data = null;

  final bool succeeded;
  final String code;
  final Map<String, Object?>? data;

  Map<String, Object?> toJson() => {
    'status': succeeded ? 'succeeded' : 'failed',
    'code': code,
    if (data != null) 'data': data,
  };
}

typedef PreparedAgentTool = ({
  String? name,
  Future<AgentToolResult> Function(Future<void> abort) execute,
});

/// Registers the tools offered to one run and retains their receipts for that run.
class AgentToolDispatcher {
  AgentToolDispatcher(Iterable<AgentTool> tools)
    : _tools = {for (final tool in tools) tool.name: tool} {
    if (_tools.length != tools.length) {
      throw ArgumentError('Tool names must be unique within a run.');
    }
  }

  final Map<String, AgentTool> _tools;
  final _receipts =
      <
        String,
        ({String name, String arguments, Future<AgentToolResult> result})
      >{};

  Iterable<String> get names => _tools.keys;

  PreparedAgentTool prepare(
    String name,
    String callId,
    Map<String, dynamic> arguments,
  ) {
    final tool = _tools[name];
    if (tool == null) return _reject('unknown_tool');
    if (!tool.validate(arguments)) return _reject('invalid_arguments');
    final encoded = jsonEncode(arguments);
    if (encoded.length > 4096) return _reject('invalid_arguments');

    return (
      name: tool.name,
      execute: (abort) {
        final previous = _receipts[callId];
        if (previous != null) {
          return previous.name == name && previous.arguments == encoded
              ? previous.result
              : Future.value(
                  const AgentToolResult.failure('conflicting_call_id'),
                );
        }
        final result = _execute(tool, arguments, abort);
        _receipts[callId] = (name: name, arguments: encoded, result: result);
        return result;
      },
    );
  }

  static PreparedAgentTool _reject(String code) =>
      (name: null, execute: (_) async => AgentToolResult.failure(code));

  static Future<AgentToolResult> _execute(
    AgentTool tool,
    Map<String, dynamic> arguments,
    Future<void> abort,
  ) async {
    final cancelled = await Future.any([
      abort.then((_) => true),
      Future.value(false),
    ]);
    if (cancelled) return const AgentToolResult.failure('cancelled');

    final stop = Completer<void>();
    try {
      if (!tool.authorize()) {
        return const AgentToolResult.failure('permission_denied');
      }
      return await Future.any([
        abort.then((_) => const AgentToolResult.failure('cancelled')),
        tool.execute(arguments, stop.future),
      ]).timeout(
        tool.timeout,
        onTimeout: () => const AgentToolResult.failure('execution_timeout'),
      );
    } catch (_) {
      return const AgentToolResult.failure('execution_failed');
    } finally {
      stop.complete();
    }
  }
}
