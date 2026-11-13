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
