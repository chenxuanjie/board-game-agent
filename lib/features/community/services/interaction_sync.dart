import 'package:app_client/app_client.dart';
import 'package:powersync/powersync.dart';
import '../../identity/services/board_sync_database.dart';

const reminderSchema = Schema([
  Table('community_notifications', [
    Column.text('actor_name'),
    Column.text('excerpt'),
    Column.text('kind'),
    Column.text('created_at'),
    Column.text('game_slug'),
    Column.text('comment_id'),
  ]),
]);

/// This grant can only renew a short-lived unread stream, never an API session.
class InteractionConnector extends PowerSyncBackendConnector {
  InteractionConnector(this.client, this.user, this.grant, {this.onRevoked});
  final AppJsonClient client;
  final String user, grant;
  final void Function()? onRevoked;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    try {
      final data = await client.request(
        '/v1/community/notifications/sync-credentials',
        token: grant,
        body: {},
      );
      return boardSyncCredentials(
        client,
        data,
        userId: user,
        syncScope: 'notify',
      );
    } on AppClientFailure catch (e) {
      if (e.status == 401 || e.status == 403) {
        onRevoked?.call();
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    if (await database.getCrudBatch(limit: 1) != null) {
      throw StateError('提醒仅支持读取');
    }
  }
}

const reminderQuery = '''
 SELECT *,count(*) OVER () AS total FROM community_notifications
 ORDER BY created_at DESC,id DESC LIMIT 5
''';

String _interactionVerb(Object? kind) => switch (kind) {
  'reply' => '回复了你',
  'like' => '赞了你的评论',
  'dislike' => '给你的评论竖了中指',
  _ => '提到了你',
};

Map<String, dynamic> interactionSummary(List<Map<String, dynamic>> rows) => {
  'count': rows.isEmpty ? 0 : rows.first['total'],
  'items': [
    for (final row in rows.take(5))
      {
        'id': row['id'],
        'created': row['created_at'],
        'game': row['game_slug'],
        'comment': row['comment_id'],
        'title':
            '${row['actor_name']} ${_interactionVerb(row['kind'])} · ${row['game_slug']}',
        'excerpt': row['excerpt'] ?? '',
      },
  ],
};
