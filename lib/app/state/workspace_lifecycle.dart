import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/assistant/services/conversation_store.dart';
import '../../features/identity/services/board_personal_store.dart';
import '../../features/settings/services/preferences_service.dart';

/// Immutable snapshot of the active account workspace.
///
/// Downstream personal providers watch [activeAccountScopeProvider]. Because
/// [WorkspaceLifecycleCoordinator] only publishes a new [ActiveAccountScope]
/// after Phase 1 (abort + local write drain) succeeds, personal providers never
/// lose pending writes when Riverpod disposes and rebuilds them on scope change.
@immutable
final class ActiveAccountScope {
  const ActiveAccountScope({
    required this.epoch,
    required this.userId,
    required this.scopeKey,
    required this.preferences,
    required this.conversationStore,
    this.personalStore,
  });

  factory ActiveAccountScope.guest({
    int epoch = 0,
    required PreferencesService preferences,
    required ConversationStore conversationStore,
  }) => ActiveAccountScope(
    epoch: epoch,
    userId: null,
    scopeKey: null,
    preferences: preferences,
    conversationStore: conversationStore,
  );

  /// Monotonically increasing identifier incremented on every committed switch.
  final int epoch;

  /// Null identifies the isolated guest workspace (never merged with accounts).
  final String? userId;

  /// Environment + user scope identifier for signed-in workspaces, or null.
  final String? scopeKey;

  /// Immutable preferences store pinned to this workspace.
  final PreferencesService preferences;

  /// Immutable conversation store pinned to this workspace.
  final ConversationStore conversationStore;

  /// Active PowerSync personal store for signed-in workspaces; null for guest.
  final BoardPersonalStore? personalStore;

  bool get isSignedIn => userId != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActiveAccountScope &&
          epoch == other.epoch &&
          userId == other.userId &&
          scopeKey == other.scopeKey &&
          identical(preferences, other.preferences) &&
          identical(conversationStore, other.conversationStore) &&
          identical(personalStore, other.personalStore);

  @override
  int get hashCode => Object.hash(
    epoch,
    userId,
    scopeKey,
    identityHashCode(preferences),
    identityHashCode(conversationStore),
    identityHashCode(personalStore),
  );
}

enum WorkspaceTransitionPhase {
  ready,
  switching,
  reloading,
  preparingUpdate,
  failed,
}

@immutable
final class WorkspaceLifecycleState {
  const WorkspaceLifecycleState({
    required this.scope,
    this.phase = WorkspaceTransitionPhase.ready,
    this.error,
    this.pendingTargetUserId,
    this.pendingTargetScopeKey,
  });

  final ActiveAccountScope scope;
  final WorkspaceTransitionPhase phase;
  final String? error;
  final String? pendingTargetUserId;
  final String? pendingTargetScopeKey;

  bool get isReady => phase == WorkspaceTransitionPhase.ready;
  bool get isSwitching => phase == WorkspaceTransitionPhase.switching;
  bool get isReloading => phase == WorkspaceTransitionPhase.reloading;
  bool get isPreparingUpdate =>
      phase == WorkspaceTransitionPhase.preparingUpdate;
  bool get hasFailure => phase == WorkspaceTransitionPhase.failed;

  /// Also blocks writes through installer handoff and failed account drains.
  bool get mutationsBlocked => phase != WorkspaceTransitionPhase.ready;

  WorkspaceLifecycleState copyWith({
    ActiveAccountScope? scope,
    WorkspaceTransitionPhase? phase,
    String? error,
    bool clearError = false,
    String? pendingTargetUserId,
    String? pendingTargetScopeKey,
    bool clearPendingTarget = false,
  }) => WorkspaceLifecycleState(
    scope: scope ?? this.scope,
    phase: phase ?? this.phase,
    error: clearError ? null : (error ?? this.error),
    pendingTargetUserId: clearPendingTarget
        ? null
        : (pendingTargetUserId ?? this.pendingTargetUserId),
    pendingTargetScopeKey: clearPendingTarget
        ? null
        : (pendingTargetScopeKey ?? this.pendingTargetScopeKey),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceLifecycleState &&
          scope == other.scope &&
          phase == other.phase &&
          error == other.error &&
          pendingTargetUserId == other.pendingTargetUserId &&
          pendingTargetScopeKey == other.pendingTargetScopeKey;

  @override
  int get hashCode => Object.hash(
    scope,
    phase,
    error,
    pendingTargetUserId,
    pendingTargetScopeKey,
  );
}

/// Hints which personal projections changed in PowerSync so unaffected domains
/// (such as conversations during a favorite change) can skip full rescans.
@immutable
final class ScopeReloadHint {
  const ScopeReloadHint({
    this.reloadConversations = true,
    this.changedTables = const <String>{},
  });

