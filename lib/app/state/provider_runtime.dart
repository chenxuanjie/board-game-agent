import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

/// Disables Riverpod 3's default implicit exponential-backoff retries.
///
/// Project standards require bounded, cancellable retries owned explicitly by
/// each domain and forbid blind retries on auth/permission/format failures.
Duration? disableImplicitProviderRetry(int retryCount, Object error) => null;

/// Creates the root [ProviderContainer] with the project's explicit retry policy.
ProviderContainer createAppProviderContainer({
  List<Override> overrides = const <Override>[],
  List<ProviderObserver>? observers,
}) => ProviderContainer(
  retry: disableImplicitProviderRetry,
  overrides: overrides,
  observers: observers,
);
