import '../../games/models/game_info.dart';

enum AppWriteKind {
  addFavorite('add_favorite', '加入收藏', 'add to favorites'),
  removeFavorite('remove_favorite', '取消收藏', 'remove from favorites'),
  castVote('cast_game_vote', '投票', 'vote'),
  withdrawVote('withdraw_game_vote', '撤回投票', 'withdraw vote'),
  comment('post_game_comment', '发表评论', 'post a comment'),
  deleteComment('delete_game_comment', '删除评论', 'delete comment');

  const AppWriteKind(this.tool, this.zh, this.en);
  final String tool, zh, en;

  bool get isVote => this == castVote || this == withdrawVote;
}

class AppWriteIntent {
  const AppWriteIntent(this.kind, this.game, {this.comment});

  final AppWriteKind kind;
  final GameInfo game;
  final String? comment;
}
