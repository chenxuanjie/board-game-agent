import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/community/models/game_comment.dart';
import '../../features/community/services/game_comments_service.dart';
import '../../features/community/state/game_comments_provider.dart';
import '../../features/identity/state/account_runtime.dart';
import 'account_screen.dart';
import 'app_failure_notice.dart';
import 'app_modals.dart';
import 'comments/comment_action_feedback.dart';
import 'comments/comment_card.dart';
import 'comments/comment_composer.dart';
import 'comments/comment_filter_bar.dart';
import 'comments/rating_summary_header.dart';
import 'community/community_emoji_font.dart';
import 'community/community_media_grid.dart';
import 'community/community_media_uploader.dart';

/// Both platforms share comment state and actions; only entry/composition vary.
class GameCommentsPanel extends ConsumerWidget {
  const GameCommentsPanel({
    super.key,
    required this.gameSlug,
    required this.gameTitle,
    this.preview = false,
    this.showMobileInlineTrigger = true,
    this.rootId,
    this.service,
    this.recentCommentId,
    this.imagePicker,
    this.thumbBuilder,
  });

  final String gameSlug, gameTitle;
  final bool preview;
  final bool showMobileInlineTrigger;
  final String? rootId;
  final GameCommentsService? service;
  final String? recentCommentId;
  final CommunityImagePicker? imagePicker;
  final CommunityThumbBuilder? thumbBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountStatusProvider)?.actions;
    if (service != null || account == null) {
      return _CommentBody(
        panel: this,
        source: service,
        key: ObjectKey(service),
      );
    }
    return Consumer(
      builder: (context, ref, _) {
        final source = ref.watch(commentsControllerProvider);
        final page = ref.watch(gameCommentsProvider(gameSlug));
        return ValueListenableBuilder(
          valueListenable: page,
          builder: (_, rows, _) => _CommentBody(
            key: ObjectKey(source),
            panel: this,
            source: source,
            publicRows: rows,
          ),
        );
      },
    );
  }
}

class _CommentBody extends ConsumerStatefulWidget {
  const _CommentBody({
    super.key,
    required this.panel,
    required this.source,
    this.publicRows,
  });

  final GameCommentsPanel panel;
  final GameCommentsService? source;
  final List<GameComment>? publicRows;

  @override
  ConsumerState<_CommentBody> createState() => _GameCommentsPanelState();
}

class _GameCommentsPanelState extends ConsumerState<_CommentBody> {
  GameCommentsService? get _service => widget.source;
  bool _refreshRequested = false;
  bool _queryRefreshing = false;
  String? _freshId;
  String? _replyingRootId;
  GameComment? _replyTarget;
  final Map<String, CommentVote> _votingButtons = {};
  final Set<String> _deletingIds = {};
  final Map<String, String> _voteErrors = {};
  int _actionEpoch = 0;
  ScrollPosition? _scrollPosition;

  @override
  void initState() {
    super.initState();
    _service?.addListener(_changed);
    _subscribe();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Scrollable.maybeOf(context)?.position;
    if (!identical(_scrollPosition, next)) {
      _scrollPosition?.removeListener(_onScroll);
      _scrollPosition = next;
      _scrollPosition?.addListener(_onScroll);
    }
  }

  void _onScroll() {
    final pos = _scrollPosition;
    final service = _service;
    if (pos == null ||
        service == null ||
        !pos.hasPixels ||
        !pos.hasContentDimensions ||
        widget.panel.preview ||
        widget.panel.rootId != null) {
      return;
    }
    final game = widget.panel.gameSlug;
    if (pos.extentAfter < 180 &&
        service.hasMoreFor(game) &&
        !service.loadingMoreFor(game) &&
        !service.loading) {
      unawaited(service.loadMore(game));
    }
  }

