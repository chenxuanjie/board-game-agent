import 'package:board_game_agent/app/state/provider_runtime.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

/// Creates an isolated [ProviderContainer] using the application's explicit
/// retry policy and automatically disposes it at test teardown.
ProviderContainer createTestProviderContainer({
  List<Override> overrides = const <Override>[],
  List<ProviderObserver>? observers,
  bool autoDispose = true,
}) {
  final container = createAppProviderContainer(
    overrides: overrides,
    observers: observers,
  );
  if (autoDispose) addTearDown(container.dispose);
  return container;
}

/// Wraps a widget under test in a [ProviderScope] matching production retry
/// behavior so failing providers never leave hidden backoff timers pending.
Widget wrapWithTestProviderScope({
  required Widget child,
  List<Override> overrides = const <Override>[],
  List<ProviderObserver>? observers,
  bool autoDispose = true,
}) => ProviderScope(
  retry: disableImplicitProviderRetry,
  overrides: overrides,
  observers: observers,
  child: child,
);
