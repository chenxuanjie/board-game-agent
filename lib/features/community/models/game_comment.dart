// Domain models and projections for board-game comments v2.

enum CommentVote {
  none(0),
  like(1),
  dislike(-1);

  const CommentVote(this.value);
  final int value;

  static CommentVote fromValue(Object? raw, {bool legacyLiked = false}) {
    if (raw is int) {
      return switch (raw) {
        1 => CommentVote.like,
        -1 => CommentVote.dislike,
        _ => CommentVote.none,
      };
    }
    return legacyLiked ? CommentVote.like : CommentVote.none;
  }
}

enum CommentSort {
  hot('hot'),
  latest('latest');

  const CommentSort(this.apiValue);
  final String apiValue;
}

enum CommentFilter {
  all('all'),
  photos('photos'),
  high('high'),
  low('low');

  const CommentFilter(this.apiValue);
  final String apiValue;
}

final class CommentQuery {
  const CommentQuery({
    this.sort = CommentSort.hot,
    this.filter = CommentFilter.all,
    this.ratingMin,
    this.ratingMax,
  });

  final CommentSort sort;
  final CommentFilter filter;
  final int? ratingMin;
  final int? ratingMax;

  bool get hasRatingBucket => ratingMin != null || ratingMax != null;

  CommentQuery copyWith({
    CommentSort? sort,
    CommentFilter? filter,
    int? ratingMin,
    int? ratingMax,
    bool clearRatingBucket = false,
  }) => CommentQuery(
    sort: sort ?? this.sort,
    filter: filter ?? this.filter,
    ratingMin: clearRatingBucket ? null : (ratingMin ?? this.ratingMin),
    ratingMax: clearRatingBucket ? null : (ratingMax ?? this.ratingMax),
  );

  String toQueryString({int limit = 20, String? cursor}) {
    final params = <String, String>{
      'sort': sort.apiValue,
      'filter': filter.apiValue,
      'limit': '$limit',
      if (ratingMin != null) 'rating_min': '$ratingMin',
      if (ratingMax != null) 'rating_max': '$ratingMax',
      'cursor': ?cursor,
    };
    return Uri(queryParameters: params).query;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CommentQuery &&
          sort == other.sort &&
          filter == other.filter &&
          ratingMin == other.ratingMin &&
          ratingMax == other.ratingMax;

  @override
  int get hashCode => Object.hash(sort, filter, ratingMin, ratingMax);
}

final class CommentMedia {
  const CommentMedia({
    required this.id,
    required this.width,
    required this.height,
    required this.thumbUrl,
    required this.fullUrl,
    this.mimeType = 'image/webp',
  });

  final String id;
  final int width;
  final int height;
  final String mimeType;
  final String thumbUrl;
  final String fullUrl;

  static final idPattern = RegExp(r'^m[0-9a-f]{32}$');

  factory CommentMedia.fromJson(Map<String, dynamic> r) => CommentMedia(
    id: r['id'] as String,
    width: (r['width'] as num?)?.toInt() ?? 1,
    height: (r['height'] as num?)?.toInt() ?? 1,
    mimeType: r['mime_type'] as String? ?? 'image/webp',
    thumbUrl: r['thumb_url'] as String,
    fullUrl: r['full_url'] as String,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'width': width,
    'height': height,
    'mime_type': mimeType,
    'thumb_url': thumbUrl,
    'full_url': fullUrl,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CommentMedia &&
          id == other.id &&
          width == other.width &&
          height == other.height &&
          mimeType == other.mimeType &&
          thumbUrl == other.thumbUrl &&
          fullUrl == other.fullUrl;

  @override
  int get hashCode =>
      Object.hash(id, width, height, mimeType, thumbUrl, fullUrl);
}

final class CommentRatingSummary {
  const CommentRatingSummary({
    required this.count,
    required this.average,
    required this.distribution,
  });

  static const empty = CommentRatingSummary(
    count: 0,
    average: null,
    distribution: {1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0, 7: 0, 8: 0, 9: 0, 10: 0},
  );

  final int count;
  final double? average;
  final Map<int, int> distribution;

  int bucketCount(int minScore, int maxScore) {
    var total = 0;
    for (var score = minScore; score <= maxScore; score++) {
      total += distribution[score] ?? 0;
    }
    return total;
  }

