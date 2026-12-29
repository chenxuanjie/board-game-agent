import 'dart:async';
import 'dart:math' as math;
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
  (ref) => ref.watch(activitiesProvider.select((s) => s.unread)),
);

final class Activities extends Notifier<ActivitiesState>
    implements ScopedWorkParticipant {
  late ActiveAccountScope _scope;
  Future<void> _activitySaveQueue = Future.value();
  int _activitySaveRevision = 0;
  int _sequence = 0;
  bool _activitiesDirty = false;
  int _cloudCatalogRevision = 0;
  DateTime? _cloudReadAt;
  @override
  ActivitiesState build() {
    _scope = ref.watch(activeAccountScopeProvider);
    _activitiesDirty = false;
    _cloudCatalogRevision = 0;
    _cloudReadAt = null;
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

  static int? _catalogRevisionOf(AppActivity activity) {
    if (activity.kind != AppActivityKind.libraryUpdate) return null;
    final key = activity.targetKey;
    if (key == null || key.isEmpty) return null;
    final sep = key.lastIndexOf(':');
    if (sep < 0 || sep == key.length - 1) return null;
    return int.tryParse(key.substring(sep + 1));
  }

  static bool _coveredByWatermark(
    AppActivity activity,
    int catalogRevision,
    DateTime? readAt,
  ) {
    if (activity.isRead) return true;
    switch (activity.kind) {
      case AppActivityKind.libraryUpdate:
        final rev = _catalogRevisionOf(activity);
        if (rev != null && rev <= catalogRevision) return true;
        if (readAt != null && !activity.createdAt.toUtc().isAfter(readAt)) {
          return true;
        }
        return false;
      case AppActivityKind.aiCompleted:
      case AppActivityKind.aiFailed:
        return readAt != null && !activity.createdAt.toUtc().isAfter(readAt);
      case AppActivityKind.appUpdate:
      case AppActivityKind.libraryLoadFailed:
      case AppActivityKind.serviceRefresh:
      case AppActivityKind.info:
        return false;
    }
  }

  static List<AppActivity> _applyWatermark(
    List<AppActivity> items,
    int catalogRevision,
    DateTime? readAt,
  ) {
    var changed = false;
    final projected = <AppActivity>[
      for (final item in items)
        if (!item.isRead && _coveredByWatermark(item, catalogRevision, readAt))
          () {
            changed = true;
            return item.copyWith(isRead: true);
          }()
        else
          item,
    ];
    return changed ? projected : items;
  }

  Future<({int catalogRevision, DateTime? readAt})> _loadCloudWatermark(
    ActiveAccountScope scope,
  ) async {
    final store = scope.personalStore;
    if (store == null) return (catalogRevision: 0, readAt: null);
    try {
      final prefs = await store.preferences();
      final rev =
          (prefs['activity_read_catalog_revision'] as num?)?.toInt() ?? 0;
      final rawAt = prefs['activity_read_at'] as String?;
      final parsedAt = rawAt == null ? null : DateTime.tryParse(rawAt)?.toUtc();
      return (catalogRevision: rev < 0 ? 0 : rev, readAt: parsedAt);
    } catch (_) {
      return (catalogRevision: 0, readAt: null);
    }
  }

  void _mergeWatermark(int catalogRevision, DateTime? readAt) {
    if (catalogRevision > _cloudCatalogRevision) {
      _cloudCatalogRevision = catalogRevision;
    }
    if (readAt != null &&
        (_cloudReadAt == null || readAt.isAfter(_cloudReadAt!))) {
      _cloudReadAt = readAt;
    }
  }

  int? _contiguousCatalogReadFrontier(List<AppActivity> items) {
    int? minUnreadRev;
    final readRevs = <int>[];
    for (final item in items) {
      final rev = _catalogRevisionOf(item);
      if (rev == null) continue;
      if (item.isRead) {
        readRevs.add(rev);
      } else {
        minUnreadRev = minUnreadRev == null ? rev : math.min(minUnreadRev, rev);
      }
    }
    int? frontier;
    for (final rev in readRevs) {
      if (minUnreadRev == null || rev < minUnreadRev) {
        frontier = frontier == null ? rev : math.max(frontier, rev);
      }
    }
    return frontier;
  }

  void _pushWatermark({int? catalogRevision, DateTime? readAt}) {
    final nextRev =
        catalogRevision != null && catalogRevision > _cloudCatalogRevision
        ? catalogRevision
        : null;
    final nextAt =
        readAt != null &&
            (_cloudReadAt == null || readAt.toUtc().isAfter(_cloudReadAt!))
        ? readAt.toUtc()
        : null;
    if (nextRev == null && nextAt == null) return;
    _mergeWatermark(nextRev ?? _cloudCatalogRevision, nextAt);
    final store = _scope.personalStore;
    if (store == null) return;
    unawaited(
      store
          .advanceActivityReadWatermark(
            catalogRevision: nextRev,
            readAt: nextAt,
          )
          .catchError((Object _) {}),
    );
  }

  Future<void> restore() async {
    final scope = _scope;
    final stored = await scope.preferences.loadActivities();
    final watermark = await _loadCloudWatermark(scope);
    if (!ref.mounted || scope != _scope || _activitiesDirty) return;
    _mergeWatermark(watermark.catalogRevision, watermark.readAt);
    final normalized = latestActivitiesByKind(
      stored,
      maxEntries: _maxActivities,
    );
    final projected = _applyWatermark(
      normalized,
      _cloudCatalogRevision,
      _cloudReadAt,
    );
    _activities = projected;
    if (projected.length != stored.length || !identical(projected, normalized)) {
      _queueActivitySave();
    }
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final stored = await scope.preferences.loadActivities();
    final watermark = await _loadCloudWatermark(scope);
    final normalized = latestActivitiesByKind(
      stored,
      maxEntries: _maxActivities,
    );
    return () {
      _mergeWatermark(watermark.catalogRevision, watermark.readAt);
      final base = _activitiesDirty ? _activities : normalized;
      final projected = _applyWatermark(
        base,
        _cloudCatalogRevision,
        _cloudReadAt,
      );
      if (!_activitiesDirty) {
        _activities = projected;
        if (!identical(projected, normalized)) _queueActivitySave();
      } else if (!identical(projected, base)) {
        _activities = projected;
        _queueActivitySave();
      }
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
    final AppActivity draft = AppActivity(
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
    final AppActivity activity =
        _coveredByWatermark(draft, _cloudCatalogRevision, _cloudReadAt)
        ? draft.copyWith(isRead: true)
        : draft;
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
    final frontier = _contiguousCatalogReadFrontier(_activities);
    var latestAt = DateTime.now().toUtc();
    for (final item in _activities) {
      if ((item.kind == AppActivityKind.libraryUpdate ||
              item.kind == AppActivityKind.aiCompleted ||
              item.kind == AppActivityKind.aiFailed) &&
          item.createdAt.toUtc().isAfter(latestAt)) {
        latestAt = item.createdAt.toUtc();
      }
    }
    _pushWatermark(catalogRevision: frontier, readAt: latestAt);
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
    if (target.kind == AppActivityKind.libraryUpdate) {
      _pushWatermark(
        catalogRevision: _contiguousCatalogReadFrontier(_activities),
      );
    } else if (target.kind == AppActivityKind.aiCompleted ||
        target.kind == AppActivityKind.aiFailed) {
      final hasOlderUnreadAi = _activities.any(
        (item) =>
            !item.isRead &&
            (item.kind == AppActivityKind.aiCompleted ||
                item.kind == AppActivityKind.aiFailed) &&
            item.createdAt.toUtc().isBefore(target.createdAt.toUtc()),
      );
      if (!hasOlderUnreadAi) {
        _pushWatermark(readAt: target.createdAt.toUtc());
      }
    }
  }

  /// Clears outdated local `appUpdate` notifications once this device runs
  /// `currentBuild` or newer, and removes AI activities pointing to deleted sessions.
  void pruneStale({int? installedBuild, Set<String>? activeConversationIds}) {
    if (!_allowed) return;
    final filtered = <AppActivity>[];
    var changed = false;
    for (final item in _activities) {
      var drop = false;
      if (installedBuild != null && item.kind == AppActivityKind.appUpdate) {
        final parts = item.targetKey?.split('|');
        final targetBuild = parts != null && parts.length >= 2
            ? int.tryParse(parts[1])
            : null;
        if (targetBuild != null && installedBuild >= targetBuild) {
          drop = true;
        }
      }
      if (!drop &&
          activeConversationIds != null &&
          (item.kind == AppActivityKind.aiCompleted ||
              item.kind == AppActivityKind.aiFailed) &&
          item.conversationId != null &&
          !activeConversationIds.contains(item.conversationId)) {
        drop = true;
      }
      if (drop) {
        changed = true;
      } else {
        filtered.add(item);
      }
    }
    if (!changed) return;
    _activities = filtered;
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
