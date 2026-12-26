import 'dart:async';
import 'dart:convert';
import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/game_comment.dart';
import 'community_media_service.dart';

/// Public reads and authenticated, durable idempotent commands are independent.
/// Each instance is pinned to its service/account; late work cannot cross it.
final class GameCommentsService extends ChangeNotifier {
  GameCommentsService({
    required this.client,
    required this.scope,
    required this.isActive,
    required this.displayName,
    this.writesBlocked,
    this.onPublicRows,
    this.token,
    this.uid = '',
    http.Client Function()? mediaHttpClientFactory,
  }) : media = CommunityMediaService(
         client: client,
         token: token,
         httpClientFactory: mediaHttpClientFactory,
       );

  final AppJsonClient client;
  final CommunityMediaService media;
  final String scope, uid;
  final bool Function() isActive;
  final bool Function()? writesBlocked;
  final void Function(String)? onPublicRows;
  final String Function() displayName;
  final Future<String> Function()? token;

  Future<Map<String, dynamic>> _community(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    _check();
    if (token == null || (body != null && !canWrite)) throw StateError('请先登录');
    final access = await token!();
    _check();
    final result = await client.request(
      '/v1/community/$path',
      get: body == null,
      token: access,
      body: body,
    );
    _check();
    return result;
  }

  Future<Map<String, dynamic>> reminderGrant() =>
      _community('notifications/grant', body: {});

  Future<Map<String, dynamic>> players({
    String game = '',
    String root = '',
    String query = '',
  }) => _community(
    Uri(
      path: 'players',
      queryParameters: {'game': game, 'root': root, 'q': query},
    ).toString(),
  );

  Future<void> setPublicNickname(String nickname) async {
    await _community('players/me', body: {'nickname': nickname.trim()});
  }

  Future<void> markRead(List<String> ids) async {
    for (var i = 0; i < ids.length; i += 500) {
      await _community(
        'notifications/read',
        body: {'ids': ids.skip(i).take(500).toList()},
      );
    }
  }

  Future<List<CommentOperation>> locate(String game, String id) async {
    if (!CommentOperation.gamePattern.hasMatch(game) ||
        !CommentOperation.idPattern.hasMatch(id)) {
      throw StateError('评论地址无效');
    }
    final data = await _community('comments/$game/locate/$id');
    final rows = [data['root'], ...data['replies'] as List];
    if (!rows.any((r) => r['id'] == id && r['deleted'] != true)) {
      throw StateError('评论已删除');
    }
    return [
      for (final r in rows)
        if (r['deleted'] != true)
          CommentOperation.fromJson(r as Map<String, dynamic>),
    ];
  }

  bool get readOnly => token == null;
  bool get canWrite =>
      !readOnly && !_disposed && isActive() && writesBlocked?.call() != true;

  final _games = <String>{};
  final _watchCounts = <String, int>{};
  final _requestedGames = <String>{};
  final _rows = <String, Map<String, dynamic>>{};
  final _rootOrder = <String, List<String>>{};
  final _nextCursors = <String, String?>{};
  final _totalCounts = <String, int>{};
  final _serverSupportsV2 = <String, bool>{};
  final _myRootCommentIds = <String, String?>{};
  final _ratings = <String, CommentRatingSummary>{};
  final _queries = <String, CommentQuery>{};
  final _expandWindow = <String>{};
  final _loadingMore = <String, bool>{};
  final _replyThreads = <String, ReplyThreadState>{};

  final _commands = <Map<String, dynamic>>[];
  final _rejections = <String, String>{};
  final _withdrawn = <String>{};
  final _optimistic = <String, Map<String, dynamic>>{};
  final _optimisticEdits =
      <
        String,
        ({
          String text,
          List<CommentMention> mentions,
          bool isSpoiler,
          DateTime editedAt,
        })
      >{};
  final _votes = <String, CommentVote>{};

  Future<void>? _ready, _sync;
  Future<void>? _writes;
  final _pendingDrafts = <String, String?>{};
  bool _stateDirty = false;
  SharedPreferences? _prefs;
  bool _disposed = false, loading = false;
  String? error;
  Timer? _retry;
  int _attempts = 0;

  String get _key => 'board.community.api.v1.$scope';
  bool get pending => _commands.isNotEmpty;
  bool wasWithdrawn(String id) => _withdrawn.contains(id);

  CommentQuery queryFor(String game) => _queries[game] ?? const CommentQuery();
  String? nextCursorFor(String game) => _nextCursors[game];
  bool hasMoreFor(String game) => _nextCursors[game] != null;
  bool loadingMoreFor(String game) => _loadingMore[game] == true;
  int totalCountFor(String game) {
    if (_serverSupportsV2[game] == true) {
      return _totalCounts[game] ?? 0;
    }
    return feedComments(game).where((c) => !c.deleted).length;
  }

  /// True when the signed-in user already has a confirmed live root comment for
  /// [game], independent of active sort/filter selection. Never counts unconfirmed
  /// optimistic rows so an in-flight composer is never unmounted before sync settles.
  bool hasOwnRootComment(String game) {
    if (!canWrite || uid.isEmpty) return false;
    if (_myRootCommentIds.containsKey(game)) {
      final id = _myRootCommentIds[game];
      if (id == null) return false;
      final deleting = _commands.any(
        (c) => c['action'] == 'delete' && c['comment_id'] == id,
      );
      return !deleting;
    }
    for (final row in _rows.values) {
      if (row['game_slug'] == game &&
          row['root_id'] == null &&
          row['author_id'] == uid &&
          row['deleted'] != true) {
        final deleting = _commands.any(
          (c) => c['action'] == 'delete' && c['comment_id'] == row['id'],
        );
        if (!deleting) return true;
      }
    }
    return false;
  }

  static bool _matchesQuery(GameComment item, CommentQuery query) {
    final filtered = query.filter != CommentFilter.all || query.hasRatingBucket;
    if (!filtered) return true;
    if (item.deleted) return false;
    switch (query.filter) {
      case CommentFilter.all:
        break;
      case CommentFilter.photos:
        if (item.operation.media.isEmpty) return false;
      case CommentFilter.high:
        final rating = item.operation.rating;
        if (rating == null || rating < 8) return false;
      case CommentFilter.low:
        final rating = item.operation.rating;
        if (rating == null || rating > 6) return false;
    }
    if (query.ratingMin != null) {
      final rating = item.operation.rating;
      if (rating == null || rating < query.ratingMin!) return false;
    }
    if (query.ratingMax != null) {
      final rating = item.operation.rating;
      if (rating == null || rating > query.ratingMax!) return false;
    }
    return true;
  }