  factory CommentRatingSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    final rawDist = json['distribution'] as Map? ?? const {};
    final dist = <int, int>{
      for (var i = 1; i <= 10; i++)
        i:
            (rawDist['$i'] as num?)?.toInt() ??
            (rawDist[i] as num?)?.toInt() ??
            0,
    };
    return CommentRatingSummary(
      count: (json['count'] as num?)?.toInt() ?? 0,
      average: (json['average'] as num?)?.toDouble(),
      distribution: Map.unmodifiable(dist),
    );
  }
}

/// A retained local command that needs explicit user intervention.
final class CommentCommandIssue {
  const CommentCommandIssue({
    required this.id,
    required this.commentId,
    required this.game,
    required this.action,
    required this.text,
    required this.code,
    this.parent,
    this.media = const [],
    this.isSpoiler = false,
  });
  final String id, commentId, game, action, text, code;
  final String? parent;
  final List<CommentMedia> media;
  final bool isSpoiler;
  String get message => switch (code) {
    'comment_parent_unavailable' => '原评论已不可回复，内容已保留',
    'comment_mention_invalid' => '桌友已改名或无法提及，内容已保留，请重新选择桌友',
    'comment_rejected' => '评论未获接受，内容已保留',
    'comment_deleted' || 'comment_unavailable' => '评论已不可用，操作未执行',
    'comment_not_owned' => '无法修改或删除这条评论',
    'comment_rating_locked' => '评分发布后已锁定，无法修改',
    'comment_media_locked' => '编辑评论时不允许更改原配图',
    'comment_media_unavailable' => '配图已失效或不属于当前账号，请重新上传',
    'comment_rating_not_allowed' => '回复评论不允许附带评分',
    'comment_edit_invalid' => '编辑请求参数无效',
    _ => '关联的待发送操作未完成，请处理后再发',
  };
}

/// Public comment DTO. The server establishes authorship using app pseudonyms.
/// Offsets count Unicode code points in the trimmed body (also Python's indexing).
final class CommentMention {
  const CommentMention(this.authorId, this.nickname, this.start);
  final String authorId, nickname;
  final int start;
  String get token => '@$nickname';
  int get end => start + token.runes.length;
  CommentMention shift(int delta) =>
      CommentMention(authorId, nickname, start + delta);
  Map<String, dynamic> toJson() => {
    'author_id': authorId,
    'nickname': nickname,
    'start': start,
  };
  static List<CommentMention> parse(Object? raw) => [
    for (final m in raw is List ? raw : const [])
      if (m is Map &&
          m['author_id'] is String &&
          m['nickname'] is String &&
          m['start'] is int)
        CommentMention(
          m['author_id'] as String,
          m['nickname'] as String,
          m['start'] as int,
        ),
  ];
}

final class CommentOperation {
  const CommentOperation({
    required this.id,
    required this.uid,
    required this.game,
    required this.at,
    this.author = '',
    this.text = '',
    this.mentions = const [],
    this.root,
    this.replyTo,
    this.rating,
    this.editedAt,
    this.isSpoiler = false,
    this.pinnedAt,
    this.media = const [],
    this.parentAuthor,
  });
  final String id, uid, game, author, text;
  final List<CommentMention> mentions;
  final DateTime at;
  final String? root, replyTo, parentAuthor;
  final int? rating;
  final DateTime? editedAt, pinnedAt;
  final bool isSpoiler;
  final List<CommentMedia> media;

  bool get isEdited => editedAt != null;
  bool get isPinned => pinnedAt != null;

  static final idPattern = RegExp(r'^c[0-9a-f]{32}$');
  static final gamePattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,127}$');

  factory CommentOperation.fromJson(Map<String, dynamic> r) => CommentOperation(
    id: r['id'] as String,
    uid: r['author_id'] as String,
    game: r['game_slug'] as String,
    at: DateTime.parse(r['created_at'] as String),
    author: r['author'] as String? ?? '',
    text: r['text'] as String? ?? '',
    mentions: CommentMention.parse(r['mentions']),
    root: r['root_id'] as String?,
    replyTo: r['parent_id'] as String?,
    rating: (r['rating'] as num?)?.toInt(),
    editedAt: r['edited_at'] is String
        ? DateTime.parse(r['edited_at'] as String)
        : null,
    isSpoiler: r['is_spoiler'] == true,
    pinnedAt: r['pinned_at'] is String
        ? DateTime.parse(r['pinned_at'] as String)
        : null,
    media: [
      for (final item in (r['media'] as List? ?? const []))
        if (item is Map<String, dynamic>) CommentMedia.fromJson(item),
    ],
    parentAuthor: r['parent_author'] as String?,
  );
}

final class GameComment {
  const GameComment({
    required this.operation,
    required this.deleted,
    required this.likes,
    required this.likedByMe,
    required this.pending,
    this.myVote = CommentVote.none,
    this.replyCount = 0,
    this.previewReplies = const [],
  });
  final CommentOperation operation;
  final bool deleted, likedByMe, pending;
  final int likes;
  final CommentVote myVote;
  final int replyCount;
  final List<GameComment> previewReplies;
  String get id => operation.id;
  bool get dislikedByMe => myVote == CommentVote.dislike;

  GameComment copyWith({
    CommentOperation? operation,
    bool? deleted,
    int? likes,
    bool? likedByMe,
    bool? pending,
    CommentVote? myVote,
    int? replyCount,
    List<GameComment>? previewReplies,
  }) => GameComment(
    operation: operation ?? this.operation,
    deleted: deleted ?? this.deleted,
    likes: likes ?? this.likes,
    likedByMe: likedByMe ?? this.likedByMe,
    pending: pending ?? this.pending,
    myVote: myVote ?? this.myVote,
    replyCount: replyCount ?? this.replyCount,
    previewReplies: previewReplies ?? this.previewReplies,
  );
}