  void _subscribe() {
    // Explicitly injected services run standalone, outside the app container.
    widget.panel.service?.watchGame(widget.panel.gameSlug);
    // Silently pre-warm Web emoji subset font while the user reads game info.
    unawaited(CommunityEmojiFontLoader.ensureLoaded());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final service = _service;
      if (service == null) return;
      if (widget.panel.rootId != null) {
        unawaited(
          service.loadReplies(widget.panel.gameSlug, widget.panel.rootId!),
        );
      } else {
        unawaited(service.synchronize());
      }
    });
  }

  @override
  void didUpdateWidget(covariant _CommentBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.panel;
    final next = widget.panel;
    if (old.gameSlug != next.gameSlug || old.rootId != next.rootId) {
      ++_actionEpoch;
      _votingButtons.clear();
      _deletingIds.clear();
      _voteErrors.clear();
      _refreshRequested = false;
      _queryRefreshing = false;
      _freshId = null;
      _replyingRootId = null;
      _replyTarget = null;
    }
    if (old.gameSlug != next.gameSlug) {
      old.service?.unwatchGame(old.gameSlug);
      _subscribe();
    }
    if (old.recentCommentId != next.recentCommentId) {
      _freshId = next.recentCommentId;
    }
  }

  void _changed() {
    final service = _service;
    if (service != null && !service.loading && service.error == null) {
      _voteErrors.removeWhere((id, _) => !service.votePending(id));
    }
    if (mounted) setState(() {});
  }

  Future<void> _refreshComments() async {
    final service = _service;
    if (service == null || service.loading) return;
    setState(() => _refreshRequested = true);
    try {
      if (widget.panel.rootId != null) {
        await service.loadReplies(widget.panel.gameSlug, widget.panel.rootId!);
      } else {
        await service.synchronize();
      }
    } finally {
      if (mounted && identical(service, _service)) {
        setState(() => _refreshRequested = false);
      }
    }
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_onScroll);
    _scrollPosition = null;
    _service?.removeListener(_changed);
    widget.panel.service?.unwatchGame(widget.panel.gameSlug);
    super.dispose();
  }

  Future<void> _work(Future<void> Function() work) async {
    try {
      await work();
    } catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failure is StateError ? failure.message.toString() : '操作未完成，请重试',
            ),
          ),
        );
      }
    }
  }

  bool _voteBusy(String id) =>
      _votingButtons.containsKey(id) || _service?.voteInFlight(id) == true;

  Future<void> _vote(GameComment comment, CommentVote desired) async {
    if (_voteBusy(comment.id)) return;
    final button = desired == CommentVote.none
        ? (comment.likedByMe ? CommentVote.like : CommentVote.dislike)
        : desired;
    final service = _service!;
    final epoch = _actionEpoch;
    setState(() {
      _votingButtons[comment.id] = button;
      _voteErrors.remove(comment.id);
    });
    try {
      await service.vote(comment, desired, optimistic: false);
      if (service.issues.any(
        (issue) =>
            (issue.action == 'vote' || issue.action == 'like') &&
            issue.commentId == comment.id,
      )) {
        return;
      }
      if (mounted &&
          identical(service, _service) &&
          epoch == _actionEpoch &&
          service.canWrite &&
          service.votePending(comment.id)) {
        final reason = service.error;
        _voteErrors[comment.id] =
            reason != null && ['登录', '权限', '目录', '数据'].any(reason.contains)
            ? reason
            : '操作未完成，请检查网络后重试';
        showAppFailureNotice(context, _voteErrors[comment.id]!);
      } else if (mounted &&
          epoch == _actionEpoch &&
          identical(service, _service) &&
          service.error != null) {
        _voteErrors[comment.id] = service.error!;
      }
    } catch (failure) {
      if (mounted &&
          epoch == _actionEpoch &&
          identical(service, _service) &&
          service.canWrite) {
        _voteErrors[comment.id] = failure is StateError
            ? failure.message.toString()
            : '操作失败，请检查网络后重试';
        showAppFailureNotice(context, _voteErrors[comment.id]!);
      }
    } finally {
      if (mounted && epoch == _actionEpoch && identical(service, _service)) {
        setState(() => _votingButtons.remove(comment.id));
      }
    }
  }

  Future<void> _editComment(
    GameComment comment,
    String text,
    bool isSpoiler,
    List<CommentMention> mentions,
  ) async {
    final service = _service;
    if (service == null || !service.canWrite) return;
    await service.edit(
      comment: comment,
      text: text,
      isSpoiler: isSpoiler,
      mentions: mentions,
    );
  }

  void _openAllComments([String? rootId]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GameCommentsPage(
          gameSlug: widget.panel.gameSlug,
          gameTitle: widget.panel.gameTitle,
          rootId: rootId,
          service: widget.panel.service,
          imagePicker: widget.panel.imagePicker,
          thumbBuilder: widget.panel.thumbBuilder,
        ),
      ),
    );
  }

  Future<void> _compose([
    GameComment? reply,
    bool openEmoji = false,
    bool pickPhoto = false,
  ]) async {
    final service = _service;
    if (service == null || !service.canWrite) return;
    await showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          14,
          16,
          MediaQuery.viewInsetsOf(context).bottom + 10,
        ),
        child: SingleChildScrollView(
          child: CommentComposer(
            key: ValueKey('${service.scope}|${reply?.id ?? 'root'}'),
            service: service,
            game: widget.panel.gameSlug,
            gameTitle: widget.panel.gameTitle,
            reply: reply,
            mobileSheet: true,
            initialOpenEmoji: openEmoji,
            initialPickPhoto: pickPhoto,
            imagePicker: widget.panel.imagePicker,
            onSent: (id) {
              if (mounted) setState(() => _freshId = id);
              Navigator.of(context).pop();
            },
          ),
        ),
      ),
    );
  }

  Future<void> _delete(GameComment comment) async {
    final service = _service;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除评论？'),
        content: Text(
          comment.operation.root == null
              ? '已有回复会保留骨架；评论正文、配图与评分将同时取消。'
              : '删除后这条回复将不再显示。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true &&
        mounted &&
        service != null &&
        identical(service, _service)) {
      final epoch = _actionEpoch;
      setState(() => _deletingIds.add(comment.id));
      try {
        await _work(() => service.delete(comment));
      } finally {
        if (mounted && epoch == _actionEpoch && identical(service, _service)) {
          setState(() => _deletingIds.remove(comment.id));
        }
      }
    }
  }

  Future<void> _handleIssue(
    CommentCommandIssue issue, {
    bool edit = false,
  }) async {
    final service = _service;
    if (service == null || !service.canWrite || service.loading) return;
    if (!edit) {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('取消发送？'),
          content: Text(
            issue.action == 'publish'
                ? '评论正文会保留为草稿，关联的待发送操作仍需分别处理。'
                : '取消这次待发送操作，关联的待发送操作仍需分别处理。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('取消发送'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || !identical(service, _service)) {
        return;
      }
    }
    await _work(() async {
      await service.withdrawRejected(
        issue.id,
        asRoot: edit && issue.parent != null,
      );
      if (!edit ||
          !mounted ||
          !identical(service, _service) ||
          !service.canWrite) {
        return;
      }
      final parent = issue.parent;
      final operation = parent == null
          ? null
          : service.projection.comments[parent] ??
                CommentOperation(
                  id: parent,
                  uid: '',
                  game: issue.game,
                  at: DateTime.now(),
                  author: '原评论',
                );
      await _compose(
        operation == null
            ? null
            : GameComment(
                operation: operation,
                deleted: false,
                likes: 0,
                likedByMe: false,
                pending: false,
              ),
      );
    });
  }

  Widget _issueCard(CommentCommandIssue issue, GameCommentsService service) {
    final palette = AppPalette.of(context);
    return Padding(
      key: ValueKey('comment-issue-${issue.id}'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: palette.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(issue.message, style: TextStyle(color: palette.warning)),
              if (issue.text.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(issue.text, maxLines: 3, overflow: TextOverflow.ellipsis),
              ],
              Wrap(
                spacing: 8,
                children: [
                  if (issue.text.isNotEmpty)
                    TextButton(
                      onPressed: () => _work(
                        () =>
                            Clipboard.setData(ClipboardData(text: issue.text)),
                      ),
                      child: const Text('复制'),
                    ),
                  if (issue.action == 'publish')
                    TextButton(
                      onPressed: service.canWrite && !service.loading
                          ? () => _handleIssue(issue, edit: true)
                          : null,
                      child: const Text('修改'),
                    ),
                  TextButton(
                    onPressed: service.canWrite && !service.loading
                        ? () => _handleIssue(issue)
                        : null,
                    child: const Text('取消发送'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _applyQuery(CommentQuery next) async {
    final service = _service;
    if (service == null) return;
    final epoch = _actionEpoch;
    _freshId = null;
    setState(() => _queryRefreshing = true);
    try {
      await service.setQuery(widget.panel.gameSlug, next);
    } finally {
      if (mounted && epoch == _actionEpoch && identical(service, _service)) {
        setState(() => _queryRefreshing = false);
      }
    }
  }

  void _selectRatingBucket(int minScore, int maxScore) {
    final service = _service;
    if (service == null) return;
    final current = service.queryFor(widget.panel.gameSlug);
    final same = current.ratingMin == minScore && current.ratingMax == maxScore;
    final next = same
        ? current.copyWith(clearRatingBucket: true)
        : current.copyWith(
            filter: CommentFilter.all,
            ratingMin: minScore,
            ratingMax: maxScore,
          );
    unawaited(_applyQuery(next));
  }

  void _clearRatingBucket() {
    final service = _service;
    if (service == null) return;
    final current = service.queryFor(widget.panel.gameSlug);
    if (!current.hasRatingBucket) return;
    unawaited(_applyQuery(current.copyWith(clearRatingBucket: true)));
  }

  String _time(DateTime date) {
    final elapsed = DateTime.now().toUtc().difference(date);
    if (elapsed.inMinutes < 1) return '刚刚';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} 分钟前';
    if (elapsed.inDays < 1) return '${elapsed.inHours} 小时前';
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStatusProvider);

    final palette = AppPalette.of(context);
    final service = _service;
    if (service == null) {
      final account = ref.read(accountStatusProvider)?.actions;
      final unavailable = account != null && !account.supportsSignIn;
      final webUnavailable = account?.usesWebAccount == true;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            const Text(
              '评论',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            Text(
              webUnavailable
                  ? '评论连接尚未就绪，请重试'
                  : unavailable
                  ? '请在 App 或桌面端登录后查看评论'
                  : account?.isSignedIn == true
                  ? '评论连接尚未就绪，请联网后重试'
                  : '登录后查看评论与桌友评分',
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.textSecondary),
            ),
            if (!unavailable)
              TextButton(
                onPressed: () {
                  if (account?.isSignedIn == true) {
                    unawaited(_work(() => account!.restore()));
                  } else {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AccountScreen(),
                      ),
                    );
                  }
                },
                child: Text(account?.isSignedIn == true ? '重试连接' : '登录'),
              ),
          ],
        ),
      );
    }

    final game = widget.panel.gameSlug;
    final query = service.queryFor(game);
    final ratings = service.ratingsFor(game);
    final issues = service.issues;
    final rejectedPublishes = {
      for (final issue in issues)
        if (issue.action == 'publish') issue.commentId,
    };

    final roots = service.feedComments(game);
    if (_freshId != null) {
      final fresh = roots.where((c) => c.id == _freshId).firstOrNull;
      if (fresh != null) {
        roots.remove(fresh);
        roots.insert(0, fresh);
      }
    }
    final liveRootCount = service.totalCountFor(game) > 0
        ? service.totalCountFor(game)
        : roots.where((c) => !c.deleted).length;

    final focusedRoot =
        widget.panel.rootId == null ||
            rejectedPublishes.contains(widget.panel.rootId)
        ? null
        : roots.where((c) => c.id == widget.panel.rootId).firstOrNull ??
              (() {
                final op = service.projection.comments[widget.panel.rootId];
                if (op == null) return null;
                return service.applyOptimistic(
                  GameComment(
                    operation: op,
                    deleted: service.projection.deleted.contains(op.id),
                    likes: 0,
                    likedByMe: false,
                    pending: service.pendingIds.contains(op.id),
                  ),
                );
              })();

    final mobile = MediaQuery.sizeOf(context).width < 560;
    final hasOwnRoot =
        widget.panel.rootId == null && service.hasOwnRootComment(game);
    final hasRootIssue = issues.any(
      (issue) =>
          issue.game == game &&
          issue.action == 'publish' &&
          issue.parent == null,
    );
    final showRootComposer = !hasOwnRoot || hasRootIssue;
    final visible = widget.panel.rootId == null ? roots : [?focusedRoot];
    final displayed = widget.panel.preview ? visible.take(3).toList() : visible;
    final showSkeleton =
        service.loading && (visible.isEmpty || _refreshRequested);

    final content = Column(
      key: const ValueKey('game-comments-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final issue in issues.where((issue) => issue.game == game))
          _issueCard(issue, service),
        if (service.error != null &&
            !service.pending &&
            !service.onlyVotesPending &&
            (_voteErrors.isEmpty || roots.any((c) => c.pending)))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(service.error!, style: TextStyle(color: palette.warning)),
                TextButton(
                  onPressed: service.loading ? null : service.synchronize,
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        if (widget.panel.rootId == null &&
            (ratings.count > 0 || query.hasRatingBucket)) ...[
          RatingSummaryHeader(
            ratings: ratings,
            selectedMin: query.ratingMin,
            selectedMax: query.ratingMax,
            onSelectBucket: widget.panel.preview ? null : _selectRatingBucket,
            onClearBucket: widget.panel.preview ? null : _clearRatingBucket,
          ),
          const SizedBox(height: 16),
        ],
        if (widget.panel.preview || widget.panel.rootId != null)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                widget.panel.rootId == null ? '评论 $liveRootCount' : '评论详情与回复',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              IconButton(
                tooltip: _refreshRequested ? '正在刷新评论' : '刷新评论',
                onPressed: service.loading ? null : _refreshComments,
                icon: CommentRotatingRefreshIcon(
                  loading: _refreshRequested,
                  size: 20,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        if (service.readOnly && !widget.panel.preview)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: palette.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Text(
                  '登录后即可给《${widget.panel.gameTitle}》打分、发图文评论、参与楼中楼讨论。',
                  style: TextStyle(fontSize: 13, color: palette.textSecondary),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.primary,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    minimumSize: const Size(84, 32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    elevation: 0,
                  ),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AccountScreen(),
                    ),
                  ),
                  child: const Text(
                    '登录后评论',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (!service.readOnly &&
            !mobile &&
            !widget.panel.preview &&
            widget.panel.rootId == null &&
            showRootComposer)
          CommentComposer(
            key: ValueKey('${service.scope}|$game|root'),
            service: service,
            game: game,
            gameTitle: widget.panel.gameTitle,
            imagePicker: widget.panel.imagePicker,
            onSent: (id) => setState(() => _freshId = id),
          ),
        if (!service.readOnly &&
            mobile &&
            !widget.panel.preview &&
            widget.panel.rootId == null &&
            widget.panel.showMobileInlineTrigger &&
            showRootComposer)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: _mobilePillTrigger(context, service),
          ),
        if (!widget.panel.preview && widget.panel.rootId == null) ...[
          CommentFilterBar(
            query: query,
            totalCount: liveRootCount,
            loading: _refreshRequested || _queryRefreshing,
            onQueryChanged: (next) => unawaited(_applyQuery(next)),
            onRefresh: _refreshComments,
          ),
          const SizedBox(height: 2),
        ] else
          const SizedBox(height: 6),
        if (palette.scheme == ColorSchemeOption.warmwoodStudy)
          AnimatedSwitcher(
            duration: AppMotion.duration(
              context,
              Duration(milliseconds: showSkeleton ? 150 : 300),
            ),
            reverseDuration: AppMotion.duration(
              context,
              Duration(milliseconds: showSkeleton ? 300 : 150),
            ),
            switchInCurve: Curves.linear,
            switchOutCurve: Curves.linear,
            child: showSkeleton
                ? const _CommentLoadingPlaceholder(
                    key: ValueKey('comments-loading'),
                  )
                : _commentList(
                    visible,
                    displayed,
                    key: const ValueKey('comments-loaded'),
                  ),
          )
        else
          _commentList(visible, displayed),
        if (widget.panel.preview &&
            (palette.scheme != ColorSchemeOption.warmwoodStudy ||
                visible.length > displayed.length ||
                service.hasMoreFor(game)))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextButton(
              onPressed: () => _openAllComments(),
              child: const Text('查看全部评论'),
            ),
          ),
        if (!widget.panel.preview &&
            widget.panel.rootId == null &&
            service.hasMoreFor(game))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: TextButton(
                key: const ValueKey('comments-load-more'),
                onPressed: service.loadingMoreFor(game)
                    ? null
                    : () => unawaited(service.loadMore(game)),
                child: service.loadingMoreFor(game)
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CommentInlineSpinner(
                            size: 13,
                            color: palette.textSecondary,
                            strokeWidth: 1.7,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '正在加载更多评论…',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      )
                    : Text(
                        '加载更多评论',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.textSecondary,
                        ),
                      ),
              ),
            ),
          ),
        if (widget.panel.preview && (service.readOnly || showRootComposer))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _mobilePillTrigger(context, service),
          ),
      ],
    );

    if (!mobile && !widget.panel.preview) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: content,
        ),
      );
    }
    return content;
  }

  Widget _commentList(
    List<GameComment> visible,
    List<GameComment> displayed, {
    Key? key,
  }) {
    final palette = AppPalette.of(context);
    final service = _service!;
    final query = service.queryFor(widget.panel.gameSlug);
    final filteredEmpty =
        query.filter != CommentFilter.all || query.hasRatingBucket;

    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (visible.isEmpty &&
            (palette.scheme != ColorSchemeOption.warmwoodStudy ||
                service.error == null ||
                service.loading))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 34),
            child: Column(
              children: [
                Icon(
                  Icons.forum_outlined,
                  size: 24,
                  color: palette.textSecondary.withValues(alpha: 0.65),
                ),
                const SizedBox(height: 8),
                Text(
                  service.loading
                      ? '正在加载评论…'
                      : filteredEmpty
                      ? '当前筛选条件下暂无评论'
                      : widget.panel.rootId == null
                      ? '还没有评论，聊聊你的桌游体验吧'
                      : '还没有回复',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        for (var i = 0; i < displayed.length; i++)
          CommentCard(
            service: service,
            gameSlug: widget.panel.gameSlug,
            comment: displayed[i],
            preview: widget.panel.preview,
            replyTarget: _replyingRootId == displayed[i].id
                ? _replyTarget
                : null,
            onStartReply: (target) {
              final mobile = MediaQuery.sizeOf(context).width < 560;
              if (widget.panel.preview || mobile) {
                unawaited(_compose(target));
                return;
              }
              setState(() {
                _replyingRootId = displayed[i].id;
                _replyTarget = target;
              });
            },
            onCloseReply: () {
              setState(() {
                _replyingRootId = null;
                _replyTarget = null;
              });
            },
            onVote: _vote,
            onDelete: _delete,
            onEditSaved: _editComment,
            votingButtons: _votingButtons,
            deletingIds: _deletingIds,
            formatTime: _time,
            imagePicker: widget.panel.imagePicker,
            thumbBuilder: widget.panel.thumbBuilder,
            onOpenAllReplies: () => _openAllComments(displayed[i].id),
          ),
      ],
    );
  }

  Widget _mobilePillTrigger(BuildContext context, GameCommentsService service) {
    final palette = AppPalette.of(context);
    final rawName = service.displayName().trim();
    final initial = rawName.isEmpty
        ? '我'
        : rawName.characters.first.toUpperCase();
    return Row(
      children: [
        if (!service.readOnly) ...[
          CircleAvatar(
            radius: 16,
            backgroundColor: palette.primary,
            foregroundColor: Colors.white,
            child: Text(
              initial,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Material(
            color: palette.surfaceContainer,
            shape: const StadiumBorder(),
            child: InkWell(
              key: const ValueKey('mobile-inline-comment-trigger'),
              customBorder: const StadiumBorder(),
              onTap: service.canWrite
                  ? () => unawaited(_compose())
                  : service.readOnly
                  ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AccountScreen(),
                      ),
                    )
                  : null,
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        service.readOnly ? '登录后即可评分与评论…' : '写一条评论或评分…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.textSecondary.withValues(alpha: 0.85),
                        ),
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: service.canWrite
                          ? () => unawaited(_compose(null, true))
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: CommentMinimalIcon(
                          kind: CommentMinimalIconKind.emoji,
                          size: 19,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: service.canWrite
                          ? () => unawaited(_compose(null, false, true))
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: CommentMinimalIcon(
                          kind: CommentMinimalIconKind.photo,
                          size: 19,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Stable first-load geometry; existing comments stay visible during refresh.
class _CommentLoadingPlaceholder extends StatefulWidget {
  const _CommentLoadingPlaceholder({super.key});
  @override
  State<_CommentLoadingPlaceholder> createState() =>
      _CommentLoadingPlaceholderState();
}

// Motion Prompt #069, MIT License (c) 2026 Shohei Ohtaki.
// https://showheyohtaki.github.io/motion-prompt/#069
class _CommentLoadingPlaceholderState extends State<_CommentLoadingPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _shimmer.stop();
      _shimmer.value = 0;
    } else if (!_shimmer.isAnimating) {
      _shimmer.repeat();
    }
  }

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    Widget line(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: palette.surfaceContainer,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
    final placeholders = Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          for (var index = 0; index < 2; index++) ...[
            if (index != 0) const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  key: ValueKey('skeleton-image-$index'),
                  width: 96,
                  height: 56,
                  decoration: BoxDecoration(
                    color: palette.surfaceContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 4),
                          FractionallySizedBox(
                            widthFactor: 200 / 340,
                            child: line(double.infinity, 14),
                          ),
                          const SizedBox(height: 8),
                          line(double.infinity, 10),
                          const SizedBox(height: 6),
                          FractionallySizedBox(
                            widthFactor: 260 / 340,
                            child: line(double.infinity, 10),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
    return Semantics(
      label: '正在加载评论',
      liveRegion: true,
      child: ExcludeSemantics(
        child: AppMotion.reduced(context)
            ? placeholders
            : AnimatedBuilder(
                animation: _shimmer,
                child: placeholders,
                builder: (context, child) => ShaderMask(
                  blendMode: BlendMode.srcATop,
                  shaderCallback: (bounds) {
                    final center = -200 + _shimmer.value * (bounds.width + 400);
                    return const LinearGradient(
                      colors: [
                        Colors.transparent,
                        Color(0xbfffffff),
                        Colors.transparent,
                      ],
                    ).createShader(
                      Rect.fromLTWH(center - 80, 0, 160, bounds.height),
                    );
                  },
                  child: child,
                ),
              ),
      ),
    );
  }
}

class GameCommentsPage extends ConsumerStatefulWidget {
  const GameCommentsPage({
    super.key,
    required this.gameSlug,
    required this.gameTitle,
    this.rootId,
    this.service,
    this.imagePicker,
    this.thumbBuilder,
  });

  final String gameSlug, gameTitle;
  final String? rootId;
  final GameCommentsService? service;
  final CommunityImagePicker? imagePicker;
  final CommunityThumbBuilder? thumbBuilder;

  @override
  ConsumerState<GameCommentsPage> createState() => _GameCommentsPageState();
}

class _GameCommentsPageState extends ConsumerState<GameCommentsPage> {
  String? _freshId;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStatusProvider);
    final palette = AppPalette.of(context);
    final active =
        widget.service ??
        ref.read(accountStatusProvider)?.actions.commentController.service;
    final replyTarget = widget.rootId == null
        ? null
        : active?.projection
              .forGame(widget.gameSlug, active.pendingIds)
              .where((c) => c.id == widget.rootId && !c.deleted)
              .firstOrNull;
    final mobile = MediaQuery.sizeOf(context).width < 560;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.rootId == null ? '评论 · ${widget.gameTitle}' : '回复',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        child: GameCommentsPanel(
          gameSlug: widget.gameSlug,
          gameTitle: widget.gameTitle,
          showMobileInlineTrigger: false,
          rootId: widget.rootId,
          service: widget.service,
          recentCommentId: _freshId,
          imagePicker: widget.imagePicker,
          thumbBuilder: widget.thumbBuilder,
        ),
      ),
      bottomNavigationBar: !mobile || active == null
          ? null
          : ListenableBuilder(
              listenable: active,
              builder: (context, _) {
                final hasOwnRoot =
                    widget.rootId == null &&
                    active.hasOwnRootComment(widget.gameSlug);
                if (hasOwnRoot) return const SizedBox.shrink();
                return Container(
                  decoration: BoxDecoration(
                    color: palette.surface,
                    border: Border(
                      top: BorderSide(
                        color: palette.outline.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    minimum: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: InkWell(
                      key: const ValueKey('mobile-comment-sticky-trigger'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: active.readOnly
                          ? () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const AccountScreen(),
                              ),
                            )
                          : !active.canWrite ||
                                (widget.rootId != null && replyTarget == null)
                          ? null
                          : () => showAppBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              useSafeArea: true,
                              builder: (context) => Padding(
                                padding: EdgeInsets.fromLTRB(
                                  16,
                                  14,
                                  16,
                                  MediaQuery.viewInsetsOf(context).bottom + 10,
                                ),
                                child: SingleChildScrollView(
                                  child: CommentComposer(
                                    service: active,
                                    game: widget.gameSlug,
                                    gameTitle: widget.gameTitle,
                                    reply: replyTarget,
                                    mobileSheet: true,
                                    imagePicker: widget.imagePicker,
                                    onSent: (id) {
                                      if (mounted) {
                                        setState(() => _freshId = id);
                                      }
                                      Navigator.of(context).pop();
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                            if (!mounted ||
                                                !_scroll.hasClients) {
                                              return;
                                            }
                                            final offset = widget.rootId == null
                                                ? 0.0
                                                : _scroll
                                                      .position
                                                      .maxScrollExtent;
                                            if (AppMotion.reduced(
                                              this.context,
                                            )) {
                                              _scroll.jumpTo(offset);
                                            } else {
                                              _scroll.animateTo(
                                                offset,
                                                duration: AppMotion.scroll,
                                                curve: AppMotion.curve,
                                              );
                                            }
                                          });
                                    },
                                  ),
                                ),
                              ),
                            ),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceContainer,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                active.readOnly
                                    ? '登录后即可评分与评论…'
                                    : widget.rootId == null
                                    ? '写一条评论或评分…'
                                    : '写一条回复…',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                            CommentMinimalIcon(
                              kind: CommentMinimalIconKind.emoji,
                              size: 20,
                              color: palette.textSecondary,
                            ),
                            const SizedBox(width: 12),
                            CommentMinimalIcon(
                              kind: CommentMinimalIconKind.photo,
                              size: 20,
                              color: palette.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