  CommentRatingSummary ratingsFor(String game) {
    final server = _ratings[game];
    if (server != null) return server;
    // Fallback for test fixtures that omit the `ratings` summary object.
    final dist = <int, int>{for (var i = 1; i <= 10; i++) i: 0};
    var count = 0;
    var sum = 0;
    for (final row in _rows.values) {
      if (row['game_slug'] != game ||
          row['deleted'] == true ||
          row['root_id'] != null) {
        continue;
      }
      final rating = (row['rating'] as num?)?.toInt();
      if (rating != null && rating >= 1 && rating <= 10) {
        dist[rating] = (dist[rating] ?? 0) + 1;
        count++;
        sum += rating;
      }
    }
    return CommentRatingSummary(
      count: count,
      average: count == 0 ? null : sum / count,
      distribution: Map.unmodifiable(dist),
    );
  }

  ReplyThreadState replyThreadFor(String rootId) =>
      _replyThreads[rootId] ?? ReplyThreadState(rootId: rootId);

  List<GameComment> publicComments(String slug) => List.unmodifiable(
    CommentProjection(
      _rows.values
          .where((row) => row['game_slug'] == slug)
          .map((row) => {...row, 'liked_by_me': false, 'my_vote': 0}),
    ).forGame(slug, const {}),
  );

  List<CommentCommandIssue> get issues {
    final codes = _blockedCodes();
    return [
      for (final command in _commands)
        if (codes[command['id']] case final code?)
          CommentCommandIssue(
            id: command['id'] as String,
            commentId: command['comment_id'] as String,
            game: command['game_slug'] as String,
            action: command['action'] as String,
            text: command['body'] as String? ?? '',
            parent: command['parent_id'] as String?,
            isSpoiler: command['is_spoiler'] == true,
            media: _optimisticMediaFor(command['comment_id'] as String),
            code: code,
          ),
    ];
  }

  List<CommentMedia> _optimisticMediaFor(String commentId) {
    final raw = _optimistic[commentId]?['media'];
    if (raw is! List) return const [];
    return [
      for (final item in raw.whereType<Map<String, dynamic>>())
        CommentMedia.fromJson(item),
    ];
  }

  Map<String, String> _blockedCodes() {
    final codes = Map<String, String>.of(_rejections);
    var changed = true;
    while (changed) {
      changed = false;
      final parents = {
        for (final command in _commands)
          if (command['action'] == 'publish' &&
              codes.containsKey(command['id']))
            command['comment_id'],
      };
      final earlierBlocked = <Object?>{};
      for (final command in _commands) {
        final id = command['id'] as String;
        if (!codes.containsKey(id) &&
            (parents.contains(command['parent_id']) ||
                earlierBlocked.contains(command['comment_id']))) {
          codes[id] = 'comment_dependency_blocked';
          changed = true;
        }
        if (codes.containsKey(id)) earlierBlocked.add(command['comment_id']);
      }
    }
    return codes;
  }

  Map<String, dynamic>? _nextCommand() {
    final blocked = _blockedCodes();
    final publishes = {
      for (final command in _commands)
        if (command['action'] == 'publish') command['comment_id'],
    };
    final earlier = <Object?>{};
    for (final command in _commands) {
      final target = command['comment_id'];
      final waitsForParent =
          command['parent_id'] != null &&
          publishes.contains(command['parent_id']);
      final waitsForEarlier = earlier.contains(target);
      earlier.add(target);
      if (!blocked.containsKey(command['id']) &&
          !waitsForParent &&
          !waitsForEarlier) {
        return command;
      }
    }
    return null;
  }

  String? _permanentCode(Map<String, dynamic> command, AppClientFailure error) {
    final action = command['action'];
    final permanent = switch ((action, error.status, error.code)) {
      (_, 422, 'comment_mention_invalid') => true,
      ('publish', 409, 'comment_parent_unavailable') => true,
      ('publish', 409, 'comment_media_unavailable') => true,
      ('publish', 409 || 422, 'comment_rejected') => true,
      ('publish', 422, 'comment_rating_not_allowed') => true,
      ('edit', 404, 'comment_unavailable') => true,
      ('edit', 403, 'comment_not_owned') => true,
      ('edit', 409, 'comment_deleted') => true,
      (
        'edit',
        422,
        'comment_rating_locked' ||
            'comment_media_locked' ||
            'comment_edit_invalid' ||
            'comment_rejected',
      ) =>
        true,
      ('delete' || 'vote' || 'like', 404, 'comment_unavailable') => true,
      ('vote' || 'like', 409, 'comment_deleted') => true,
      ('delete', 403, 'comment_not_owned') => true,
      _ => false,
    };
    return permanent ? error.code : null;
  }

  Set<String> get pendingIds => {
    for (final c in _commands)
      if (c['action'] == 'publish') c['comment_id'] as String,
  };

  bool get onlyVotesPending =>
      pending &&
      _commands.every((c) => c['action'] == 'vote' || c['action'] == 'like');
  bool get onlyLikesPending => onlyVotesPending;

  bool votePending(String id) => _commands.any(
    (c) =>
        (c['action'] == 'vote' || c['action'] == 'like') &&
        c['comment_id'] == id,
  );
  bool likePending(String id) => votePending(id);

  CommentVote? optimisticVote(String id) => _votes[id];
  bool? optimisticLike(String id) => switch (_votes[id]) {
    CommentVote.like => true,
    CommentVote.dislike || CommentVote.none => false,
    null => null,
  };

  bool voteInFlight(String id) => loading && votePending(id);
  bool likeInFlight(String id) => voteInFlight(id);

  CommentProjection? _projection;
  CommentProjection get projection => _projection ??= _buildProjection();

  CommentProjection _buildProjection() {
    final merged = <String, Map<String, dynamic>>{
      ..._rows,
      for (final entry in _optimistic.entries)
        if (entry.value['hidden'] != true) entry.key: entry.value,
    };
    for (final entry in _optimisticEdits.entries) {
      final row = merged[entry.key];
      if (row != null) {
        merged[entry.key] = {
          ...row,
          'text': entry.value.text,
          'mentions': [for (final m in entry.value.mentions) m.toJson()],
          'is_spoiler': entry.value.isSpoiler,
          'edited_at': entry.value.editedAt.toIso8601String(),
        };
      }
    }
    return CommentProjection(merged.values);
  }