  final bool reloadConversations;
  final Set<String> changedTables;
}

/// Lifecycle contract implemented by account-scoped domains (and cross-cutting
/// features such as private screen casting) to participate in two-phase account
/// transitions, PowerSync idle reloads, and pre-update local commit barriers.
abstract interface class ScopedWorkParticipant {
  String get participantId;

  /// True when no streaming reply, dictation, or dirty/in-flight local write
  /// would race a background sync projection reload.
  bool get isIdle;

  /// Non-null when an interactive user task (such as an active AI reply or
  /// dictation) must finish before installing an app update.
  String? get updateBlockingReason => null;

  /// Immediately aborts cancellable work owned by this participant.
  Future<void> abortTransientWork();

  /// Flushes and verifies local durability for the current workspace scope.
  /// Throwing prevents switching accounts or starting an installer update.
  Future<void> drainLocalWrites();

  /// Read an immutable snapshot without publishing it or changing any baseline.
  /// Return a synchronous, non-throwing commit. Only the coordinator may run
  /// it, after every read succeeds and the reload is still current.
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  );
}

/// Device-wide write queues join the barrier without reading personal rows.
final class DeviceWriteParticipant implements ScopedWorkParticipant {
  const DeviceWriteParticipant(this.participantId, this._drain);
  @override
  final String participantId;
  final Future<void> Function() _drain;
  @override
  bool get isIdle => true;
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() async {}
  @override
  Future<void> drainLocalWrites() => _drain();
  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async => () {};
}

final initialAccountScopeProvider = Provider<ActiveAccountScope>(
  (ref) => ActiveAccountScope.guest(
    preferences: PreferencesService(),
    conversationStore: const ConversationStore(),
  ),
);

final workspaceLifecycleProvider =
    NotifierProvider<WorkspaceLifecycleCoordinator, WorkspaceLifecycleState>(
      WorkspaceLifecycleCoordinator.new,
    );

final activeAccountScopeProvider = Provider<ActiveAccountScope>(
  (ref) => ref.watch(workspaceLifecycleProvider.select((s) => s.scope)),
);

/// Keep old projections private while a transition drains or awaits retry.
final workspaceIdentityUnavailableProvider = Provider<bool>(
  (ref) => ref.watch(
    workspaceLifecycleProvider.select((s) => s.isSwitching || s.hasFailure),
  ),
);

final workspaceMutationsBlockedProvider = Provider<bool>(
  (ref) =>
      ref.watch(workspaceLifecycleProvider.select((s) => s.mutationsBlocked)),
);

