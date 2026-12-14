import 'dart:async';

import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/riverpod_test_harness.dart';

final class _Store extends Fake implements BoardPersonalStore {
  _Store(this.datasetId);
  @override
  final String datasetId;
  int closes = 0;
  @override
  Future<void> close() async {
    closes++;
  }
}

final class _FakeParticipant implements ScopedWorkParticipant {
  _FakeParticipant(this.participantId);

  @override
  final String participantId;

  @override
  bool isIdle = true;

  @override
  String? updateBlockingReason;

  final List<String> log = <String>[];
  Completer<void>? drainGate;
  Completer<void>? reloadGate;
  Completer<void>? abortGate;
  Object? reloadError;
  String value = 'old';
  String persisted = 'old';
  Object? drainError;
  ScopeReloadHint? lastReloadHint;

  @override
  Future<void> abortTransientWork() async {
    log.add('abort:$participantId');
    if (log.where((event) => event.startsWith('abort:')).length == 1) {
      await abortGate?.future;
    }
  }

  @override
  Future<void> drainLocalWrites() async {
    log.add('drain-start:$participantId');
    final gate = drainGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    if (drainError != null) {
      log.add('drain-fail:$participantId');
      throw drainError!;
    }
    log.add('drain-done:$participantId');
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    log.add('reload-start:$participantId:epoch=${scope.epoch}');
    lastReloadHint = hint;
    final snapshot = persisted;
    final gate = reloadGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    log.add('reload-done:$participantId:epoch=${scope.epoch}');
    if (reloadError != null) throw reloadError!;
    return () {
      value = snapshot;
      log.add('commit:$participantId');
    };
  }
}

ActiveAccountScope _scope({
  required int epoch,
  String? userId,
  String? scopeKey,
  BoardPersonalStore? store,
}) => ActiveAccountScope(
  epoch: epoch,
  userId: userId,
  scopeKey: scopeKey,
  preferences: PreferencesService(
    identityUserId: scopeKey,
    personalStore: store,
  ),
  conversationStore: ConversationStore(
    identityUserId: scopeKey,
    personalStore: store,
  ),
  personalStore: store,
);

