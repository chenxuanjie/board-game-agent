import '../../games/models/game_info.dart';

enum AppNavigationPage {
  home('home', '首页', 'Home'),
  settings('settings', '设置', 'Settings'),
  library('games', '桌游库', 'Game Library'),
  search('search', '桌游搜索', 'Game Search'),
  favorites('favorites', '收藏页', 'Favorites'),
  globalAssistant('assistant', '全局 AI 助手', 'Global AI Assistant'),
  gameDetail('game_detail', '桌游详情页', 'Game Details'),
  gameAssistant('game_assistant', '单桌游 AI 助手', 'Game AI Assistant');

  const AppNavigationPage(this.id, this.zh, this.en);

  final String id;
  final String zh;
  final String en;

  bool get isAssistant =>
      this == AppNavigationPage.globalAssistant ||
      this == AppNavigationPage.gameAssistant;
}

class AppNavigationIntent {
  const AppNavigationIntent(this.page, {this.gameId});

  final AppNavigationPage page;
  final String? gameId;

  bool get needsGame =>
      page == AppNavigationPage.gameDetail ||
      page == AppNavigationPage.gameAssistant;

  static final _chineseShorthand = RegExp(r'^[㐀-鿿]{3,}$');

  static String? resolveGameId(String name, Iterable<GameInfo> games) {
    final title = name.trim().toLowerCase();
    if (title.isEmpty) return null;
    var matches = games
        .where(
          (game) => [
            game.title,
            game.subtitle,
            ...game.aliases,
          ].any((name) => name.trim().toLowerCase() == title),
        )
        .take(2)
        .toList();
    // A Chinese shorthand may omit the end of a title. An exact name or
    // alias takes precedence, and multiple editions still require clarification.
    if (matches.isEmpty && _chineseShorthand.hasMatch(title)) {
      matches = games
          .where((game) => game.title.trim().startsWith(title))
          .take(2)
          .toList();
    }
    return matches.length == 1 ? matches.single.id : null;
  }
}
