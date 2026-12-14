import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../features/identity/services/account_service.dart';
import 'app_controller.dart';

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

/// Transitional bridge exposing the legacy [AppController] inside the Riverpod
/// graph during Phases 0-4. Deleted in Phase 5 once all domains are migrated.
final legacyAppControllerProvider = Provider<AppController>(
  (ref) => throw UnimplementedError(
    'legacyAppControllerProvider must be overridden by the app root or test harness.',
  ),
);

/// Transitional bridge exposing the legacy [AccountService] inside the Riverpod
/// graph during Phases 0-4. Deleted in Phase 5 once identity & sync split out.
final legacyAccountServiceProvider = Provider<AccountService?>((ref) => null);