void main() {
  test('shutdown waits for an existing drain and flushes again', () async {
    final container = createTestProviderContainer();
    final coordinator = container.read(workspaceLifecycleProvider.notifier);
    final participant = _FakeParticipant('settings')
      ..drainGate = Completer<void>();
    coordinator.registerParticipant(participant);

    final prepare = coordinator.prepareForAppUpdate();
    final shutdown = coordinator.drainForShutdown();
    expect(participant.log, ['drain-start:settings']);

    participant.drainGate!.complete();
    final release = await prepare;
    await shutdown;
    expect(participant.log, [
      'drain-start:settings',
      'drain-done:settings',
      'drain-start:settings',
      'drain-done:settings',
    ]);
    release();
  });

  test(
    'switchScope completes abort and drain before publishing next scope',
    () async {
      final events = <String>[];
      final participant = _FakeParticipant('conversations')
        ..drainGate = Completer<void>();

      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(_scope(epoch: 0)),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);
      final unregister = coordinator.registerParticipant(participant);
      addTearDown(unregister);

      final scopeEpochs = <int>[];
      container.listen<ActiveAccountScope>(
        activeAccountScopeProvider,
        (previous, next) => scopeEpochs.add(next.epoch),
      );

      final switchFuture = coordinator.switchScope(
        targetUserId: 'user-a',
        targetScopeKey: 'env.user-a',
        openNextScope: (nextEpoch) async {
          events.add('open:$nextEpoch');
          return _scope(
            epoch: nextEpoch,
            userId: 'user-a',
            scopeKey: 'env.user-a',
          );
        },
        closeScope: (previous) async {
          events.add('close:${previous.epoch}');
        },
      );

      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(workspaceLifecycleProvider).phase,
        WorkspaceTransitionPhase.switching,
      );
      expect(container.read(workspaceMutationsBlockedProvider), isTrue);
      // Downstream scope must NOT flip while Phase 1 drain is still pending.
      expect(scopeEpochs, isEmpty);
      expect(events, isEmpty);

      participant.drainGate!.complete();
      await switchFuture;

      expect(
        container.read(workspaceLifecycleProvider).phase,
        WorkspaceTransitionPhase.ready,
      );
      expect(container.read(workspaceMutationsBlockedProvider), isFalse);
      expect(container.read(activeAccountScopeProvider).userId, 'user-a');
      expect(container.read(activeAccountScopeProvider).epoch, 1);
      expect(scopeEpochs, [1]);
      expect(events, ['open:1', 'close:0']);
      expect(participant.log.contains('drain-done:conversations'), isTrue);
    },
  );

  test(
    'drain failure keeps previous scope blocked and allows recovery retry',
    () async {
      final participant = _FakeParticipant('favorites')
        ..drainError = StateError('disk full');
      var openCalls = 0;
      var closeCalls = 0;

      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(_scope(epoch: 0)),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);
      coordinator.registerParticipant(participant);

      await expectLater(
        coordinator.switchScope(
          targetUserId: 'user-a',
          targetScopeKey: 'env.user-a',
          openNextScope: (nextEpoch) async {
            openCalls++;
            return _scope(
              epoch: nextEpoch,
              userId: 'user-a',
              scopeKey: 'env.user-a',
            );
          },
          closeScope: (_) async {
            closeCalls++;
          },
        ),
        throwsA(isA<StateError>()),
      );

      final failedState = container.read(workspaceLifecycleProvider);
      expect(failedState.phase, WorkspaceTransitionPhase.failed);
      expect(failedState.mutationsBlocked, isTrue);
      expect(failedState.error, isNotNull);
      expect(failedState.scope.epoch, 0);
      expect(failedState.scope.userId, isNull);
      expect(openCalls, 0);
      expect(closeCalls, 0);

      // Once local storage recovers, retrying the same target succeeds.
      participant.drainError = null;
      await coordinator.switchScope(
        targetUserId: 'user-a',
        targetScopeKey: 'env.user-a',
        openNextScope: (nextEpoch) async {
          openCalls++;
          return _scope(
            epoch: nextEpoch,
            userId: 'user-a',
            scopeKey: 'env.user-a',
          );
        },
        closeScope: (_) async {
          closeCalls++;
        },
      );

      final recovered = container.read(workspaceLifecycleProvider);
      expect(recovered.phase, WorkspaceTransitionPhase.ready);
      expect(recovered.mutationsBlocked, isFalse);
      expect(recovered.error, isNull);
      expect(recovered.scope.epoch, 1);
      expect(recovered.scope.userId, 'user-a');
      expect(openCalls, 1);
      expect(closeCalls, 1);
    },
  );

  test(
    'superseded concurrent switch skips stale scope without leaking store',
    () async {
      final participant = _FakeParticipant('ai')..drainGate = Completer<void>();
      final opened = <String>[];
      final closed = <String>[];

      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(_scope(epoch: 0)),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);
      coordinator.registerParticipant(participant);

      final first = coordinator.switchScope(
        targetUserId: 'user-a',
        targetScopeKey: 'env.user-a',
        openNextScope: (nextEpoch) async {
          opened.add('user-a:$nextEpoch');
          return _scope(
            epoch: nextEpoch,
            userId: 'user-a',
            scopeKey: 'env.user-a',
          );
        },
        closeScope: (scope) async {
          closed.add('${scope.userId ?? 'guest'}:${scope.epoch}');
        },
      );

      final second = coordinator.switchScope(
        targetUserId: 'user-b',
        targetScopeKey: 'env.user-b',
        openNextScope: (nextEpoch) async {
          opened.add('user-b:$nextEpoch');
          return _scope(
            epoch: nextEpoch,
            userId: 'user-b',
            scopeKey: 'env.user-b',
          );
        },
        closeScope: (scope) async {
          closed.add('${scope.userId ?? 'guest'}:${scope.epoch}');
        },
      );

      participant.drainGate!.complete();
      await Future.wait<void>([first, second]);

      expect(opened, ['user-b:1']);
      expect(closed, ['guest:0']);
      final state = container.read(workspaceLifecycleProvider);
      expect(state.phase, WorkspaceTransitionPhase.ready);
      expect(state.scope.userId, 'user-b');
      expect(state.scope.epoch, 1);
    },
  );

  test(
    'switch superseded while opening store closes unused store immediately',
    () async {
      final openGateA = Completer<void>();
      final closed = <String>[];

      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(_scope(epoch: 0)),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);

      final first = coordinator.switchScope(
        targetUserId: 'user-a',
        targetScopeKey: 'env.user-a',
        openNextScope: (nextEpoch) async {
          await openGateA.future;
          return _scope(
            epoch: nextEpoch,
            userId: 'user-a',
            scopeKey: 'env.user-a',
          );
        },
        closeScope: (scope) async {
          closed.add('${scope.userId ?? 'guest'}:${scope.epoch}');
        },
      );

      await Future<void>.delayed(Duration.zero);
      final second = coordinator.switchScope(
        targetUserId: 'user-b',
        targetScopeKey: 'env.user-b',
        openNextScope: (nextEpoch) async =>
            _scope(epoch: nextEpoch, userId: 'user-b', scopeKey: 'env.user-b'),
        closeScope: (scope) async {
          closed.add('${scope.userId ?? 'guest'}:${scope.epoch}');
        },
      );

      openGateA.complete();
      await Future.wait<void>([first, second]);

      expect(closed, ['user-a:1', 'guest:0']);
      expect(container.read(activeAccountScopeProvider).userId, 'user-b');
      expect(container.read(activeAccountScopeProvider).epoch, 1);
    },
  );

  test(
    'reloadIfIdle respects idle gate, blocks mutations, and unblocks waiters',
    () async {
      final participant = _FakeParticipant('personal')
        ..isIdle = false
        ..reloadGate = Completer<void>();

      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(_scope(epoch: 0)),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);
      coordinator.registerParticipant(participant);

      // Busy participant skips reload without blocking.
      expect(
        await coordinator.reloadIfIdle(
          hint: const ScopeReloadHint(
            reloadConversations: false,
            changedTables: {'favorites'},
          ),
        ),
        isFalse,
      );

      participant.isIdle = true;
      final reloadFuture = coordinator.reloadIfIdle(
        hint: const ScopeReloadHint(
          reloadConversations: false,
          changedTables: {'favorites'},
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(workspaceLifecycleProvider).phase,
        WorkspaceTransitionPhase.reloading,
      );
      expect(container.read(workspaceMutationsBlockedProvider), isTrue);

      var waiterDone = false;
      final waiterFuture = coordinator.awaitMutationsAllowed(0).then((allowed) {
        waiterDone = true;
        return allowed;
      });
      await Future<void>.delayed(Duration.zero);
      expect(waiterDone, isFalse);

      participant.reloadGate!.complete();
      expect(await reloadFuture, isTrue);
      expect(await waiterFuture, isTrue);
      expect(
        container.read(workspaceLifecycleProvider).phase,
        WorkspaceTransitionPhase.ready,
      );
      expect(participant.lastReloadHint?.reloadConversations, isFalse);
      expect(participant.lastReloadHint?.changedTables, {'favorites'});
    },
  );

  test(
    'prepareForAppUpdate rejects active interactive tasks and drains when clear',
    () async {
      final participant = _FakeParticipant('assistant')
        ..updateBlockingReason = '请先结束 AI 回复或语音输入，再安装更新';

      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(_scope(epoch: 0)),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);
      coordinator.registerParticipant(participant);

      await expectLater(
        coordinator.prepareForAppUpdate(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('AI 回复或语音输入'),
          ),
        ),
      );

      participant.updateBlockingReason = null;
      final release = await coordinator.prepareForAppUpdate();
      release();
      expect(participant.log, [
        'drain-start:assistant',
        'drain-done:assistant',
      ]);
    },
  );

  test(
    'downstream provider watching activeAccountScopeProvider only rebuilds on commit',
    () async {
      var builds = 0;
      final scopedCounterProvider = Provider<int>((ref) {
        builds++;
        final scope = ref.watch(activeAccountScopeProvider);
        return scope.epoch;
      });

      final participant = _FakeParticipant('scoped')
        ..reloadGate = Completer<void>();

      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(_scope(epoch: 0)),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);
      coordinator.registerParticipant(participant);

      expect(container.read(scopedCounterProvider), 0);
      expect(builds, 1);

      // Reloading the same scope does NOT invalidate activeAccountScopeProvider.
      final reloadFuture = coordinator.reloadIfIdle();
      await Future<void>.delayed(Duration.zero);
      participant.reloadGate!.complete();
      await reloadFuture;
      expect(container.read(scopedCounterProvider), 0);
      expect(builds, 1);

      // Committing a new scope DOES rebuild downstream providers exactly once.
      await coordinator.switchScope(
        targetUserId: 'user-a',
        targetScopeKey: 'env.user-a',
        openNextScope: (nextEpoch) async =>
            _scope(epoch: nextEpoch, userId: 'user-a', scopeKey: 'env.user-a'),
      );
      expect(container.read(scopedCounterProvider), 1);
      expect(builds, 2);
    },
  );

  testWidgets(
    'a timed out projection cannot overwrite newer edits or another reload',
    (tester) async {
      final c = createTestProviderContainer();
      final w = c.read(workspaceLifecycleProvider.notifier);
      final gate = Completer<void>();
      final p = _FakeParticipant('activity')..reloadGate = gate;
      w.registerParticipant(p);
      final timedOut = expectLater(
        w.reloadIfIdle(),
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump();
      expect(p.log.last, startsWith('reload-start'));
      await tester.pump(const Duration(seconds: 16));
      await timedOut;
      expect(await w.awaitMutationsAllowed(0), isTrue);
      p.value = p.persisted = 'edited';
      p.reloadGate = null;
      expect(await w.reloadIfIdle(), isTrue);
      gate.complete();
      await tester.pump();
      expect(p.value, 'edited');
      expect(p.log.where((event) => event == 'commit:activity'), hasLength(1));
    },
  );

  test(
    'failed or unregistered readers discard the entire prepared snapshot',
    () async {
      final c = createTestProviderContainer();
      final w = c.read(workspaceLifecycleProvider.notifier);
      final a = _FakeParticipant('a')..persisted = 'new';
      final b = _FakeParticipant('b')..reloadError = StateError('read failed');
      w.registerParticipant(a);
      final remove = w.registerParticipant(b);
      await expectLater(w.reloadIfIdle(), throwsStateError);
      expect(a.value, 'old');
      b.reloadError = null;
      b.reloadGate = Completer<void>();
      final reload = w.reloadIfIdle();
      await Future<void>.delayed(Duration.zero);
      remove();
      b.reloadGate!.complete();
      expect(await reload, isFalse);
      expect(a.value, 'old');
      expect(await w.reloadIfIdle(), isTrue);
      expect(a.value, 'new');
    },
  );

  test(
    'same user rebinds a changed dataset or reopened database exactly once',
    () async {
      final first = _Store('d1');
      final second = _Store('d2');
      final third = _Store('d2');
      ActiveAccountScope scope(int epoch, _Store store) =>
          _scope(epoch: epoch, userId: 'a', scopeKey: 'env.a', store: store);
      final c = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(scope(1, first)),
        ],
      );
      final w = c.read(workspaceLifecycleProvider.notifier);
      for (final store in [second, third, third]) {
        await w.switchScope(
          targetUserId: 'a',
          targetScopeKey: 'env.a',
          targetDatasetId: 'd2',
          openNextScope: (epoch) async => scope(epoch, store),
        );
        expect(c.read(activeAccountScopeProvider).personalStore, same(store));
      }
      expect([first.closes, second.closes, third.closes], [1, 1, 0]);
      expect(w.canMutate(1), isFalse);
    },
  );

  test(
    'a mismatched candidate is discarded without closing the active store',
    () async {
      final current = _Store('d1');
      final wrong = _Store('d2');
      final c = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(
            _scope(epoch: 1, userId: 'a', scopeKey: 'env.a', store: current),
          ),
        ],
      );
      final w = c.read(workspaceLifecycleProvider.notifier);
      for (final store in [wrong, current]) {
        await expectLater(
          w.switchScope(
            targetUserId: 'b',
            targetScopeKey: 'env.b',
            targetDatasetId: 'd1',
            openNextScope: (epoch) async => _scope(
              epoch: epoch,
              userId: 'b',
              scopeKey: 'env.b',
              store: store,
            ),
          ),
          throwsStateError,
        );
      }
      expect(wrong.closes, 1);
      expect(current.closes, 0);
      expect(c.read(activeAccountScopeProvider).personalStore, same(current));
      expect(c.read(workspaceMutationsBlockedProvider), isTrue);
    },
  );

  testWidgets('opening timeout closes a late unused store after recovery', (
    tester,
  ) async {
    final c = createTestProviderContainer();
    final w = c.read(workspaceLifecycleProvider.notifier);
    final gate = Completer<ActiveAccountScope>();
    final abandoned = _Store('d1');
    final timedOut = expectLater(
      w.switchScope(
        targetUserId: 'a',
        targetScopeKey: 'env.a',
        openNextScope: (_) => gate.future,
      ),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    await timedOut;
    expect(w.canMutate(0), isFalse);
    await w.switchScope(
      targetUserId: null,
      targetScopeKey: null,
      openNextScope: (epoch) async => _scope(epoch: epoch),
    );
    gate.complete(
      _scope(epoch: 1, userId: 'a', scopeKey: 'env.a', store: abandoned),
    );
    await tester.pump();
    expect(abandoned.closes, 1);
    expect(c.read(activeAccountScopeProvider).isSignedIn, isFalse);
    expect(w.canMutate(1), isTrue);
  });

  test(
    'concurrent switches wait for one actual cancellation before draining',
    () async {
      final c = createTestProviderContainer();
      final w = c.read(workspaceLifecycleProvider.notifier);
      final p = _FakeParticipant('voice')..abortGate = Completer<void>();
      w.registerParticipant(p);
      Future<void> change(String user) => w.switchScope(
        targetUserId: user,
        targetScopeKey: 'env.$user',
        openNextScope: (epoch) async =>
            _scope(epoch: epoch, userId: user, scopeKey: 'env.$user'),
      );
      final first = change('a');
      final second = change('b');
      await Future<void>.delayed(Duration.zero);
      expect(p.log, ['abort:voice']);
      expect(c.read(activeAccountScopeProvider).epoch, 0);
      p.abortGate!.complete();
      await Future.wait([first, second]);
      expect(c.read(activeAccountScopeProvider).userId, 'b');
      expect(p.log, ['abort:voice', 'drain-start:voice', 'drain-done:voice']);
    },
  );

  test(
    'installer locks across staggered drains, handoff and stale release',
    () async {
      final c = createTestProviderContainer();
      final w = c.read(workspaceLifecycleProvider.notifier);
      final fast = _FakeParticipant('activity');
      final slow = _FakeParticipant('comments')..drainGate = Completer<void>();
      w.registerParticipant(fast);
      w.registerParticipant(slow);
      final preparing = w.prepareForAppUpdate();
      await Future<void>.delayed(Duration.zero);
      expect(fast.log.last, 'drain-done:activity');
      expect(c.read(workspaceLifecycleProvider).isPreparingUpdate, isTrue);
      expect(await w.awaitMutationsAllowed(0), isFalse);
      expect(await w.reloadIfIdle(), isFalse);
      await expectLater(w.prepareForAppUpdate(), throwsStateError);
      await expectLater(
        w.switchScope(
          targetUserId: null,
          targetScopeKey: null,
          openNextScope: (epoch) async => _scope(epoch: epoch),
        ),
        throwsStateError,
      );
      slow.drainGate!.complete();
      final release = await preparing;
      expect(w.canMutate(0), isFalse);
      release();
      expect(w.canMutate(0), isTrue);
      final nextRelease = await w.prepareForAppUpdate();
      release();
      expect(w.canMutate(0), isFalse);
      nextRelease();
      expect(w.canMutate(0), isTrue);
    },
  );

  test('installer preparation failure unlocks and permits retry', () async {
    final c = createTestProviderContainer();
    final w = c.read(workspaceLifecycleProvider.notifier);
    final p = _FakeParticipant('activity')
      ..drainError = StateError('disk full');
    w.registerParticipant(p);
    await expectLater(w.prepareForAppUpdate(), throwsStateError);
    expect(w.canMutate(0), isTrue);
    p.drainError = null;
    await expectLater(
      w.prepareForAppUpdate(
        drainAdditionalWrites: () async {
          expect(w.canMutate(0), isFalse);
          throw StateError('legacy drain failed');
        },
      ),
      throwsStateError,
    );
    expect(w.canMutate(0), isTrue);
    final release = await w.prepareForAppUpdate();
    release();
  });

  testWidgets('retry after timeout still awaits the original abort', (
    tester,
  ) async {
    final c = createTestProviderContainer();
    final w = c.read(workspaceLifecycleProvider.notifier);
    final p = _FakeParticipant('voice')..abortGate = Completer<void>();
    w.registerParticipant(p);
    Future<void> change() => w.switchScope(
      targetUserId: 'a',
      targetScopeKey: 'env.a',
      openNextScope: (epoch) async =>
          _scope(epoch: epoch, userId: 'a', scopeKey: 'env.a'),
    );
    final timedOut = expectLater(change(), throwsA(isA<TimeoutException>()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    await timedOut;
    expect(c.read(workspaceLifecycleProvider).hasFailure, isTrue);
    final retry = change();
    await tester.pump();
    expect(p.log, ['abort:voice']);
    p.abortGate!.complete();
    await retry;
    expect(w.canMutate(1), isTrue);
  });

  testWidgets('timed out update drain cannot certify a later write', (
    tester,
  ) async {
    final c = createTestProviderContainer();
    final w = c.read(workspaceLifecycleProvider.notifier);
    final p = _FakeParticipant('activity')..drainGate = Completer<void>();
    w.registerParticipant(p);
    final timedOut = expectLater(
      w.prepareForAppUpdate(),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(seconds: 16));
    await timedOut;
    expect(w.canMutate(0), isTrue);
    await expectLater(w.prepareForAppUpdate(), throwsStateError);
    p.drainGate!.complete();
    await tester.pump();
    final release = await w.prepareForAppUpdate();
    expect(
      p.log.where((event) => event == 'drain-done:activity'),
      hasLength(2),
    );
    release();
  });

  test(
    'account switch invalidates a pending projection before commit',
    () async {
      final c = createTestProviderContainer();
      final w = c.read(workspaceLifecycleProvider.notifier);
      final p = _FakeParticipant('activity')
        ..persisted = 'stale'
        ..reloadGate = Completer<void>();
      w.registerParticipant(p);
      final work = w.reloadIfIdle();
      await Future<void>.delayed(Duration.zero);
      final switching = w.switchScope(
        targetUserId: 'b',
        targetScopeKey: 'env.b',
        openNextScope: (epoch) async =>
            _scope(epoch: epoch, userId: 'b', scopeKey: 'env.b'),
      );
      p.reloadGate!.complete();
      expect(await work, isFalse);
      await switching;
      expect(p.value, 'old');
      expect(w.canMutate(1), isTrue);
    },
  );

  testWidgets(
    'wrapWithTestProviderScope disables implicit Riverpod retries on failing providers',
    (tester) async {
      var attempts = 0;
      final failingProvider = FutureProvider<String>((ref) async {
        attempts++;
        throw StateError('auth rejected');
      });

      await tester.pumpWidget(
        wrapWithTestProviderScope(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Consumer(
              builder: (context, ref, _) {
                final value = ref.watch(failingProvider);
                return Text(value.hasError ? 'error' : 'loading');
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('error'), findsOneWidget);
      expect(attempts, 1);
      // Advancing time must not trigger hidden retry timers or pending-timer failures.
      await tester.pump(const Duration(seconds: 10));
      expect(attempts, 1);
    },
  );
}
