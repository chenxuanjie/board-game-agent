import 'package:app_ai_assistant/logic.dart' show AgentTool, AgentToolResult;

import '../../../app/state/browse_session.dart';
import '../../games/models/game_info.dart';
import '../../games/models/game_ranking_entry.dart';
import '../../games/models/game_metadata_text.dart';
import '../models/chat_message.dart';
import 'app_navigation_intent.dart';

/// The model supplies search criteria only. The app supplies the current
/// account, conversation and catalog scope.
class AppQueryTools {
  const AppQueryTools({
    required this.catalog,
    required this.rankings,
    required this.favorites,
    required this.isCurrentRun,
    required this.accountScope,
  });

  final List<GameInfo>? Function() catalog;
  final List<GameRankingEntry>? Function() rankings;
  final List<GameInfo>? Function() favorites;
  final bool Function(String?) isCurrentRun;
  final String? Function() accountScope;

  static const _sorts = ['catalog', 'score', 'name'];
  static const _page = {'limit', 'offset'};
  static const _filters = {
    ..._page,
    'query',
    'players',
    'category',
    'max_minutes',
    'minimum_score',
    'sort',
  };

  List<AgentTool> bind({
    required String? conversationId,
    required String prompt,
    required List<ChatMessage> history,
  }) {
    final account = accountScope();
    final startIsCurrent = isCurrentRun(conversationId);
    bool isCurrent() =>
        account != null &&
        startIsCurrent &&
        isCurrentRun(conversationId) &&
        accountScope() == account;

    bool filters(Map<String, dynamic> args) {
      final score = args['minimum_score'];
      return _validFilters(args) &&
          _validPage(args) &&
          (args['sort'] == null || _sorts.contains(args['sort'])) &&
          (score == null || score is num && score >= 0 && score <= 10);
    }

    return [
      _tool(
        'get_conversation_history',
        {..._page, 'order', 'answered_only', 'include_answers', 'query'},
        (args) =>
            (args['order'] == null ||
                const ['earliest', 'latest'].contains(args['order'])) &&
            (args['answered_only'] == null || args['answered_only'] is bool) &&
            (args['include_answers'] == null ||
                args['include_answers'] is bool) &&
            _validQuery(args['query']) &&
            _validPage(args),
        isCurrent,
        (args) => _readHistory(history, prompt, args),
      ),
      _tool(
        'search_games',
        _filters,
        filters,
        isCurrent,
        (args) => _readGames(catalog(), 'app_catalog', args),
      ),
      _tool(
        'get_game_details',
        {'name', 'game_id'},
        (args) =>
            (args['name'] == null) != (args['game_id'] == null) &&
            _validQuery(args['name']) &&
            _validQuery(args['game_id'], max: 128),
        isCurrent,
        _details,
      ),
      _tool(
        'list_favorites',
        _filters,
        filters,
        () => isCurrent() && account != null,
        (args) => _readGames(favorites(), 'personal_favorites', args),
      ),
      _tool(
        'get_filtered_rankings',
        {..._filters, 'rank'},
        (args) => filters(args) && _integer(args['rank'], 1, 100000),
        isCurrent,
        _readRankings,
      ),
    ];
  }

  AgentTool _tool(
    String name,
    Set<String> keys,
    bool Function(Map<String, dynamic>) validate,
    bool Function() authorize,
    AgentToolResult Function(Map<String, dynamic>) read,
  ) => AgentTool(
    name: name,
    validate: (args) => args.keys.every(keys.contains) && validate(args),
    authorize: authorize,
    execute: (args, _) async => read(args),
  );

  AgentToolResult _readRankings(Map<String, dynamic> args) {
    final entries = rankings();
    if (entries == null) {
      return const AgentToolResult.failure('rankings_unavailable');
    }
    final eligible = _filter(
      entries.map((entry) => entry.game).toList(),
      args,
    ).map((game) => game.id).toSet();
    final rank = args['rank'];
    final matches = entries
        .where(
          (entry) =>
              eligible.contains(entry.game.id) &&
              (rank == null || entry.rank == rank),
        )
        .toList();
    return _pageResult(
      'last_synced_cumulative_favorites_plus_local_selection',
      'games',
      matches,
      args,
      (entry) => {
        ...summary(entry.game),
        'rank': entry.rank,
        'favorite_count': entry.favoriteCount,
      },
    );
  }

  static bool _integer(Object? value, int min, int max) =>
      value == null || value is int && value >= min && value <= max;

  static bool _validQuery(Object? value, {int max = 70}) =>
      value == null ||
      value is String && value.trim().isNotEmpty && value.length <= max;

  static bool _validPage(Map<String, dynamic> args) =>
      _integer(args['limit'], 0, 10) && _integer(args['offset'], 0, 100000);

  static bool _validFilters(Map<String, dynamic> args) =>
      _validQuery(args['query']) &&
      _integer(args['players'], 1, 99) &&
      _integer(args['max_minutes'], 1, 1440) &&
      (args['category'] == null ||
          LibraryBrowseState.categories.skip(1).contains(args['category']));

