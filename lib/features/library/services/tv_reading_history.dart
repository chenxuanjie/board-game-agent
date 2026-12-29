import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/resolved_document.dart';

class TvReadingBookmark {
  const TvReadingBookmark(this.gameId, this.document, this.position);

  final String gameId;
  final String document;
  final DocumentReadingPosition position;
}

/// Last rulebook read in TV mode on this installation and account.
class TvReadingHistory {
  const TvReadingHistory();

  String _key(String? scope) =>
      'board_game_agent.tv_reading.v1.${scope ?? 'guest'}';

  Future<TvReadingBookmark?> load(String? scope) async {
    final saved = (await SharedPreferences.getInstance()).getString(
      _key(scope),
    );
    if (saved == null) return null;
    try {
      final data = jsonDecode(saved);
      if (data case {
        'gameId': final String game,
        'document': final String document,
      }) {
        final page = data['page'];
        final offset = data['offset'];
        if (page is int && page > 0) {
          return TvReadingBookmark(game, document, (page: page, offset: null));
        }
        if (offset is num && offset.isFinite && offset >= 0) {
          return TvReadingBookmark(game, document, (
            page: null,
            offset: offset.toDouble(),
          ));
        }
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  Future<void> save(String? scope, TvReadingBookmark bookmark) async {
    final saved = await (await SharedPreferences.getInstance()).setString(
      _key(scope),
      jsonEncode({
        'gameId': bookmark.gameId,
        'document': bookmark.document,
        'page': bookmark.position.page,
        'offset': bookmark.position.offset,
      }),
    );
    if (!saved) throw StateError('TV reading progress could not be saved');
  }
}
