import '../../games/models/game_info.dart';

enum AppWriteKind {
  addFavorite('add_favorite'),
  removeFavorite('remove_favorite'),
  castVote('cast_game_vote'),
  withdrawVote('withdraw_game_vote'),
  comment('post_game_comment'),
  deleteComment('delete_game_comment');

  const AppWriteKind(this.tool);
  final String tool;

  bool get requiresConfirmation => this == deleteComment;
  bool get isVote => this == castVote || this == withdrawVote;
}

/// A write proposal must match an explicit command for the exact game.
/// Anything outside these forms can be clarified in the chat.
bool authorizesAgentWrite(
  AppWriteKind kind, {
  required String prompt,
  required GameInfo game,
  String? comment,
}) {
  final names = [game.title, game.subtitle, game.slug, ...game.aliases]
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .map(RegExp.escape)
      .join('|');
  if (names.isEmpty) return false;
  final target = '(?:《(?:$names)》|「(?:$names)」|(?:$names))';
  final command = switch (kind) {
    AppWriteKind.addFavorite =>
      '(?:(?:收藏|加入收藏)\\s*$target|把\\s*$target\\s*(?:加入|添加到|放入)\\s*(?:我的)?收藏|(?:favorite|add to favorites)\\s+$target|add\\s+$target\\s+to (?:my )?favorites)',
    AppWriteKind.removeFavorite =>
      '(?:(?:取消收藏|移除收藏)\\s*$target|把\\s*$target\\s*从(?:我的)?收藏(?:移除|删除)|(?:unfavorite|remove from favorites)\\s+$target|remove\\s+$target\\s+from (?:my )?favorites)',
    AppWriteKind.castVote =>
      '(?:(?:给|为)\\s*$target\\s*投票|投票给\\s*$target|vote for\\s+$target)',
    AppWriteKind.withdrawVote =>
      '(?:(?:撤回|取消)\\s*(?:给|为)?\\s*$target\\s*(?:的)?投票|withdraw (?:my )?vote for\\s+$target)',
    AppWriteKind.comment =>
      '(?:(?:在|给|为)\\s*$target\\s*(?:下|的)?\\s*(?:发表|发|写)?(?:一条)?评论|(?:post (?:a )?comment (?:on|for)|comment on)\\s+$target)\\s*[：:]\\s*(.+)',
    AppWriteKind.deleteComment =>
      '(?:(?:删除|移除)\\s*(?:我在|我对|在|对)?\\s*$target\\s*(?:下|里|的)?\\s*(?:我的)?评论.*|delete (?:my |the )?comment (?:on|for)\\s+$target(?:\\s+.+)?)',
  };
  final match = RegExp(
    '^(?:请(?:帮我)?|帮我|please\\s+|can you\\s+)?\\s*$command\\s*[。！!.]?\$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(prompt.trim());
  if (match == null) return false;
  return kind != AppWriteKind.comment ||
      (comment != null && match.group(1)?.trim() == comment.trim());
}
