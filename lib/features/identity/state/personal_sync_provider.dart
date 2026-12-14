import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import 'package:app_client/app_client.dart';
import '../services/board_personal_store.dart';

final personalSyncProvider = NotifierProvider<PersonalSync, String?>(
  PersonalSync.new,
);

/// Invalidation and retry intent belong to a single database epoch.
final class PersonalSync extends Notifier<String?> {
  void Function()? _removeStatusListener;
  final _personalWatchers = <StreamSubscription<dynamic>>[];
  _PersonalRefresh? _personalRefresh;
  bool _personalForeground = true;
  bool get _disposed => !ref.mounted;
  BoardPersonalStore? get _personalStore =>
      ref.read(activeAccountScopeProvider).personalStore;
  @override
  String? build() {
    ref.watch(activeAccountScopeProvider);
    ref.onDispose(_detach);
    return null;
  }

  String? get error => state;
  void _detach() {
    _stopPersonalRefresh();
    _removeStatusListener?.call();
    _removeStatusListener = null;
  }

  Future<void> stop() async {
    _detach();
    final watchers = _personalWatchers.toList();
    _personalWatchers.clear();
    for (final watcher in watchers) {
      await watcher.cancel();
    }
  }

  void start({
    required AppJsonClient client,
    required Future<String> Function() token,
    required String userId,
    required bool Function() active,
  }) {
    if (_personalStore case final store?) {
      void publishStatus() {
        if (ref.mounted && active() && identical(_personalStore, store)) {
          state = store.syncError;
        }
      }

      store.addListener(publishStatus);
      _removeStatusListener = () => store.removeListener(publishStatus);

      _personalWatchers.add(
        store.watchPersonalChanges().listen(
          (tables) {
            if (active()) {
              _schedulePersonalRefresh(
                store,
                active,
                conversationsChanged: tables.any(
                  const {
                    'conversations',
                    'messages',
                    'run_checkpoints',
                  }.contains,
                ),
              );
            }
          },
          onError: (Object _) {
            /* SDK keeps the database and pending queue. */
          },
        ),
      );
      // First network synchronization never blocks successful local login.
      unawaited(
        store
            .connect(
              BoardSyncConnector(
                client: client,
                store: store,
                token: token,
                active: active,
                userId: userId,
              ),
            )
            .catchError((Object _) {
              if (active()) {
                store.syncError = '个人数据已保存在本机，同步未完成';
                state = store.syncError;
              }
            }),
      );
    }
  }

  void setForeground(bool enabled) {
    if (enabled) {
      _personalForeground = true;
      if (_personalRefresh case final refresh?) {
        refresh.pending = true;
        refresh.conversationsPending = true;
        _armPersonalRefresh(refresh);
      }
    } else {
      _personalForeground = false;
      _personalRefresh?.timer?.cancel();
      _personalRefresh?.timer = null;
    }
  }

  void _schedulePersonalRefresh(
    BoardPersonalStore store,
    bool Function() active, {
    required bool conversationsChanged,
  }) {
    if (_disposed || !active() || !identical(_personalStore, store)) return;
    var refresh = _personalRefresh;
    if (refresh == null || !identical(refresh.store, store)) {
      _stopPersonalRefresh();
      refresh = _PersonalRefresh(store, active);
      _personalRefresh = refresh;
    }
    // Keep the intent even if a projection is in flight or the app is paused.
    refresh.pending = true;
    refresh.conversationsPending |= conversationsChanged;
    _armPersonalRefresh(refresh);
  }

  bool _personalRefreshActive(_PersonalRefresh refresh) =>
      !_disposed &&
      identical(_personalRefresh, refresh) &&
      identical(_personalStore, refresh.store) &&
      refresh.active();

  void _armPersonalRefresh(_PersonalRefresh refresh) {
    if (!_personalRefreshActive(refresh) ||
        !_personalForeground ||
        refresh.running ||
        refresh.timer != null ||
        !refresh.pending) {
      return;
    }
    // Coalesce without postponing an existing deadline: sustained changes must
    // not starve the projection. Each follow-up yields through a new timer.
    refresh.timer = Timer(const Duration(milliseconds: 250), () {
      refresh.timer = null;
      unawaited(_refreshPersonalState(refresh));
    });
  }

  Future<void> _refreshPersonalState(_PersonalRefresh refresh) async {
    if (!_personalRefreshActive(refresh) || !_personalForeground) return;
    refresh.pending = false;
    final reloadConversations = refresh.conversationsPending;
    refresh.conversationsPending = false;
    refresh.running = true;
    try {
      final refreshed = await ref
          .read(workspaceLifecycleProvider.notifier)
          .reloadIfIdle(
            hint: ScopeReloadHint(reloadConversations: reloadConversations),
          );
      if (!_personalRefreshActive(refresh)) return;
      if (!refreshed) {
        refresh.pending = true;
        refresh.conversationsPending |= reloadConversations;
      }
    } catch (_) {
      if (_personalRefreshActive(refresh)) {
        refresh.pending = true;
        refresh.conversationsPending |= reloadConversations;
      }
    } finally {
      // This state belongs to one scope. An obsolete finally must not clear a
      // new account's busy/pending state or install its own retry there.
      refresh.running = false;
      _armPersonalRefresh(refresh);
    }
  }

  void _stopPersonalRefresh() {
    _personalRefresh?.timer?.cancel();
    _personalRefresh = null;
  }
}

/// Projection scheduling state is owned by one immutable account database.
final class _PersonalRefresh {
  _PersonalRefresh(this.store, this.active);
  final BoardPersonalStore store;
  final bool Function() active;
  Timer? timer;
  bool pending = false, conversationsPending = false, running = false;
}
