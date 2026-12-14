import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'workspace_lifecycle.dart';
import '../../features/settings/services/preferences_service.dart';

/// A personal projection is re-created only after the previous epoch drains.
abstract class PersonalProjection<T> extends Notifier<T>
    implements ScopedWorkParticipant {
  late ActiveAccountScope scope;
  late WorkspaceLifecycleCoordinator coordinator;
  PreferencesService get preferences => scope.preferences;
  bool get allowed => ref.mounted && coordinator.canMutate(scope.epoch);
  T initial();
  @override
  T build() {
    scope = ref.watch(activeAccountScopeProvider);
    coordinator = ref.read(workspaceLifecycleProvider.notifier);
    ref.onDispose(coordinator.registerParticipant(this));
    return initial();
  }

  @override
  bool get isIdle => true;
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() async {}
  @override
  Future<void> drainLocalWrites() async {}
  Future<void> restore({bool required = false}) async {
    final current = scope;
    try {
      final commit = await readForReload(
        current,
        const ScopeReloadHint(),
      ).timeout(const Duration(seconds: 8));
      if (ref.mounted && scope == current) commit();
    } catch (_) {
      if (required) rethrow;
      debugPrint('[$participantId] load failed');
    }
  }
}