/// Coordinates two-phase account transitions, PowerSync reload barriers, and
/// pre-update local commit checks across all registered [ScopedWorkParticipant]s.
final class WorkspaceLifecycleCoordinator
    extends Notifier<WorkspaceLifecycleState> {
  static const Duration defaultDrainTimeout = Duration(seconds: 15);
  static const String defaultSwitchFailureMessage = '账号数据切换未完成，请重试';

  final Map<String, ScopedWorkParticipant> _participants =
      <String, ScopedWorkParticipant>{};
  Future<void> _transitionQueue = Future<void>.value();
  Future<void>? _aborting;
  Future<void>? _draining;
  Completer<void>? _reloadCompleter;
  int _transitionGeneration = 0;
  int _pendingTransitions = 0;
  int _participantRevision = 0;

  @override
  WorkspaceLifecycleState build() {
    ref.onDispose(() {
      _participants.clear();
      _reloadCompleter = null;
    });
    return WorkspaceLifecycleState(
      scope: ref.read(initialAccountScopeProvider),
    );
  }

  /// Registers a participant and returns an idempotent unregister callback
  /// suitable for `ref.onDispose(...)`.
  VoidCallback registerParticipant(ScopedWorkParticipant participant) {
    final existing = _participants[participant.participantId];
    if (existing != null && !identical(existing, participant)) {
      throw StateError(
        'Duplicate ScopedWorkParticipant id: ${participant.participantId}',
      );
    }
    if (existing == null) _participantRevision++;
    _participants[participant.participantId] = participant;
    return () {
      if (identical(_participants[participant.participantId], participant)) {
        _participants.remove(participant.participantId);
        _participantRevision++;
      }
    };
  }

  Future<void>? get reloadWork => _reloadCompleter?.future;
  bool get allParticipantsIdle =>
      _participants.values.every((participant) => participant.isIdle);

  /// Performs a serialized, generation-guarded two-phase workspace switch:
  /// 1. Block mutations, abort transient work, and drain old local writes.
  /// 2. Open the next scope, publish it, close the previous scope, then unlock.
  ///
  /// If Phase 1 fails or times out, the current scope stays intact with
  /// [WorkspaceTransitionPhase.failed] so callers can retry without data loss.
  /// An explicit switch always rebinds, even for the same user. The opener
  /// transfers ownership of its candidate to the coordinator on completion.
  /// A supplied closeScope replaces the default personalStore.close().
  Future<void> switchScope({
    required String? targetUserId,
    required String? targetScopeKey,
    String? targetDatasetId,
    required Future<ActiveAccountScope> Function(int nextEpoch) openNextScope,
    bool Function()? isCurrent,
    Future<void> Function(ActiveAccountScope scope)? activateScope,
    Future<void> Function(ActiveAccountScope scope)? closeScope,
    Duration drainTimeout = defaultDrainTimeout,
  }) {
    PreferencesService.validateIdentityUserId(targetUserId);
    if (!ref.mounted) {
      return Future<void>.error(StateError('Coordinator is disposed'));
    }
    if (state.isPreparingUpdate) {
      return Future<void>.error(StateError('正在准备安装更新，请稍后重试'));
    }
    if ((targetUserId == null) != (targetScopeKey == null) ||
        (targetScopeKey != null && targetScopeKey.trim().isEmpty)) {
      return Future<void>.error(ArgumentError('Invalid workspace identity'));
    }

    final requestGen = ++_transitionGeneration;
    _pendingTransitions++;
    state = WorkspaceLifecycleState(
      scope: state.scope,
      phase: WorkspaceTransitionPhase.switching,
      pendingTargetUserId: targetUserId,
      pendingTargetScopeKey: targetScopeKey,
    );
    // Stop transient streams/dictation immediately rather than waiting behind
    // an older reload or transition step.
    // Concurrent switches join the *same* cancellation, including on retry
    // after a timeout. Observe early errors while waiting for our queue turn.
    final abort = _aborting ??= _abortAllParticipants().whenComplete(() {
      _aborting = null;
    });
    abort.ignore();

    final operation = _transitionQueue.then(
      (_) => _executeSwitch(
        requestGen: requestGen,
        abort: abort,
        targetUserId: targetUserId,
        targetScopeKey: targetScopeKey,
        targetDatasetId: targetDatasetId,
        openNextScope: openNextScope,
        isCurrent: isCurrent,
        activateScope: activateScope,
        closeScope: closeScope,
        drainTimeout: drainTimeout,
      ),
    );
    _transitionQueue = operation.then<void>((_) {}, onError: (Object _, _) {});
    return operation;
  }

  Future<void> _executeSwitch({
    required int requestGen,
    required Future<void> abort,
    required String? targetUserId,
    required String? targetScopeKey,
    required String? targetDatasetId,
    required Future<ActiveAccountScope> Function(int nextEpoch) openNextScope,
    bool Function()? isCurrent,
    Future<void> Function(ActiveAccountScope scope)? activateScope,
    Future<void> Function(ActiveAccountScope scope)? closeScope,
    required Duration drainTimeout,
  }) async {
    if (!ref.mounted) return;
    ActiveAccountScope? openedNext;
    final previousScope = state.scope;
    try {
      final reload = _reloadCompleter?.future;
      await Future.wait<void>([abort, ?reload]).timeout(drainTimeout);
      if (!ref.mounted || requestGen != _transitionGeneration) return;

      // Phase 1: Always abort and drain the current scope before releasing it.
      await _drainAllParticipants().timeout(drainTimeout);

      if (!ref.mounted || requestGen != _transitionGeneration) {
        return;
      }

      // Phase 2: Open the next scope, publish it, then close the previous one.
      final nextEpoch = previousScope.epoch + 1;
      final opening = openNextScope(nextEpoch);
      openedNext = await opening.timeout(
        drainTimeout,
        onTimeout: () {
          // A timeout cannot cancel an underlying database open.
          opening
              .then(
                (lateScope) => _discardScope(
                  lateScope,
                  previousScope,
                  closeScope,
                  drainTimeout,
                ),
              )
              .ignore();
          throw TimeoutException('Workspace open timed out', drainTimeout);
        },
      );
      final store = openedNext.personalStore;
      if (isCurrent?.call() == false) {
        throw StateError('Workspace request superseded');
      }
      if (openedNext.epoch != nextEpoch ||
          openedNext.userId != targetUserId ||
          openedNext.scopeKey != targetScopeKey ||
          openedNext.preferences.identityUserId != targetScopeKey ||
          openedNext.conversationStore.identityUserId != targetScopeKey ||
          (targetDatasetId != null && store?.datasetId != targetDatasetId) ||
          (store != null && targetUserId == null) ||
          !identical(openedNext.preferences.personalStore, store) ||
          !identical(openedNext.conversationStore.personalStore, store) ||
          (store != null &&
              identical(previousScope.personalStore, store) &&
              (previousScope.userId != targetUserId ||
                  previousScope.scopeKey != targetScopeKey))) {
        throw StateError(
          'Opened workspace does not match the requested target',
        );
      }
      if (!ref.mounted || requestGen != _transitionGeneration) {
        await _discardScope(
          openedNext,
          previousScope,
          closeScope,
          drainTimeout,
        );
        openedNext = null;
        return;
      }

      state = WorkspaceLifecycleState(
        scope: openedNext,
        phase: WorkspaceTransitionPhase.switching,
        pendingTargetUserId: state.pendingTargetUserId,
        pendingTargetScopeKey: state.pendingTargetScopeKey,
      );
      final committed = openedNext;
      openedNext = null;
      try {
        await activateScope?.call(committed).timeout(drainTimeout);
      } finally {
        if (store == null || !identical(previousScope.personalStore, store)) {
          await _closeScope(previousScope, closeScope).timeout(drainTimeout);
        }
      }

      if (ref.mounted &&
          requestGen == _transitionGeneration &&
          _pendingTransitions <= 1) {
        state = WorkspaceLifecycleState(
          scope: state.scope,
          phase: WorkspaceTransitionPhase.ready,
        );
      }
    } catch (_) {
      if (openedNext != null) {
        await _discardScope(
          openedNext,
          previousScope,
          closeScope,
          drainTimeout,
        );
      }
      if (ref.mounted && requestGen == _transitionGeneration) {
        state = state.copyWith(
          phase: WorkspaceTransitionPhase.failed,
          error: defaultSwitchFailureMessage,
        );
      }
      rethrow;
    } finally {
      _pendingTransitions = _pendingTransitions > 0
          ? _pendingTransitions - 1
          : 0;
    }
  }

  /// Refreshes registered participants from the active store only when every
  /// participant is idle and no scope transition is pending.
  Future<bool> reloadIfIdle({
    ScopeReloadHint hint = const ScopeReloadHint(),
    Duration timeout = defaultDrainTimeout,
  }) async {
    if (!ref.mounted ||
        !state.isReady ||
        _pendingTransitions > 0 ||
        _reloadCompleter != null ||
        _draining != null ||
        !allParticipantsIdle) {
      return false;
    }

    final completer = Completer<void>();
    _reloadCompleter = completer;
    final activeScope = state.scope;
    final startGen = _transitionGeneration;
    state = state.copyWith(
      phase: WorkspaceTransitionPhase.reloading,
      clearError: true,
    );

    try {
      await _drainAllParticipants().timeout(timeout);
      if (!ref.mounted ||
          startGen != _transitionGeneration ||
          state.scope.epoch != activeScope.epoch) {
        return false;
      }
      final participants = _participants.values.toList(growable: false);
      final revision = _participantRevision;
      final commits = await Future.wait<VoidCallback>(
        participants.map(
          (participant) => participant.readForReload(activeScope, hint),
        ),
      ).timeout(timeout);
      // The completer is unique per reload even when account epochs match.
      // A late read can only produce a closure, never execute it.
      bool current() =>
          ref.mounted &&
          identical(_reloadCompleter, completer) &&
          startGen == _transitionGeneration &&
          state.isReloading &&
          state.scope.epoch == activeScope.epoch &&
          _participantRevision == revision;
      for (final commit in commits) {
        if (!current()) return false;
        commit();
      }
      return current();
    } finally {
      _reloadCompleter = null;
      if (ref.mounted &&
          startGen == _transitionGeneration &&
          state.phase == WorkspaceTransitionPhase.reloading) {
        state = state.copyWith(phase: WorkspaceTransitionPhase.ready);
      }
      completer.complete();
    }
  }

  /// Waits for an in-flight sync reload to finish before starting a local write
  /// on [expectedEpoch], using monotonic time for the bounded deadline.
  Future<bool> awaitMutationsAllowed(
    int expectedEpoch, {
    Duration timeout = defaultDrainTimeout,
  }) async {
    final stopwatch = Stopwatch()..start();
    bool scopeStillValid() =>
        ref.mounted &&
        state.scope.epoch == expectedEpoch &&
        _pendingTransitions == 0 &&
        !state.isSwitching &&
        !state.hasFailure;

    while (scopeStillValid() && _reloadCompleter != null) {
      final remaining = timeout - stopwatch.elapsed;
      if (remaining <= Duration.zero) return false;
      try {
        await _reloadCompleter!.future.timeout(remaining);
      } catch (_) {
        return false;
      }
    }
    return canMutate(expectedEpoch);
  }

  /// Recheck synchronously just before enqueueing after any asynchronous wait.
  bool canMutate(int expectedEpoch) =>
      ref.mounted &&
      state.isReady &&
      state.scope.epoch == expectedEpoch &&
      _pendingTransitions == 0;

  /// Acquire after download/verification. The installer must release in its
  /// finally block, including when cancelled after preparation has succeeded.
  Future<VoidCallback> prepareForAppUpdate({
    Duration timeout = defaultDrainTimeout,
    Future<void> Function()? drainAdditionalWrites,
  }) async {
    if (!ref.mounted || !state.isReady || _pendingTransitions > 0) {
      throw StateError('账号数据正在切换，请稍后重试');
    }
    void checkBlockingTasks() {
      for (final participant in _participants.values) {
        final reason = participant.updateBlockingReason;
        if (reason != null) {
          throw StateError(reason);
        }
      }
    }

    checkBlockingTasks();
    final preparing = state.copyWith(
      phase: WorkspaceTransitionPhase.preparingUpdate,
    );
    state = preparing;
    void release() {
      if (ref.mounted && identical(state, preparing)) {
        state = WorkspaceLifecycleState(scope: preparing.scope);
      }
    }

    try {
      await _drainAllParticipants().timeout(timeout);
      if (drainAdditionalWrites != null) {
        await drainAdditionalWrites().timeout(timeout);
      }
      if (!ref.mounted ||
          !identical(state, preparing) ||
          !allParticipantsIdle) {
        throw StateError('本机数据尚未保存，请重试');
      }
      checkBlockingTasks();
      return release;
    } catch (_) {
      release();
      rethrow;
    }
  }

  Future<void> _abortAllParticipants() async {
    final participants = _participants.values.toList(growable: false);
    if (participants.isEmpty) return;
    await Future.wait<void>(
      participants.map(
        (participant) => Future.sync(participant.abortTransientWork),
      ),
    );
  }

  /// Flushes the final writes after the application stops its producers.
  Future<void> drainForShutdown() async {
    final previous = _draining;
    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // A fresh drain retries any writes left pending by an earlier barrier.
      }
    }
    if (ref.mounted) await _drainAllParticipants();
  }

  Future<void> _drainAllParticipants() {
    // A previous timeout may have released an update/reload lock. Its drain
    // cannot certify writes admitted since then. Require a fresh snapshot.
    if (_draining != null) throw StateError('上一次本机保存尚未结束，请稍后重试');
    return _draining = _drainSnapshot().whenComplete(() => _draining = null);
  }

  Future<void> _drainSnapshot() async {
    final participants = _participants.values.toList(growable: false);
    if (participants.isEmpty) return;
    await Future.wait<void>(
      participants.map(
        (participant) => Future.sync(participant.drainLocalWrites),
      ),
    );
  }

  Future<void> _closeScope(
    ActiveAccountScope scope,
    Future<void> Function(ActiveAccountScope scope)? closeScope,
  ) async {
    if (closeScope == null) {
      await scope.personalStore?.close();
    } else {
      await closeScope(scope);
    }
  }

  Future<void> _discardScope(
    ActiveAccountScope scope,
    ActiveAccountScope previous,
    Future<void> Function(ActiveAccountScope scope)? closeScope,
    Duration timeout,
  ) async {
    final store = scope.personalStore;
    if (identical(scope, previous) ||
        (store != null &&
            (identical(store, previous.personalStore) ||
                (ref.mounted &&
                    identical(store, state.scope.personalStore))))) {
      return;
    }
    try {
      await _closeScope(scope, closeScope).timeout(timeout);
    } catch (_) {
      debugPrint('[workspace] unused scope cleanup failed');
    }
  }
}
