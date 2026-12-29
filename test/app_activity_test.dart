@TestOn('vm')
library;

import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'package:board_game_agent/core/models/app_activity.dart';
import 'package:board_game_agent/features/activities/state/activities_provider.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/riverpod_test_harness.dart';

final class _FakePersonalStore extends Fake implements BoardPersonalStore {
  int catalogRevision = 0;
  DateTime? readAt;
  final List<({int? catalogRevision, DateTime? readAt})> pushes = [];

  @override
  Future<Map<String, dynamic>> preferences() async => {
    'activity_read_catalog_revision': catalogRevision,
    'activity_read_at': readAt?.toUtc().toIso8601String(),
  };

  @override
  Future<void> advanceActivityReadWatermark({
    int? catalogRevision,
    DateTime? readAt,
  }) async {
    pushes.add((catalogRevision: catalogRevision, readAt: readAt));
    if (catalogRevision != null && catalogRevision > this.catalogRevision) {
      this.catalogRevision = catalogRevision;
    }
    if (readAt != null &&
        (this.readAt == null || readAt.toUtc().isAfter(this.readAt!))) {
      this.readAt = readAt.toUtc();
    }
  }
}

void main() {
  test(
    'old notices survive migration, separate revisions persist, duplicate revisions collapse',
    () {
      AppActivity revision(int n) => AppActivity(
        id: '$n',
        kind: AppActivityKind.libraryUpdate,
        title: '上新',
        message: '',
        createdAt: DateTime.utc(2026, 1, n),
        targetKey: 'origin:$n',
      );
      final read = AppActivity.fromMap(
        revision(2).copyWith(isRead: true).toMap(),
      );
      final legacy = AppActivity.fromMap(
        revision(1).toMap()..remove('targetKey'),
      );
      final list = latestActivitiesByKind([
        legacy,
        read,
        revision(2),
        revision(3),
      ]);
      expect(list.map((a) => a.targetKey), ['origin:3', 'origin:2', null]);
      expect(list[1].isRead, isTrue);
    },
  );
  test('activity model round trips kind, message, and read state', () {
    final DateTime createdAt = DateTime.utc(2026, 8, 27, 6, 30);
    final AppActivity original = AppActivity(
      id: 'activity-1',
      kind: AppActivityKind.aiCompleted,
      title: 'AI 已完成回答',
      message: '已完成《波多黎各》的新回答。',
      createdAt: createdAt,
      isRead: true,
      conversationId: 'game:puerto-rico',
      messageId: 'answer-1',
    );

    final AppActivity restored = AppActivity.fromMap(original.toMap());

    expect(restored.id, original.id);
    expect(restored.kind, AppActivityKind.aiCompleted);
    expect(restored.title, original.title);
    expect(restored.message, original.message);
    expect(restored.createdAt, createdAt);
    expect(restored.isRead, isTrue);
    expect(restored.conversationId, 'game:puerto-rico');
    expect(restored.messageId, 'answer-1');
  });

  test('malformed kind falls back to informational activity', () {
    final AppActivity restored = AppActivity.fromMap(<String, dynamic>{
      'id': 'activity-2',
      'kind': 'not-a-kind',
      'title': '提示',
      'message': '内容',
    });

    expect(restored.kind, AppActivityKind.info);
    expect(restored.isRead, isFalse);
    expect(restored.conversationId, isNull);
    expect(restored.messageId, isNull);
  });

  test('library load failures persist as notification activity kinds', () {
    final AppActivity original = AppActivity(
      id: 'activity-library-failed',
      kind: AppActivityKind.libraryLoadFailed,
      title: '资料加载失败',
      message: '连接超时。打开资料库可重试。',
      createdAt: DateTime.utc(2026, 9, 14),
    );

    final AppActivity restored = AppActivity.fromMap(original.toMap());

    expect(restored.kind, AppActivityKind.libraryLoadFailed);
    expect(restored.title, original.title);
    expect(restored.message, original.message);
  });

  test('keeps only the newest notification for each activity kind', () {
    final List<AppActivity> compacted = latestActivitiesByKind(<AppActivity>[
      AppActivity(
        id: 'old-library',
        kind: AppActivityKind.libraryLoadFailed,
        title: '资料加载失败',
        message: '旧错误',
        createdAt: DateTime.utc(2026, 9, 14, 8),
      ),
      AppActivity(
        id: 'ai-latest',
        kind: AppActivityKind.aiCompleted,
        title: 'AI 已完成回答',
        message: '最新回答',
        createdAt: DateTime.utc(2026, 9, 14, 10),
        conversationId: 'game:cabo',
        messageId: 'answer-2',
      ),
      AppActivity(
        id: 'new-library',
        kind: AppActivityKind.libraryLoadFailed,
        title: '资料加载失败',
        message: '最新错误',
        createdAt: DateTime.utc(2026, 9, 14, 11),
      ),
      AppActivity(
        id: 'ai-old',
        kind: AppActivityKind.aiCompleted,
        title: 'AI 已完成回答',
        message: '旧回答',
        createdAt: DateTime.utc(2026, 9, 14, 9),
      ),
    ]);

    expect(compacted, hasLength(2));
    expect(compacted.first.id, 'new-library');
    final AppActivity ai = compacted.singleWhere(
      (AppActivity activity) => activity.kind == AppActivityKind.aiCompleted,
    );
    expect(ai.id, 'ai-latest');
    expect(ai.conversationId, 'game:cabo');
    expect(ai.messageId, 'answer-2');
  });

  test(
    'Activities syncs cross-device watermarks with contiguous frontier and preserves device-local notices',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = PreferencesService();
      final store = _FakePersonalStore()
        ..catalogRevision = 30
        ..readAt = DateTime.utc(2026, 12, 28, 8, 0);
      await prefs.saveActivities([
        AppActivity(
          id: 'rev-30',
          kind: AppActivityKind.libraryUpdate,
          title: '旧上新',
          message: '',
          createdAt: DateTime.utc(2026, 12, 28, 7, 0),
          targetKey: 'origin:30',
        ),
        AppActivity(
          id: 'rev-31',
          kind: AppActivityKind.libraryUpdate,
          title: '中上新',
          message: '',
          createdAt: DateTime.utc(2026, 12, 28, 9, 0),
          targetKey: 'origin:31',
        ),
        AppActivity(
          id: 'rev-32',
          kind: AppActivityKind.libraryUpdate,
          title: '新上新',
          message: '',
          createdAt: DateTime.utc(2026, 12, 28, 10, 0),
          targetKey: 'origin:32',
        ),
        AppActivity(
          id: 'ai-done',
          kind: AppActivityKind.aiCompleted,
          title: 'AI 已完成',
          message: '',
          createdAt: DateTime.utc(2026, 12, 28, 7, 30),
          conversationId: 'conv-keep',
        ),
        AppActivity(
          id: 'app-upd',
          kind: AppActivityKind.appUpdate,
          title: '发现新版本',
          message: '',
          createdAt: DateTime.utc(2026, 12, 28, 6, 0),
          targetKey: 'https://nas.test|89|available',
        ),
        AppActivity(
          id: 'lib-fail',
          kind: AppActivityKind.libraryLoadFailed,
          title: '加载失败',
          message: '',
          createdAt: DateTime.utc(2026, 12, 28, 6, 30),
        ),
      ]);
      final scope = ActiveAccountScope(
        epoch: 0,
        userId: 'alice',
        scopeKey: 'alice',
        preferences: prefs,
        conversationStore: ConversationStore(),
        personalStore: store,
      );
      final container = createTestProviderContainer(
        overrides: [activeAccountScopeProvider.overrideWithValue(scope)],
      );
      final log = container.read(activitiesProvider.notifier);
      await log.restore();

      bool isRead(String id) =>
          log.activities.firstWhere((a) => a.id == id).isRead;

      // Watermark rev=30 & readAt=08:00 marks rev-30 and ai-done read, but
      // leaves rev-31/rev-32 and device-local app-upd/lib-fail unread.
      expect(isRead('rev-30'), isTrue);
      expect(isRead('ai-done'), isTrue);
      expect(isRead('rev-31'), isFalse);
      expect(isRead('rev-32'), isFalse);
      expect(isRead('app-upd'), isFalse);
      expect(isRead('lib-fail'), isFalse);

      // Another device read a later AI reply, but neither catalog batch.
      store.readAt = DateTime.utc(2026, 12, 28, 11);
      final syncAi = await log.readForReload(scope, const ScopeReloadHint());
      syncAi();
      expect(isRead('rev-31'), isFalse);
      expect(isRead('rev-32'), isFalse);

      // Skipping rev-31 to read rev-32 must NOT advance cloud watermark past 30.
      await log.markActivityRead('rev-32');
      expect(isRead('rev-32'), isTrue);
      expect(store.catalogRevision, 30);

      // Once rev-31 is also read, the contiguous frontier advances to 32!
      await log.markActivityRead('rev-31');
      await Future<void>.delayed(Duration.zero);
      expect(store.catalogRevision, 32);

      // Remote sync from another device advancing watermark marks new batches read.
      log.record(
        kind: AppActivityKind.libraryUpdate,
        title: '后续上新',
        message: '',
        createdAt: DateTime.utc(2026, 12, 28, 10, 45),
        targetKey: 'origin:33',
      );
      expect(
        log.activities.firstWhere((a) => a.targetKey == 'origin:33').isRead,
        isFalse,
      );
      store.catalogRevision = 33;
      final commit = await log.readForReload(scope, const ScopeReloadHint());
      commit();
      expect(
        log.activities.firstWhere((a) => a.targetKey == 'origin:33').isRead,
        isTrue,
      );
      // Device-local appUpdate remains unread until handled locally or pruned.
      expect(isRead('app-upd'), isFalse);

      // pruneStale removes already-installed appUpdate & deleted AI sessions.
      log.pruneStale(installedBuild: 89, activeConversationIds: const {});
      expect(log.activities.any((a) => a.id == 'app-upd'), isFalse);
      expect(log.activities.any((a) => a.id == 'ai-done'), isFalse);
      expect(log.activities.any((a) => a.id == 'lib-fail'), isTrue);
    },
  );
}