  /// Applies local optimistic edit & vote overlays to a single comment.
  GameComment applyOptimistic(GameComment comment) {
    var current = comment;
    final edit = _optimisticEdits[comment.id];
    if (edit != null && !current.deleted) {
      final op = current.operation;
      current = current.copyWith(
        operation: CommentOperation(
          id: op.id,
          uid: op.uid,
          game: op.game,
          at: op.at,
          author: op.author,
          text: edit.text,
          mentions: edit.mentions,
          root: op.root,
          replyTo: op.replyTo,
          rating: op.rating,
          editedAt: edit.editedAt,
          isSpoiler: edit.isSpoiler,
          pinnedAt: op.pinnedAt,
          media: op.media,
          parentAuthor: op.parentAuthor,
        ),
      );
    }
    final vote = _votes[comment.id];
    if (vote != null && !current.deleted) {
      final oldLiked = current.myVote == CommentVote.like ? 1 : 0;
      final newLiked = vote == CommentVote.like ? 1 : 0;
      current = current.copyWith(
        likes: (current.likes + newLiked - oldLiked).clamp(0, 1 << 30),
        myVote: vote,
        likedByMe: vote == CommentVote.like,
      );
    }
    if (current.previewReplies.isNotEmpty) {
      current = current.copyWith(
        previewReplies: [
          for (final reply in current.previewReplies) applyOptimistic(reply),
        ],
      );
    }
    return current;
  }

  /// Server-ordered root comments for [game] merged with local pending roots.
  List<GameComment> feedComments(String game) {
    final rejectedPublishes = {
      for (final issue in issues)
        if (issue.action == 'publish') issue.commentId,
    };
    final query = queryFor(game);
    final proj = projection;
    final all = proj.forGame(game, pendingIds, sort: false);
    final byId = {for (final c in all) c.id: c};
    final ordered = <GameComment>[];
    final seen = <String>{};

    // Include optimistic pending root comments at the top when they match the active filter.
    for (final row in _optimistic.values) {
      if (row['hidden'] == true) continue;
      if (row['game_slug'] != game || row['root_id'] != null) continue;
      final id = row['id'] as String;
      if (rejectedPublishes.contains(id) || seen.contains(id)) continue;
      final item = byId[id];
      if (item != null) {
        final resolved = applyOptimistic(item);
        if (_matchesQuery(resolved, query)) {
          ordered.add(resolved);
          seen.add(id);
        }
      }
    }

    final serverOrder = _rootOrder[game];
    final serverFiltered = _serverSupportsV2[game] == true;
    if (serverOrder != null && serverFiltered) {
      for (final id in serverOrder) {
        if (seen.contains(id) || rejectedPublishes.contains(id)) continue;
        final item = byId[id];
        if (item != null) {
          final resolved = applyOptimistic(item);
          if (_matchesQuery(resolved, query)) {
            ordered.add(resolved);
            seen.add(id);
          }
        }
      }
    } else {
      final fallback = <GameComment>[];
      for (final item in all) {
        if (item.operation.root != null ||
            seen.contains(item.id) ||
            rejectedPublishes.contains(item.id)) {
          continue;
        }
        final resolved = applyOptimistic(item);
        if (_matchesQuery(resolved, query)) {
          fallback.add(resolved);
          seen.add(item.id);
        }
      }
      fallback.sort((a, b) {
        if (a.operation.isPinned != b.operation.isPinned) {
          return a.operation.isPinned ? -1 : 1;
        }
        if (query.sort == CommentSort.hot && a.likes != b.likes) {
          return b.likes.compareTo(a.likes);
        }
        final at = b.operation.at.compareTo(a.operation.at);
        return at != 0 ? at : b.id.compareTo(a.id);
      });
      ordered.addAll(fallback);
    }
    return ordered;
  }

