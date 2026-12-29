import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../identity/services/board_personal_store.dart';

enum CommentNoticeKind {
  reply,
  mention,
  like,
  dislike;

  static CommentNoticeKind parse(Object? raw) => switch (raw) {
    'reply' => CommentNoticeKind.reply,
    'mention' => CommentNoticeKind.mention,
    'like' => CommentNoticeKind.like,
    'dislike' => CommentNoticeKind.dislike,
    _ => CommentNoticeKind.mention,
  };

  bool get isDiscussion =>
      this == CommentNoticeKind.reply || this == CommentNoticeKind.mention;
  bool get isReaction =>
      this == CommentNoticeKind.like || this == CommentNoticeKind.dislike;
}

class CommentNotice {
  CommentNotice(Map<String, dynamic> row)
    : id = row['id'] as String,
      comment = row['comment_id'] as String,
      game = row['game_slug'] as String,
      actor = row['actor_name'] as String,
      excerpt = (row['excerpt'] as String?) ?? '',
      parentExcerpt = (row['parent_excerpt'] as String?) ?? '',
      kind = CommentNoticeKind.parse(row['kind']),
      created = DateTime.parse(row['created_at'] as String),
      unread = row['read_at'] == null;

  final String id, comment, game, actor, excerpt, parentExcerpt;
  final CommentNoticeKind kind;
  final bool unread;
  final DateTime created;

  bool get reply => kind == CommentNoticeKind.reply;
}

// Key by database identity so switching accounts cannot retain the last stream value.
final _inbox = StreamProvider.autoDispose
    .family<List<CommentNotice>, BoardPersonalStore>(
      (ref, store) => store.database
          .watch(
            'SELECT * FROM community_notifications ORDER BY created_at DESC,id DESC',
          )
          .map((rows) => rows.map(CommentNotice.new).toList(growable: false)),
    );

final commentInboxProvider =
    Provider.autoDispose<AsyncValue<List<CommentNotice>>>((ref) {
      if (ref.watch(workspaceIdentityUnavailableProvider)) {
        return const AsyncData([]);
      }
      final scope = ref.watch(activeAccountScopeProvider);
      final store = scope.personalStore;
      if (store == null) return const AsyncData([]);
      return ref.watch(_inbox(store));
    });
final unreadCommentCountProvider = Provider.autoDispose<int>(
  (ref) =>
      ref.watch(commentInboxProvider).value?.where((n) => n.unread).length ?? 0,
);