  List<GameInfo> _filter(List<GameInfo> games, Map<String, dynamic> args) {
    final filters = LibraryBrowseState()
      ..query = args['query'] as String? ?? ''
      ..player = (args['players'] as int?)?.toString()
      ..category = LibraryBrowseState.categories.indexOf(
        args['category'] as String? ?? 'all',
      )
      ..minScore = (args['minimum_score'] as num?)?.toDouble()
      ..sort = args['sort'] as String? ?? 'catalog';
    final maxMinutes = args['max_minutes'] as int?;
    final matches = filters.filter(games);
    return maxMinutes == null
        ? matches
        : matches
              .where(
                (game) => (_maxMinutes(game) ?? (maxMinutes + 1)) <= maxMinutes,
              )
              .toList();
  }

  // Catalog time is display text. Accept only a whole-game minute value/range;
  // per-act or unknown values must not masquerade as a duration guarantee.
  static final _minuteRange = RegExp(r'^(\d+)(?:[–-](\d+))?\s*(?:分钟|min)$');

  static int? _maxMinutes(GameInfo game) {
    final match = _minuteRange.firstMatch(
      GameMetadataText.playTime(game.playTime).toLowerCase(),
    );
    return match == null ? null : int.tryParse(match[2] ?? match[1]!);
  }

  AgentToolResult _readGames(
    List<GameInfo>? games,
    String source,
    Map<String, dynamic> args,
  ) {
    if (games == null) return AgentToolResult.failure('${source}_unavailable');
    final matches = _filter(games, args);
    return _pageResult(source, 'games', matches, args, summary);
  }

  AgentToolResult _details(Map<String, dynamic> args) {
    final games = catalog();
    if (games == null) {
      return const AgentToolResult.failure('app_catalog_unavailable');
    }
    final id =
        args['game_id'] as String? ??
        AppNavigationIntent.resolveGameId(args['name'] as String, games);
    final game = games.where((game) => game.id == id).firstOrNull;
    if (game == null) {
      return const AgentToolResult.failure('game_not_found_or_ambiguous');
    }
    return AgentToolResult.success(
      'data_read',
      data: {
        'source': 'app_catalog',
        'game': {
          ...summary(game),
          if (game.summary.isNotEmpty) 'summary': excerpt(game.summary, 360),
        },
      },
    );
  }

  AgentToolResult _readHistory(
    List<ChatMessage> history,
    String prompt,
    Map<String, dynamic> args,
  ) {
    final turns = <({ChatMessage question, ChatMessage? answer})>[];
    final end =
        history.lastOrNull?.role == ChatRole.user &&
            history.last.text.trim() == prompt.trim()
        ? history.length - 1
        : history.length;
    for (var i = 0; i < end; i++) {
      final message = history[i];
      if (message.role != ChatRole.user || message.text.trim().isEmpty) {
        continue;
      }
      final next = i + 1 < end ? history[i + 1] : null;
      final answer =
          next?.role == ChatRole.assistant &&
              next?.state == ChatMessageState.complete &&
              next!.text.trim().isNotEmpty
          ? next
          : null;
      turns.add((question: message, answer: answer));
    }
    final query = (args['query'] as String?)?.trim().toLowerCase();
    final answeredOnly = args['answered_only'] == true;
    final includeAnswers = args['include_answers'] == true;
    final ordered = args['order'] == 'earliest' ? turns : turns.reversed;
    final matches = ordered
        .where(
          (turn) =>
              (!answeredOnly || turn.answer != null) &&
              (query == null ||
                  turn.question.text.toLowerCase().contains(query) ||
                  (includeAnswers &&
                      (turn.answer?.text.toLowerCase().contains(query) ??
                          false))),
        )
        .toList();
    return _pageResult(
      'current_conversation',
      'turns',
      matches,
      args,
      (turn) => {
        'asked_at': turn.question.timestamp.toUtc().toIso8601String(),
        'question': excerpt(turn.question.text, 400),
        if (includeAnswers)
          'answer': turn.answer == null
              ? null
              : excerpt(turn.answer!.text, 700),
      },
      metadata: {
        'coverage': 'retained_records',
        'excludes_current_request': true,
        'order': args['order'],
        'retained_user_turns': turns.length,
        'retained_answered_turns': turns
            .where((turn) => turn.answer != null)
            .length,
      },
    );
  }

  AgentToolResult _pageResult<T>(
    String source,
    String key,
    List<T> matches,
    Map<String, dynamic> args,
    Map<String, Object?> Function(T) encode, {
    Map<String, Object?> metadata = const {},
  }) {
    final offset = args['offset'] as int? ?? 0;
    final limit = args['limit'] as int? ?? 5;
    final page = matches.skip(offset).take(limit).map(encode).toList();
    return AgentToolResult.success(
      'data_read',
      data: {
        'source': source,
        ...metadata,
        'total': matches.length,
        'returned': page.length,
        if (limit > 0 && offset + page.length < matches.length)
          'next_offset': offset + page.length,
        if (limit > 0) key: page,
      },
    );
  }

  Map<String, Object?> summary(GameInfo game) => {
    'game_id': game.id,
    'title': excerpt(game.title, 100),
    'players': game.supportedPlayers.take(20).toList(),
    'categories': game.browseCategories.take(8).toList(),
    if (game.playTime.isNotEmpty) 'play_time': excerpt(game.playTime, 60),
    'max_minutes': ?_maxMinutes(game),
    if (double.tryParse(game.score) case final double score when score.isFinite)
      'score': score,
  };

  static String excerpt(String value, int limit) {
    final chars = value.trim().runes.take(limit + 1).toList();
    return chars.length <= limit
        ? String.fromCharCodes(chars)
        : '${String.fromCharCodes(chars.take(limit))}…';
  }
}