  /// Replies for [rootId], combining loaded/preview replies and pending local replies.
  List<GameComment> repliesFor(String game, String rootId) {
    final rejectedPublishes = {
      for (final issue in issues)
        if (issue.action == 'publish') issue.commentId,
    };
    final thread = _replyThreads[rootId];
    final byId = <String, GameComment>{};

    if (thread != null && thread.replies.isNotEmpty) {
      for (final reply in thread.replies) {
        if (!reply.deleted) byId[reply.id] = applyOptimistic(reply);
      }
    } else {
      final rootRow = _rows[rootId];
      if (rootRow != null && rootRow['preview_replies'] is List) {
        for (final raw
            in (rootRow['preview_replies'] as List)
                .whereType<Map<String, dynamic>>()) {
          final op = CommentOperation.fromJson(raw);
          if (raw['deleted'] == true) continue;
          final vote = CommentVote.fromValue(
            raw['my_vote'],
            legacyLiked: raw['liked_by_me'] == true,
          );
          byId[op.id] = applyOptimistic(
            GameComment(
              operation: op,
              deleted: false,
              likes: (raw['likes'] as num?)?.toInt() ?? 0,
              likedByMe: vote == CommentVote.like,
              myVote: vote,
              pending: pendingIds.contains(op.id),
            ),
          );
        }
      }
    }

    // Merge flat replies (from legacy tests or local optimistic queue).
    final proj = projection;
    for (final item in proj.replies(game, rootId, pendingIds)) {
      if (item.operation.root != rootId ||
          item.deleted ||
          rejectedPublishes.contains(item.id)) {
        continue;
      }
      if (!byId.containsKey(item.id) || item.pending) {
        byId[item.id] = applyOptimistic(item);
      }
    }

    final list = byId.values.toList()
      ..sort((a, b) {
        final cmp = a.operation.at.compareTo(b.operation.at);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    return list;
  }

  static String newId([String prefix = 'c']) =>
      '$prefix${const Uuid().v4().replaceAll('-', '')}';

  void watchGame(String slug) {
    if (!CommentOperation.gamePattern.hasMatch(slug)) return;
    _watchCounts[slug] = (_watchCounts[slug] ?? 0) + 1;
    _games.add(slug);
  }

  void unwatchGame(String slug) {
    final count = _watchCounts[slug] ?? 0;
    if (count > 1) {
      _watchCounts[slug] = count - 1;
      return;
    }
    _watchCounts.remove(slug);
    if (!_commands.any((command) => command['game_slug'] == slug)) {
      _games.remove(slug);
      _requestedGames.remove(slug);
    }
  }

  Set<String> get watchedGames => Set.unmodifiable(_watchCounts.keys);

  Future<void> setQuery(String game, CommentQuery query) {
    if (_queries[game] == query && _rootOrder.containsKey(game)) {
      return Future.value();
    }
    _expandWindow.remove(game);
    _queries[game] = query;
    _nextCursors.remove(game);
    _notify();
    _games.add(game);
    _requestedGames.add(game);
    return _startSync();
  }

  // Replace a visible range only after every page is available.
  Future<Map<String, dynamic>> _readWindow(
    String game,
    int count, {
    String? rootId,
    CommentQuery? query,
    String? cursor,
  }) async {
    final field = rootId == null ? 'comments' : 'replies';
    final base = '/v1/community/comments/$game';
    final rows = <String, Map<String, dynamic>>{};
    final seen = <String>{};
    late Map<String, dynamic> response;
    do {
      final limit = (count - rows.length).clamp(20, rootId == null ? 100 : 50);
      final params =
          query?.toQueryString(limit: limit, cursor: cursor) ??
          Uri(queryParameters: {'limit': '$limit', 'cursor': ?cursor}).query;
      final path = rootId == null ? base : '$base/$rootId/replies';
      response = await client.request(
        '$path?$params',
        get: true,
        token: token == null ? null : await token!(),
      );
      _check();
      final page = (response[field] as List).cast<Map<String, dynamic>>();
      for (final row in page) {
        rows[row['id'] as String] = row;
      }
      cursor = response['next_cursor'] as String?;
      if (cursor != null && (page.isEmpty || !seen.add(cursor))) {
        throw StateError('评论分页无效');
      }
    } while (rows.length < count && cursor != null);
    return {...response, field: rows.values.toList()};
  }

  Future<Map<String, dynamic>> _refreshRoots(
    String game,
    CommentQuery query,
    int count,
  ) async {
    try {
      return await _readWindow(game, count, query: query);
    } on AppClientFailure catch (e) {
      if (e.code != 'comment_page_changed') rethrow;
      return _readWindow(game, count, query: query);
    }
  }

  Future<void> loadMore(String game) async {
    final cursor = _nextCursors[game];
    if (_disposed ||
        !isActive() ||
        cursor == null ||
        _loadingMore[game] == true) {
      return;
    }
    final expectedQuery = queryFor(game);
    _loadingMore[game] = true;
    _notify();
    try {
      final response = await client.request(
        '/v1/community/comments/$game?${expectedQuery.toQueryString(cursor: cursor)}',
        get: true,
        token: token == null ? null : await token!(),
      );
      _check();
      if (queryFor(game) != expectedQuery || cursor != _nextCursors[game]) {
        return;
      }
      final incoming = (response['comments'] as List)
          .cast<Map<String, dynamic>>();
      final order = _rootOrder.putIfAbsent(game, () => <String>[]);
      for (final row in incoming) {
        final id = row['id'] as String;
        _rows[id] = row;
        if (!order.contains(id)) order.add(id);
        for (final reply
            in (row['preview_replies'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()) {
          _rows[reply['id'] as String] = reply;
        }
      }
      _nextCursors[game] = response['next_cursor'] as String?;
      if (response['total_count'] is num) {
        _totalCounts[game] = (response['total_count'] as num).toInt();
      }
      if (response['ratings'] is Map<String, dynamic>) {
        _ratings[game] = CommentRatingSummary.fromJson(
          response['ratings'] as Map<String, dynamic>,
        );
      }
      onPublicRows?.call(game);
    } catch (e) {
      if (!_disposed && isActive() && queryFor(game) == expectedQuery) {
        if (e is AppClientFailure && e.code == 'comment_page_changed') {
          _requestedGames.add(game);
          _expandWindow.add(game);
          await _startSync();
          return;
        }
        error = '加载更多评论失败，请重试';
      }
    } finally {
      _loadingMore[game] = false;
      _notify();
    }
  }

  Future<void> loadReplies(
    String game,
    String rootId, {
    bool more = false,
  }) async {
    if (_disposed || !isActive()) return;
    final current = replyThreadFor(rootId);
    if (current.loading) return;
    if (more && current.nextCursor == null) return;
    final cursor = more ? current.nextCursor : null;
    _replyThreads[rootId] = ReplyThreadState(
      rootId: rootId,
      replies: current.replies,
      totalCount: current.totalCount,
      nextCursor: current.nextCursor,
      expanded: true,
      loading: true,
    );
    _notify();
    try {
      final response = await _readWindow(
        game,
        more ? 0 : current.replies.length,
        rootId: rootId,
        cursor: cursor,
      );
      if (!replyThreadFor(rootId).loading) return;
      final incomingRows = (response['replies'] as List)
          .cast<Map<String, dynamic>>();
      for (final row in incomingRows) {
        _rows[row['id'] as String] = row;
      }
      if (response['root'] is Map<String, dynamic>) {
        final rootMap = response['root'] as Map<String, dynamic>;
        final existingRoot = _rows[rootId];
        _rows[rootId] = {
          if (existingRoot != null) ...existingRoot,
          ...rootMap,
          if (existingRoot?['preview_replies'] != null)
            'preview_replies': existingRoot!['preview_replies'],
        };
      }
      final existingList = more ? current.replies : <GameComment>[];
      final byId = <String, GameComment>{
        for (final item in existingList) item.id: item,
      };
      for (final row in incomingRows) {
        final op = CommentOperation.fromJson(row);
        final vote = CommentVote.fromValue(
          row['my_vote'],
          legacyLiked: row['liked_by_me'] == true,
        );
        byId[op.id] = GameComment(
          operation: op,
          deleted: row['deleted'] == true,
          likes: (row['likes'] as num?)?.toInt() ?? 0,
          likedByMe: vote == CommentVote.like,
          myVote: vote,
          pending: pendingIds.contains(op.id),
        );
      }
      final sorted = byId.values.toList()
        ..sort((a, b) {
          final cmp = a.operation.at.compareTo(b.operation.at);
          return cmp != 0 ? cmp : a.id.compareTo(b.id);
        });
      _replyThreads[rootId] = ReplyThreadState(
        rootId: rootId,
        replies: sorted,
        totalCount: (response['total_count'] as num?)?.toInt() ?? sorted.length,
        nextCursor: response['next_cursor'] as String?,
        expanded: true,
      );
    } catch (_) {
      if (!_disposed && isActive() && replyThreadFor(rootId).loading) {
        _replyThreads[rootId] = ReplyThreadState(
          rootId: rootId,
          replies: current.replies,
          totalCount: current.totalCount,
          nextCursor: current.nextCursor,
          expanded: true,
          error: '回复加载失败，请重试',
        );
      }
    } finally {
      _notify();
    }
  }

  void collapseReplies(String rootId) {
    final current = _replyThreads[rootId];
    if (current == null || !current.expanded) return;
    _replyThreads[rootId] = ReplyThreadState(
      rootId: rootId,
      replies: current.replies,
      totalCount: current.totalCount,
      nextCursor: current.nextCursor,
      expanded: false,
    );
    _notify();
  }

  Future<void> refreshGames(Iterable<String> changed) {
    _requestedGames.addAll(changed.where(_watchCounts.containsKey));
    return _requestedGames.isEmpty ? Future.value() : _startSync();
  }

  void _check() {
    if (_disposed || !isActive()) throw StateError('账号已切换');
  }

  void _notify() {
    _projection = null;
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() =>
      _ready ??= _restoreQueue().catchError((Object error, StackTrace stack) {
        _ready = null;
        Error.throwWithStackTrace(error, stack);
      });
  Future<void> _restoreQueue() async {
    _prefs = await SharedPreferences.getInstance();
    final raw = _prefs!.getString(_key);
    if (raw == null) return;
    final commands = <Map<String, dynamic>>[];
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final loadedCommands = (data['commands'] as List)
        .cast<Map<String, dynamic>>();
    for (final cmd in loadedCommands) {
      // Migrate any legacy pre-v2 offline `like` command to v2 `vote`.
      if (cmd['action'] == 'like') {
        final migrated = Map<String, dynamic>.of(cmd);
        final active = migrated.remove('active') == true;
        migrated['action'] = 'vote';
        migrated['vote'] = active ? 1 : 0;
        commands.add(migrated);
      } else {
        commands.add(cmd);
      }
    }
    final rejections = Map<String, String>.from(
      data['rejections'] as Map? ?? {},
    );
    final games = commands
        .map((command) => command['game_slug'] as String)
        .toSet();
    final optimistic = {
      for (final r in (data['optimistic'] as List).cast<Map<String, dynamic>>())
        r['id'] as String: r,
    };
    _commands.addAll(commands);
    _rejections.addAll(rejections);
    _games.addAll(games);
    _optimistic.addAll(optimistic);
    _projection = null;
  }

  Future<void> _local(Future<void> Function() work) {
    final next = (_writes ?? Future<void>.value()).then((_) async {
      if (_disposed) throw StateError('评论服务已关闭');
      await work();
    });
    // The scheduler stays usable; callers still receive their own failure.
    // Pending payloads, rather than a rejected Future, govern handoff safety.
    final tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _writes = tail;
    tail.then((_) {
      if (identical(_writes, tail)) _writes = null;
    });
    return next;
  }

  Future<void> _save() async {
    _projection = null;
    _stateDirty = true;
    final raw = jsonEncode({
      'commands': _commands,
      'rejections': _rejections,
      'optimistic': _optimistic.values.toList(),
    });
    if (utf8.encode(raw).length > 512 * 1024 ||
        !await _prefs!.setString(_key, raw)) {
      throw StateError('待发送内容未保存，请重试');
    }
    _stateDirty = false;
  }

  Future<void> _enqueue(
    Map<String, dynamic> command, {
    Map<String, dynamic>? optimistic,
    bool Function()? stillAllowed,
  }) async {
    await initialize();
    await _local(() async {
      if (writesBlocked?.call() == true) {
        throw StateError('正在准备安装更新，请稍后重试');
      }
      if (!canWrite) throw StateError('请先登录');
      if (stillAllowed?.call() == false) throw StateError('操作已取消');
      final old = _commands.where((c) => c['id'] == command['id']).firstOrNull;
      if (old != null) {
        if (jsonEncode(old) != jsonEncode(command)) {
          throw StateError('请先重试原内容');
        }
        return;
      }
      if (stillAllowed != null && command['action'] == 'publish') {
        final id = command['id'] as String;
        if (_withdrawn.contains(id)) throw StateError('原评论已撤回');
        if (_rows.containsKey(id)) return;
      }
      _commands.add(command);
      if (optimistic != null) {
        _optimistic[optimistic['id'] as String] = optimistic;
      }
      try {
        await _save();
      } catch (_) {
        _commands.remove(command);
        if (optimistic != null) _optimistic.remove(optimistic['id']);
        rethrow;
      }
      _games.add(command['game_slug'] as String);
      _notify();
    });
  }

  Future<String> publish({
    required String game,
    required String text,
    List<CommentMention> mentions = const [],
    int? rating,
    String? parent,
    List<CommentMedia> media = const [],
    bool isSpoiler = false,
    String? operationId,
    bool Function()? stillAllowed,
    bool optimisticRow = true,
    String? draftParent,
  }) async {
    final id = operationId ?? newId();
    if (!CommentOperation.gamePattern.hasMatch(game) ||
        !CommentOperation.idPattern.hasMatch(id) ||
        !validContent(text: text, mediaCount: media.length) ||
        (rating != null && (rating < 1 || rating > 10)) ||
        (parent != null && rating != null)) {
      throw StateError('评论内容无效');
    }
    final root = parent == null ? null : projection.comments[parent];
    final parentAuthor = root == null || root.root == null ? null : root.author;
    await _enqueue(
      {
        'id': id,
        'action': 'publish',
        'game_slug': game,
        'comment_id': id,
        'body': text.trim(),
        if (mentions.isNotEmpty)
          'mentions': [for (final m in mentions) m.toJson()],
        'rating': rating,
        'parent_id': parent,
        if (media.isNotEmpty) 'media_ids': [for (final item in media) item.id],
        if (isSpoiler) 'is_spoiler': true,
      },
      stillAllowed: stillAllowed,
      optimistic: {
        if (!optimisticRow) ...{
          'hidden': true,
          'draft_parent': draftParent ?? parent,
        },
        'id': id,
        'author_id': uid,
        'game_slug': game,
        'author': displayName(),
        'text': text.trim(),
        if (mentions.isNotEmpty)
          'mentions': [for (final m in mentions) m.toJson()],
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'parent_id': parent,
        'root_id': root == null ? null : root.root ?? root.id,
        'parent_author': parentAuthor,
        'rating': rating,
        'is_spoiler': isSpoiler,
        'media': [for (final item in media) item.toJson()],
        'deleted': false,
        'likes': 0,
        'my_vote': 0,
        'liked_by_me': false,
      },
    );
    return id;
  }

  Future<void> edit({
    required GameComment comment,
    required String text,
    List<CommentMention> mentions = const [],
    bool? isSpoiler,
    String? operationId,
  }) async {
    if (comment.operation.uid != uid) throw StateError('只能编辑自己的评论');
    if (comment.deleted) throw StateError('已删除的评论无法编辑');
    final trimmed = text.trim();
    if (!validContent(
      text: trimmed,
      mediaCount: comment.operation.media.length,
    )) {
      throw StateError('评论内容无效');
    }
    final nextSpoiler = isSpoiler ?? comment.operation.isSpoiler;
    final commandId = operationId ?? const Uuid().v4();
    final previousEdit = _optimisticEdits[comment.id];
    _optimisticEdits[comment.id] = (
      text: trimmed,
      mentions: mentions,
      isSpoiler: nextSpoiler,
      editedAt: DateTime.now().toUtc(),
    );
    _notify();
    try {
      await _enqueue({
        'id': commandId,
        'action': 'edit',
        'game_slug': comment.operation.game,
        'comment_id': comment.id,
        'body': trimmed,
        if (mentions.isNotEmpty)
          'mentions': [for (final m in mentions) m.toJson()],
        'is_spoiler': nextSpoiler,
      });
      await synchronize();
      if (issues.any((issue) => issue.id == commandId)) {
        if (previousEdit == null) {
          _optimisticEdits.remove(comment.id);
        } else {
          _optimisticEdits[comment.id] = previousEdit;
        }
        _notify();
      } else if (!_commands.any((c) => c['id'] == commandId)) {
        _optimisticEdits.remove(comment.id);
        _notify();
      }
    } catch (_) {
      if (previousEdit == null) {
        _optimisticEdits.remove(comment.id);
      } else {
        _optimisticEdits[comment.id] = previousEdit;
      }
      _notify();
      rethrow;
    }
  }

  static bool validText(String text) =>
      text.trim().isNotEmpty && !text.contains('\u0000') && text.length <= 1000;

  static bool validContent({required String text, int mediaCount = 0}) =>
      !text.contains('\u0000') &&
      text.length <= 1000 &&
      mediaCount >= 0 &&
      mediaCount <= CommunityMediaService.maxPhotosPerMessage &&
      (text.trim().isNotEmpty || mediaCount > 0);

  Future<void> delete(
    GameComment comment, {
    String? operationId,
    bool Function()? stillAllowed,
    bool waitForSync = true,
  }) async {
    if (comment.operation.uid != uid) throw StateError('只能删除自己的评论');
    await _enqueue({
      'id': operationId ?? const Uuid().v4(),
      'action': 'delete',
      'game_slug': comment.operation.game,
      'comment_id': comment.id,
    }, stillAllowed: stillAllowed);
    if (waitForSync) await synchronize();
  }

  Future<void> vote(
    GameComment comment,
    CommentVote desired, {
    bool optimistic = true,
  }) async {
    if (voteInFlight(comment.id)) return;
    final previous = _votes[comment.id];
    if (optimistic) {
      _votes[comment.id] = desired;
      _notify();
    }
    try {
      await _enqueue({
        'id': const Uuid().v4(),
        'action': 'vote',
        'game_slug': comment.operation.game,
        'comment_id': comment.id,
        'vote': desired.value,
      });
      await synchronize();
    } catch (_) {
      if (optimistic) {
        if (previous == null) {
          _votes.remove(comment.id);
        } else {
          _votes[comment.id] = previous;
        }
        _notify();
      }
      rethrow;
    } finally {
      if (optimistic && !votePending(comment.id)) {
        _votes.remove(comment.id);
      }
      _notify();
    }
  }

  Future<void> toggleLike(GameComment comment) {
    final current = _votes[comment.id] ?? comment.myVote;
    return vote(
      comment,
      current == CommentVote.like ? CommentVote.none : CommentVote.like,
    );
  }

  Future<void> toggleDislike(GameComment comment) {
    final current = _votes[comment.id] ?? comment.myVote;
    return vote(
      comment,
      current == CommentVote.dislike ? CommentVote.none : CommentVote.dislike,
    );
  }

  Future<void> synchronize() {
    _requestedGames.addAll(_games);
    return _startSync();
  }

  Future<void> _startSync() {
    if (_disposed) return Future.value();
    return _sync ??=
        (() async {
          for (var pass = 0; pass < 8; pass++) {
            final games = Set<String>.of(_requestedGames);
            _requestedGames.clear();
            await _synchronize(games);
            // Upload work can outlive this page's snapshot demand.
            if (!_disposed &&
                isActive() &&
                error == null &&
                _nextCommand() != null) {
              _requestedGames.addAll(
                _commands.map((c) => c['game_slug'] as String),
              );
            }
            if (error != null ||
                _disposed ||
                !isActive() ||
                _requestedGames.isEmpty) {
              break;
            }
          }
        })().whenComplete(() {
          _sync = null;
          if (!_disposed &&
              isActive() &&
              error == null &&
              _requestedGames.isNotEmpty) {
            _retry = Timer(
              const Duration(milliseconds: 250),
              () => unawaited(_startSync()),
            );
          }
        });
  }

  Future<void> _synchronize(Set<String> games) async {
    loading = true;
    error = null;
    _retry?.cancel();
    _notify();
    try {
      await initialize();
      _check();
      final touchedRoots = <(String, String)>{};
      for (var n = 0; n < 100 && _commands.isNotEmpty; n++) {
        final command = _nextCommand();
        if (command == null) break;
        late final Map<String, dynamic> response;
        try {
          response = await client.request(
            '/v1/community/commands',
            token: await token!(),
            body: command,
          );
        } on AppClientFailure catch (failure) {
          _check();
          final code = _permanentCode(command, failure);
          if (code == null) rethrow;
          await _local(() async {
            _check();
            final id = command['id'] as String;
            _rejections[id] = code;
            try {
              await _save();
            } catch (_) {
              _rejections.remove(id);
              rethrow;
            }
          });
          continue;
        }
        _check();
        if (response['id'] != command['id'] ||
            response['status'] != 'applied') {
          throw StateError('Invalid acknowledgement');
        }
        final game = command['game_slug'] as String;
        final targetId = command['comment_id'] as String;
        final existingRoot =
            _rows[targetId]?['root_id'] as String? ??
            _optimistic[targetId]?['root_id'] as String?;
        if (existingRoot != null &&
            _replyThreads[existingRoot]?.expanded == true) {
          touchedRoots.add((game, existingRoot));
        }
        await _local(() async {
          _check();
          // A sheet may have closed before the acknowledgement arrived.
          // Only remove the exact draft this publish was created from.
          final local = _optimistic[targetId];
          if (command['action'] == 'publish' && local?['hidden'] == true) {
            final key = _draft(game, local!['draft_parent'] as String?);
            final raw = _pendingDrafts.containsKey(key)
                ? _pendingDrafts[key]
                : _prefs!.getString(key);
            if (raw != null &&
                _matchesDraft(
                  jsonDecode(raw) as Map,
                  command,
                  local['draft_parent'] as String?,
                )) {
              _pendingDrafts[key] = null;
              await _saveDraftValue(key, null);
            }
          }
          final index = _commands.indexOf(command);
          _commands.removeAt(index);
          try {
            await _save();
          } catch (_) {
            _commands.insert(index, command);
            rethrow;
          }
        });
      }

      for (final game in games) {
        final query = queryFor(game);
        final oldOrder = _rootOrder[game];
        final previousLength = oldOrder?.length ?? 0;
        final count = previousLength + (_expandWindow.remove(game) ? 20 : 0);
        final response = await _refreshRoots(game, query, count);
        if (query != queryFor(game)) continue;
        if ((oldOrder?.length ?? 0) != previousLength) {
          _requestedGames.add(game);
          continue;
        }
        final incoming = (response['comments'] as List)
            .cast<Map<String, dynamic>>();
        final next = <String, Map<String, dynamic>>{};
        final order = <String>[];
        for (final r in incoming) {
          final id = r['id'] as String;
          next[id] = r;
          if (r['root_id'] == null) order.add(id);
          final previews = r['preview_replies'];
          if (previews is List) {
            for (final reply in previews.whereType<Map<String, dynamic>>()) {
              next[reply['id'] as String] = reply;
            }
          }
        }
        _rows.removeWhere((_, r) => r['game_slug'] == game);
        _rows.addAll(next);
        _projection = null;
        _rootOrder[game] = order;
        _nextCursors[game] = response['next_cursor'] as String?;
        final isV2 = response['total_count'] is num;
        _serverSupportsV2[game] = isV2;
        if (isV2) {
          _totalCounts[game] = (response['total_count'] as num).toInt();
        } else {
          _totalCounts.remove(game);
        }
        if (response.containsKey('my_root_comment_id')) {
          _myRootCommentIds[game] = response['my_root_comment_id'] as String?;
        } else if (query.filter == CommentFilter.all &&
            !query.hasRatingBucket) {
          final own = incoming
              .where(
                (r) =>
                    r['root_id'] == null &&
                    r['deleted'] != true &&
                    r['author_id'] == uid,
              )
              .firstOrNull;
          _myRootCommentIds[game] = own?['id'] as String?;
        }
        if (response['ratings'] is Map<String, dynamic>) {
          _ratings[game] = CommentRatingSummary.fromJson(
            response['ratings'] as Map<String, dynamic>,
          );
        } else {
          _ratings.remove(game);
        }
        onPublicRows?.call(game);
        _optimistic.removeWhere(
          (id, r) => r['game_slug'] == game && !pendingIds.contains(id),
        );
        // Gently refresh already-expanded reply threads for this game.
        for (final entry in _replyThreads.entries.toList()) {
          if (entry.value.expanded && _rows[entry.key]?['game_slug'] == game) {
            touchedRoots.add((game, entry.key));
          }
        }
      }

      for (final (game, rootId) in touchedRoots) {
        if (_disposed || !isActive()) break;
        if (replyThreadFor(rootId).expanded) await loadReplies(game, rootId);
      }

      await _local(_save);
      _games.removeWhere(
        (game) =>
            !_watchCounts.containsKey(game) &&
            !_commands.any((command) => command['game_slug'] == game),
      );
      _attempts = 0;
    } catch (failure) {
      if (!_disposed && isActive()) {
        final authentication =
            failure is AppClientFailure &&
                (failure.status == 401 || failure.status == 403) ||
            failure is IdentityFailure &&
                const {
                  IdentityFailureCode.sessionRejected,
                  IdentityFailureCode.invalidCredentials,
                  IdentityFailureCode.accountDenied,
                  IdentityFailureCode.otpRequired,
                  IdentityFailureCode.invalidOtp,
                  IdentityFailureCode.passwordChangeRequired,
                }.contains(failure.code);
        error = authentication
            ? '评论身份或权限验证未完成，请重新登录后重试'
            : pending
            ? '发送未完成，本机内容已保留，请重试'
            : '评论刷新未完成，请重试';
        final retryable = switch (failure) {
          AppClientFailure(:final status) =>
            status == null || status == 408 || status == 429 || status >= 500,
          IdentityFailure(:final code) => const {
            IdentityFailureCode.network,
            IdentityFailureCode.timeout,
            IdentityFailureCode.rateLimited,
            IdentityFailureCode.providerUnavailable,
          }.contains(code),
          _ => true,
        };
        if (retryable && _nextCommand() != null && _attempts < 4) {
          _retry = Timer(
            Duration(seconds: 2 << _attempts++),
            () => unawaited(synchronize()),
          );
        }
      }
    } finally {
      loading = false;
      _notify();
    }
  }

  /// Explicit user action: retain a publish as an editable draft before removing
  /// its rejected command. Dependants remain visible and require their own action.
  Future<void> withdrawRejected(String id, {bool asRoot = false}) async {
    await initialize();
    await _local(() async {
      _check();
      if (!canWrite || loading) throw StateError('请等待同步结束后重试');
      if (!_blockedCodes().containsKey(id)) throw StateError('这条内容不需要处理');
      final command = _commands.firstWhere((c) => c['id'] == id);
      if (command['action'] == 'publish') {
        final key = _draft(
          command['game_slug'] as String,
          command['parent_id'] as String?,
        );
        final current = _pendingDrafts.containsKey(key)
            ? _pendingDrafts[key]
            : _prefs!.getString(key);
        final draft = current == null ? null : jsonDecode(current) as Map;
        if (draft != null &&
            draft['id'] != id &&
            draft['withdraws'] != id &&
            ((draft['text'] as String? ?? '').isNotEmpty ||
                draft['rating'] != null ||
                (draft['media'] as List? ?? const []).isNotEmpty)) {
          throw StateError('已有其他草稿，请先保存或处理后再修改这条内容');
        }
        final retainedMedia = _optimisticMediaFor(
          command['comment_id'] as String,
        );
        final value = jsonEncode({
          'id': newId(),
          'text': command['body'],
          'mentions': command['mentions'],
          'rating': command['rating'],
          'media': [for (final item in retainedMedia) item.toJson()],
          'isSpoiler': command['is_spoiler'] == true,
          'enqueued': false,
          'asRoot': asRoot,
          'recovered': true,
          'withdraws': id,
        });
        _pendingDrafts[key] = value;
        await _saveDraftValue(key, value);
      }
      final oldCodes = Map<String, String>.of(_rejections);
      final index = _commands.indexOf(command);
      final affected = <Object?>{command['comment_id']};
      final dependants = <String>{};
      var changed = true;
      while (changed) {
        changed = false;
        for (var n = 0; n < _commands.length; n++) {
          final next = _commands[n], nextId = next['id'] as String;
          if (nextId == id || dependants.contains(nextId)) continue;
          if (affected.contains(next['parent_id']) ||
              (n > index && affected.contains(next['comment_id']))) {
            dependants.add(nextId);
            if (next['action'] == 'publish') affected.add(next['comment_id']);
            changed = true;
          }
        }
      }
      for (final dependant in dependants) {
        _rejections.putIfAbsent(dependant, () => 'comment_dependency_changed');
      }
      _commands.removeAt(index);
      _rejections.remove(id);
      final optimistic = command['action'] == 'publish'
          ? _optimistic.remove(command['comment_id'])
          : null;
      try {
        await _save();
      } catch (_) {
        _commands.insert(index, command);
        _rejections
          ..clear()
          ..addAll(oldCodes);
        if (optimistic != null) {
          _optimistic[command['comment_id'] as String] = optimistic;
        }
        rethrow;
      }
      _withdrawn.add(id);
      _notify();
    });
  }

  bool _matchesDraft(Map draft, Map<String, dynamic> command, String? parent) =>
      draft['id'] == command['id'] &&
      draft['attempted'] == true &&
      draft['text']?.toString().trim() == command['body'] &&
      draft['rating'] == command['rating'] &&
      (draft['asRoot'] == true ? null : parent) == command['parent_id'] &&
      (draft['isSpoiler'] == true) == (command['is_spoiler'] == true) &&
      listEquals([
        for (final item in draft['media'] as List? ?? const []) item['id'],
      ], command['media_ids'] as List? ?? const []);

  // Only hand a standalone manual retry back to its matching durable draft.
  Future<void> deferPublish(String id, String game, String? parent) async {
    await initialize();
    await _local(() async {
      _check();
      if (loading || _blockedCodes().containsKey(id)) return;
      final index = _commands.indexWhere(
        (c) =>
            c['id'] == id && c['action'] == 'publish' && c['game_slug'] == game,
      );
      if (index < 0 ||
          _commands.any(
            (c) =>
                c['parent_id'] == id ||
                (c['comment_id'] == id && c['id'] != id),
          )) {
        return;
      }
      final key = _draft(game, parent);
      if (_pendingDrafts.containsKey(key)) return;
      final raw = _prefs!.getString(key);
      if (raw == null) return;
      final draft = jsonDecode(raw) as Map;
      final command = _commands[index];
      if (!_matchesDraft(draft, command, parent)) return;
      _commands.removeAt(index);
      final optimistic = _optimistic.remove(id);
      try {
        await _save();
      } catch (_) {
        _commands.insert(index, command);
        if (optimistic != null) _optimistic[id] = optimistic;
        rethrow;
      }
      if (_commands.isEmpty) {
        _retry?.cancel();
        _attempts = 0;
        error = null;
      }
      _notify();
    });
  }

  String _draft(String game, String? parent) =>
      '$_key.draft.$game.${parent ?? 'root'}';

  Future<Map<String, dynamic>?> readDraft(String game, String? parent) async {
    await initialize();
    _check();
    final key = _draft(game, parent);
    final value = _pendingDrafts.containsKey(key)
        ? _pendingDrafts[key]
        : _prefs!.getString(key);
    return value == null ? null : jsonDecode(value) as Map<String, dynamic>;
  }

  Future<void> saveDraft(
    String game,
    String? parent,
    Map<String, Object?>? draft,
  ) async {
    await initialize();
    _check();
    if (writesBlocked?.call() == true) throw StateError('正在准备安装更新，请稍后重试');
    final key = _draft(game, parent);
    final value = draft == null ? null : jsonEncode(draft);
    _pendingDrafts[key] = value;
    await _local(() => _saveDraftValue(key, value));
  }

  Future<void> _saveDraftValue(String key, String? value) async {
    final saved = value == null
        ? await _prefs!.remove(key)
        : await _prefs!.setString(key, value);
    if (!saved) throw StateError('草稿未保存，请重试');
    if (_pendingDrafts.containsKey(key) && _pendingDrafts[key] == value) {
      _pendingDrafts.remove(key);
    }
  }

  /// Local durability only: retry accepted content even after sign-out has
  /// invalidated network permissions. A real storage failure still blocks.
  Future<void> drain() {
    if (_writes == null && !_stateDirty && _pendingDrafts.isEmpty) {
      return Future<void>.value();
    }
    return _local(() async {
      if (_stateDirty) await _save();
      for (final entry in _pendingDrafts.entries.toList()) {
        await _saveDraftValue(entry.key, entry.value);
      }
    }).timeout(const Duration(seconds: 15));
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _retry?.cancel();
    media.dispose();
    super.dispose();
  }
}
