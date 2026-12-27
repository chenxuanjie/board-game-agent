import '../../community/state/comment_inbox.dart';
import '../../settings/state/app_settings_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/models/app_activity.dart';

@immutable
final class ActivitiesState {
  ActivitiesState(Iterable<AppActivity> values)
    : items = List.unmodifiable(values);
  final List<AppActivity> items;
  int get unread => items.where((a) => !a.isRead).length;
}

final activitiesProvider = NotifierProvider<Activities, ActivitiesState>(
  Activities.new,
);
final unreadActivityCountProvider = Provider<int>(
  (ref) =>
      ref.watch(activitiesProvider.select((s) => s.unread)) +
      ref.watch(unreadCommentCountProvider),
);

final class Activities extends Notifier<ActivitiesState>
    implements ScopedWorkParticipant {
  late ActiveAccountScope _scope;
  Future<void> _activitySaveQueue = Future.value();
  int _activitySaveRevision = 0;
  int _sequence = 0;
  bool _activitiesDirty = false;
  @override
  ActivitiesState build() {
    _scope = ref.watch(activeAccountScopeProvider);
    _activitiesDirty = false;
    _activitySaveRevision++;
    ref.onDispose(
      ref.read(workspaceLifecycleProvider.notifier).registerParticipant(this),
    );
    return ActivitiesState(const []);
  }

  bool get _allowed =>
      ref.read(workspaceLifecycleProvider.notifier).canMutate(_scope.epoch);
  List<AppActivity> get activities => state.items;
  List<AppActivity> get _activities => state.items;
  set _activities(List<AppActivity> items) => state = ActivitiesState(items);
  int get unreadActivityCount => state.unread;
  @override
  String get participantId => 'activities';
  @override
  bool get isIdle => true; // Pending snapshots are drained before reading.
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() async {}
  @override
  Future<void> drainLocalWrites() async {
    await _activitySaveQueue;
    if (ref.read(workspaceLifecycleProvider).isReloading) return;
    if (_activitiesDirty) await _saveActivitySnapshot();
    if (_activitiesDirty) throw StateError('消息记录尚未保存，请重试');
  }

  Future<void> restore() async {
    final scope = _scope;
    final stored = await scope.preferences.loadActivities();
    if (!ref.mounted || scope != _scope || _activitiesDirty) return;
    _activities = latestActivitiesByKind(stored, maxEntries: _maxActivities);
    if (_activities.length != stored.length) _queueActivitySave();
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final stored = await scope.preferences.loadActivities();
    final items = latestActivitiesByKind(stored, maxEntries: _maxActivities);
    return () {
      if (!_activitiesDirty) _activities = items;
    };
  }

  static const int _maxActivities = 50;

  void recordAppUpdate({
    required String version,
    required int build,
    bool ready = false,
    String? origin,
  }) {
    final copy = ref.read(appCopyProvider);
    final key = origin == null
        ? null
        : '$origin|$build|${ready ? 'ready' : 'available'}';
    if (!ready &&
        origin != null &&
        activities.any(
          (a) =>
              a.kind == AppActivityKind.appUpdate &&
              a.targetKey == '$origin|$build|ready',
        )) {
      return;
    }
    final message = ready
        ? copy.localized('版本 $version · 点击安装', 'Version $version · Install')
        : copy.localized(
            '版本 $version（$build）已发布，点击查看并更新。',
            'Version $version ($build) is available. Open to review and update.',
          );
    if (activities.any(
      (item) =>
          item.kind == AppActivityKind.appUpdate &&
          item.message == message &&
          item.targetKey == key,
    )) {
      return;
    }
    record(
      kind: AppActivityKind.appUpdate,
      targetKey: key,
      title: ready
          ? copy.localized('新版本已下载', 'Update ready')
          : copy.localized('发现新版本', 'Update available'),
      message: message,
    );
  }

  void record({
    required AppActivityKind kind,
    required String title,
    required String message,
    DateTime? createdAt,
    String? conversationId,
    String? messageId,
    String? targetKey,
  }) {
    if (!_allowed) {
      return;
    }
    final DateTime occurredAt = createdAt ?? DateTime.now();
    final AppActivity? existing = _activities
        .where(
          (AppActivity activity) =>
              activity.kind == kind && activity.targetKey == targetKey,
        )
        .cast<AppActivity?>()
        .firstWhere(
          (AppActivity? activity) => activity != null,
          orElse: () => null,
        );
    final AppActivity activity = AppActivity(
      id:
          existing?.id ??
          'activity-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}',
      kind: kind,
      title: title,
      message: message,
      createdAt: occurredAt,
      conversationId: conversationId,
      messageId: messageId,
      targetKey: targetKey,
    );
    _activities = latestActivitiesByKind(<AppActivity>[
      activity,
      ..._activities,
    ], maxEntries: _maxActivities);
    _queueActivitySave();
  }

  void _queueActivitySave() {
    _activitiesDirty = true;
    _activitySaveRevision++;
    _saveActivitySnapshot();
  }

  Future<void> _saveActivitySnapshot() {
    final preferences = _scope.preferences;
    final revision = _activitySaveRevision;
    final List<AppActivity> snapshot = List<AppActivity>.from(_activities);
    final operation = _activitySaveQueue.then((_) async {
      await preferences.saveActivities(snapshot);
      if (identical(preferences, _scope.preferences) &&
          revision == _activitySaveRevision) {
        _activitiesDirty = false;
      }
    });
    _activitySaveQueue = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {
        debugPrint('[activities] local save failed');
      },
    );
    return operation;
  }

  Future<void> markActivitiesRead() async {
    if (!_allowed) return;
    final bool hasUnread = _activities.any(
      (AppActivity activity) => !activity.isRead,
    );
    if (!hasUnread) {
      return;
    }
    _activities = _activities
        .map((AppActivity activity) => activity.copyWith(isRead: true))
        .toList(growable: false);
    _queueActivitySave();
  }

  /// Marks one notification as read without changing the rest of the center.
  /// This is used when a user follows a notification into its target session.
  Future<void> markActivityRead(String activityId) async {
    if (!_allowed) return;
    final AppActivity? target = _activities
        .where((AppActivity activity) => activity.id == activityId)
        .cast<AppActivity?>()
        .firstWhere(
          (AppActivity? activity) => activity != null,
          orElse: () => null,
        );
    if (target == null || target.isRead) return;
    _activities = _activities
        .map(
          (AppActivity activity) => activity.id == activityId
              ? activity.copyWith(isRead: true)
              : activity,
        )
        .toList(growable: false);
    _queueActivitySave();
  }

  void migrateTargets(AppActivity Function(AppActivity) resolveActivityTarget) {
    bool changed = false;
    final List<AppActivity> migrated = _activities
        .map((AppActivity item) {
          final AppActivity resolved = resolveActivityTarget(item);
          if (resolved.conversationId != item.conversationId ||
              resolved.messageId != item.messageId) {
            changed = true;
          }
          return resolved;
        })
        .toList(growable: false);
    if (!changed) return;
    _activities = migrated;
    _queueActivitySave();
  }
}