final class ReplyThreadState {
  const ReplyThreadState({
    required this.rootId,
    this.replies = const [],
    this.totalCount = 0,
    this.nextCursor,
    this.expanded = false,
    this.loading = false,
    this.error,
  });

  final String rootId;
  final List<GameComment> replies;
  final int totalCount;
  final String? nextCursor;
  final bool expanded;
  final bool loading;
  final String? error;

  bool get hasMore => nextCursor != null;
}

final class CommentProjection {
  CommentProjection(Iterable<Map<String, dynamic>> rows) {
    void ingest(Map<String, dynamic> row) {
      final operation = CommentOperation.fromJson(row);
      comments[operation.id] = operation;
      _rows[operation.id] = row;
      if (row['deleted'] == true) {
        deleted.add(operation.id);
      } else {
        deleted.remove(operation.id);
      }
      final previews = row['preview_replies'];
      if (previews is List) {
        for (final reply in previews.whereType<Map<String, dynamic>>()) {
          if (!comments.containsKey(reply['id'])) {
            ingest(reply);
          }
        }
      }
    }

    for (final row in rows) {
      ingest(row);
    }
  }
  final Map<String, CommentOperation> comments = {};
  final Map<String, Map<String, dynamic>> _rows = {};
  final Set<String> deleted = {};

  CommentVote voteFor(String commentId) {
    final row = _rows[commentId];
    if (row == null) return CommentVote.none;
    return CommentVote.fromValue(
      row['my_vote'],
      legacyLiked: row['liked_by_me'] == true,
    );
  }

  GameComment _build(
    CommentOperation op,
    Set<String> pending, {
    bool includePreviews = true,
  }) {
    final row = _rows[op.id]!;
    final vote = CommentVote.fromValue(
      row['my_vote'],
      legacyLiked: row['liked_by_me'] == true,
    );
    final previews = <GameComment>[];
    if (includePreviews && row['preview_replies'] is List) {
      for (final raw
          in (row['preview_replies'] as List)
              .whereType<Map<String, dynamic>>()) {
        final replyOp = CommentOperation.fromJson(raw);
        final replyVote = CommentVote.fromValue(
          raw['my_vote'],
          legacyLiked: raw['liked_by_me'] == true,
        );
        previews.add(
          GameComment(
            operation: replyOp,
            deleted: raw['deleted'] == true,
            likes: (raw['likes'] as num?)?.toInt() ?? 0,
            likedByMe: replyVote == CommentVote.like,
            myVote: replyVote,
            pending: pending.contains(replyOp.id),
          ),
        );
      }
    }
    return GameComment(
      operation: op,
      deleted: deleted.contains(op.id),
      likes: (row['likes'] as num?)?.toInt() ?? 0,
      likedByMe: vote == CommentVote.like,
      myVote: vote,
      pending: pending.contains(op.id),
      replyCount: (row['reply_count'] as num?)?.toInt() ?? previews.length,
      previewReplies: previews,
    );
  }

  late final _byGame = _indexGames();
  Map<String, List<CommentOperation>> _indexGames() {
    final result = <String, List<CommentOperation>>{};
    for (final op in comments.values) {
      (result[op.game] ??= []).add(op);
    }
    return result;
  }

  late final _replies = _indexReplies();

  Map<(String, String), List<CommentOperation>> _indexReplies() {
    final result = <(String, String), List<CommentOperation>>{};
    for (final op in comments.values) {
      if (op.root case final root?) {
        (result[(op.game, root)] ??= []).add(op);
      }
    }
    return result;
  }

  Iterable<GameComment> replies(
    String game,
    String root,
    Set<String> pending,
  ) => (_replies[(game, root)] ?? const <CommentOperation>[]).map(
    (op) => _build(op, pending),
  );

  List<GameComment> forGame(
    String slug,
    Set<String> pending, {
    bool latest = false,
    bool sort = true,
  }) {
    final list = [
      for (final op in _byGame[slug] ?? const <CommentOperation>[])
        _build(op, pending),
    ];
    final referenced = <String>{
      for (final item in list)
        if (!item.deleted) ...[?item.operation.root, ?item.operation.replyTo],
    };
    list.removeWhere(
      (c) => c.deleted && c.replyCount == 0 && !referenced.contains(c.id),
    );
    if (!sort) return list;
    list.sort((a, b) {
      final pinned = (b.operation.isPinned ? 1 : 0).compareTo(
        a.operation.isPinned ? 1 : 0,
      );
      if (pinned != 0) return pinned;
      final likes = latest ? 0 : b.likes.compareTo(a.likes);
      return likes != 0 ? likes : b.operation.at.compareTo(a.operation.at);
    });
    return list;
  }
}
