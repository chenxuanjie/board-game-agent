import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/palette_registry.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/game_comments_service.dart';
import '../../../features/community/state/comment_inbox.dart';
import '../../../features/community/state/game_comments_provider.dart';
import '../../../features/games/models/game_info.dart';
import '../../../features/games/state/catalog_provider.dart';
import '../../mobile/game_cover.dart';
import '../app_failure_notice.dart';
import '../app_modals.dart';
import '../community/community_media_grid.dart';
import '../game_comments.dart';
import 'comment_action_feedback.dart';
import 'comment_composer.dart';
import 'comment_mentions.dart';

enum _InteractionFilter { all, discussion, reaction }

AppPalette _paletteOf(BuildContext context) =>
    Theme.of(context).extension<AppPaletteThemeExtension>()?.palette ??
    PaletteRegistry.warmwoodStudy;

/// Full-page Xiaohongshu-inspired interaction inbox (replies, @ mentions, likes,
/// and middle-finger reactions) shared by mobile, desktop, and Android deep links.
class InteractionInboxPage extends ConsumerWidget {
  const InteractionInboxPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = _paletteOf(context);
    final service = ref.watch(commentsControllerProvider);
    final canConfigure = service != null && !service.readOnly;
    return Scaffold(
      key: const ValueKey('interaction-inbox-page'),
      backgroundColor: palette.pageBackground,
      appBar: AppBar(
        centerTitle: true,
        backgroundColor: palette.pageBackground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '互动消息',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: palette.textPrimary,
          ),
        ),
        actions: [
          if (canConfigure)
            IconButton(
              tooltip: '桌友发现',
              icon: Icon(
                Icons.person_search_outlined,
                color: palette.textPrimary,
              ),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => _DirectorySettings(service),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: const InteractionPanel(embeddedInPage: true),
          ),
        ),
      ),
    );
  }
}

/// Interactive feed of comment replies, @ mentions, likes, and middle-finger
/// reactions. Can be hosted inside [InteractionInboxPage] or embedded directly.
class InteractionPanel extends ConsumerStatefulWidget {
  const InteractionPanel({super.key, this.embeddedInPage = false});

  final bool embeddedInPage;

  @override
  ConsumerState<InteractionPanel> createState() => _PanelState();
}

class _PanelState extends ConsumerState<InteractionPanel> {
  _InteractionFilter _filter = _InteractionFilter.all;
  bool _busyRead = false;
  final Map<String, CommentVote> _localVotes = <String, CommentVote>{};
  final Map<String, CommentVote> _votingButtons = <String, CommentVote>{};

  Future<void> _markRead(GameCommentsService service, List<String> ids) async {
    if (ids.isEmpty || _busyRead) return;
    setState(() => _busyRead = true);
    try {
      await service.markRead(ids);
    } catch (_) {
      if (mounted && service.isActive()) {
        showAppFailureNotice(context, '未能标为已读，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _busyRead = false);
    }
  }

  void _markSingleReadSilently(GameCommentsService service, CommentNotice n) {
    if (!n.unread || !service.canWrite) return;
    unawaited(service.markRead([n.id]).catchError((Object _) {}));
  }

  bool _matches(CommentNotice n, _InteractionFilter filter) => switch (filter) {
    _InteractionFilter.all => true,
    _InteractionFilter.discussion => n.kind.isDiscussion,
    _InteractionFilter.reaction => n.kind.isReaction,
  };

  CommentVote _currentVote(GameCommentsService service, CommentNotice n) {
    final override = _localVotes[n.comment];
    if (override != null) return override;
    return service.projection.voteFor(n.comment);
  }

  GameComment _commentStub(CommentNotice n, CommentVote currentVote) =>
      GameComment(
        operation: CommentOperation(
          id: n.comment,
          uid: '',
          game: n.game,
          author: n.actor,
          text: n.excerpt,
          at: n.created,
        ),
        deleted: false,
        likes: 0,
        likedByMe: currentVote == CommentVote.like,
        myVote: currentVote,
        pending: false,
      );

  Future<void> _handleInlineVote(
    GameCommentsService service,
    CommentNotice n,
    CommentVote targetVote,
  ) async {
    if (!service.canWrite || _votingButtons.containsKey(n.comment)) return;
    final current = _currentVote(service, n);
    final desired = current == targetVote ? CommentVote.none : targetVote;
    _markSingleReadSilently(service, n);
    setState(() => _votingButtons[n.comment] = targetVote);
    try {
      await service.vote(
        _commentStub(n, current),
        desired,
        optimistic: false,
      );
      if (mounted) {
        setState(() {
          _votingButtons.remove(n.comment);
          _localVotes[n.comment] = desired;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _votingButtons.remove(n.comment));
        showAppFailureNotice(context, '操作未完成，请稍后重试');
      }
    }
  }

  Future<void> _openQuickReply(
    GameCommentsService service,
    CommentNotice n,
    String gameTitle,
  ) async {
    if (!service.canWrite) return;
    _markSingleReadSilently(service, n);
    final currentVote = _currentVote(service, n);
    final target = _commentStub(n, currentVote);
    await showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: AppMotion.panelStyle(context),
      builder: (sheetContext) {
        final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: CommentComposer(
            service: service,
            game: n.game,
            gameTitle: gameTitle,
            reply: target,
            mobileSheet: true,
            onCancel: () => Navigator.of(sheetContext).pop(),
            onSent: (_) {
              if (sheetContext.mounted) Navigator.of(sheetContext).pop();
              if (mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(content: Text('已回复 ${n.actor}')),
                );
              }
            },
          ),
        );
      },
    );
  }

  void _openCommentContext(
    GameCommentsService service,
    CommentNotice n,
    String title,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _CommentContext(
          service,
          (game: n.game, comment: n.comment),
          title,
          () {
            if (mounted && n.unread) {
              unawaited(_markRead(service, [n.id]));
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _paletteOf(context);
    final service = ref.watch(commentsControllerProvider);
    if (service == null || service.readOnly) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '请先登录',
            style: TextStyle(color: palette.textSecondary, fontSize: 14),
          ),
        ),
      );
    }
    final notices = ref.watch(commentInboxProvider);
    final allItems = notices.value ?? const <CommentNotice>[];
    final filteredItems = [
      for (final n in allItems)
        if (_matches(n, _filter)) n,
    ];
    final filteredUnreadIds = [
      for (final n in filteredItems)
        if (n.unread) n.id,
    ];
    final gamesBySlug = {
      for (final g in ref.watch(catalogSnapshotProvider)) g.slug: g,
    };

    int countUnread(_InteractionFilter f) =>
        allItems.where((n) => n.unread && _matches(n, f)).length;

    final listChild = notices.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (_, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '暂时无法读取互动消息',
            style: TextStyle(color: palette.textSecondary),
          ),
        ),
      ),
      data: (_) => filteredItems.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 48,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 36,
                      color: palette.textSecondary.withValues(alpha: 0.45),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      switch (_filter) {
                        _InteractionFilter.all => '暂无互动消息',
                        _InteractionFilter.discussion => '暂无回复或 @ 提及',
                        _InteractionFilter.reaction => '暂无赞或竖中指提醒',
                      },
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              shrinkWrap: !widget.embeddedInPage,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: filteredItems.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                indent: 72,
                endIndent: 16,
                color: palette.outline.withValues(alpha: 0.28),
              ),
              itemBuilder: (_, index) {
                final n = filteredItems[index];
                final game = gamesBySlug[n.game];
                final title = game?.title ?? n.game;
                final currentVote = _currentVote(service, n);
                final busyVote = _votingButtons[n.comment];
                return _InteractionNoticeRow(
                  notice: n,
                  game: game,
                  gameTitle: title,
                  canWrite: service.canWrite,
                  currentVote: currentVote,
                  busyVote: busyVote,
                  onTap: () => _openCommentContext(service, n, title),
                  onQuickReply: () =>
                      unawaited(_openQuickReply(service, n, title)),
                  onQuickLike: () =>
                      unawaited(_handleInlineVote(service, n, CommentVote.like)),
                  onQuickDislike: () => unawaited(
                    _handleInlineVote(service, n, CommentVote.dislike),
                  ),
                );
              },
            ),
    );

    return Column(
      mainAxisSize: widget.embeddedInPage ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embeddedInPage)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '互动消息',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '桌友发现',
                  icon: Icon(
                    Icons.person_search_outlined,
                    color: palette.textPrimary,
                  ),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => _DirectorySettings(service),
                  ),
                ),
              ],
            ),
          ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 10, 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: palette.outline.withValues(alpha: 0.28),
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _FilterPill(
                        key: const ValueKey('interaction-filter-all'),
                        label: '全部',
                        unreadCount: countUnread(_InteractionFilter.all),
                        selected: _filter == _InteractionFilter.all,
                        onTap: () =>
                            setState(() => _filter = _InteractionFilter.all),
                      ),
                      const SizedBox(width: 6),
                      _FilterPill(
                        key: const ValueKey('interaction-filter-discussion'),
                        label: '回复和@',
                        unreadCount: countUnread(_InteractionFilter.discussion),
                        selected: _filter == _InteractionFilter.discussion,
                        onTap: () => setState(
                          () => _filter = _InteractionFilter.discussion,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _FilterPill(
                        key: const ValueKey('interaction-filter-reaction'),
                        label: '赞与中指',
                        unreadCount: countUnread(_InteractionFilter.reaction),
                        selected: _filter == _InteractionFilter.reaction,
                        onTap: () => setState(
                          () => _filter = _InteractionFilter.reaction,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  foregroundColor: palette.textSecondary,
                ),
                onPressed: _busyRead || filteredUnreadIds.isEmpty
                    ? null
                    : () => _markRead(service, filteredUnreadIds),
                child: const Text(
                  '全部已读',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        if (widget.embeddedInPage)
          Expanded(child: listChild)
        else
          Flexible(child: listChild),
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    super.key,
    required this.label,
    required this.unreadCount,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int unreadCount;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = _paletteOf(context);
    return Material(
      color: selected ? palette.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected
                      ? palette.onPrimaryContainer
                      : palette.textSecondary,
                ),
              ),
              if (unreadCount > 0) ...[
                const SizedBox(width: 4),
                Text(
                  unreadCount > 99 ? '99+' : '$unreadCount',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: selected
                        ? palette.onPrimaryContainer
                        : palette.primary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _InteractionNoticeRow extends StatelessWidget {
  const _InteractionNoticeRow({
    required this.notice,
    required this.game,
    required this.gameTitle,
    required this.canWrite,
    required this.currentVote,
    required this.busyVote,
    required this.onTap,
    required this.onQuickReply,
    required this.onQuickLike,
    required this.onQuickDislike,
  });

  final CommentNotice notice;
  final GameInfo? game;
  final String gameTitle;
  final bool canWrite;
  final CommentVote currentVote;
  final CommentVote? busyVote;
  final VoidCallback onTap;
  final VoidCallback onQuickReply;
  final VoidCallback onQuickLike;
  final VoidCallback onQuickDislike;

  static String _avatarInitial(String actor) {
    final trimmed = actor.trim();
    if (trimmed.isEmpty) return '玩';
    return trimmed.characters.first.toUpperCase();
  }

  static Color _avatarBg(AppPalette palette, String seed) {
    final tones = [
      palette.secondary,
      palette.success,
      const Color(0xFF7A5195),
      const Color(0xFF5B6C7D),
      palette.primary,
    ];
    final hash = seed.codeUnits.fold<int>(0, (acc, c) => acc + c);
    return tones[hash % tones.length];
  }

  static String _formatTime(DateTime created) {
    final local = created.toLocal();
    final now = DateTime.now();
    final diff = now.difference(local);
    if (diff.inSeconds >= 0 && diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes >= 1 && diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inHours >= 1 && diff.inHours < 24 && local.day == now.day) {
      return '${diff.inHours} 小时前';
    }
    final yesterday = now.subtract(const Duration(days: 1));
    if (local.year == yesterday.year &&
        local.month == yesterday.month &&
        local.day == yesterday.day) {
      return '昨天';
    }
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    if (local.year == now.year) return '$mm-$dd';
    return '${local.year}-$mm-$dd';
  }

  @override
  Widget build(BuildContext context) {
    final palette = _paletteOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final unreadTint = notice.unread
        ? palette.primary.withValues(alpha: isDark ? 0.08 : 0.045)
        : Colors.transparent;
    final timeLabel = _formatTime(notice.created);
    final isDiscussion = notice.kind.isDiscussion;
    final isDislike = notice.kind == CommentNoticeKind.dislike;
    final isLike = notice.kind == CommentNoticeKind.like;

    final String? quoteText;
    final bool quoteIsSpoilerHint;
    if (notice.kind == CommentNoticeKind.reply) {
      quoteText = notice.parentExcerpt.isNotEmpty ? notice.parentExcerpt : null;
      quoteIsSpoilerHint = false;
    } else if (notice.kind.isReaction) {
      if (notice.excerpt.isNotEmpty) {
        quoteText = notice.excerpt;
        quoteIsSpoilerHint = false;
      } else {
        quoteText = '（剧透内容已折叠，点击定位查看）';
        quoteIsSpoilerHint = true;
      }
    } else {
      quoteText = null;
      quoteIsSpoilerHint = false;
    }

    return Material(
      color: unreadTint,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left column: 44px circular avatar + corner unread dot.
              SizedBox.square(
                dimension: 44,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _avatarBg(palette, notice.actor),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _avatarInitial(notice.actor),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (notice.unread)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: palette.primary,
                            border: Border.all(
                              color: palette.pageBackground,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Center column: actor, action+time, reply body, quote bar, quick pills.
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      notice.actor,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isLike) ...[
                              Icon(
                                Icons.thumb_up_rounded,
                                size: 13,
                                color: palette.textSecondary,
                              ),
                              const SizedBox(width: 4),
                            ] else if (isDislike) ...[
                              CommentMiddleFingerIcon(
                                filled: true,
                                size: 13.5,
                                color: palette.primary,
                                detailColor: palette.surface,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              switch (notice.kind) {
                                CommentNoticeKind.reply => '回复了你的评论',
                                CommentNoticeKind.mention => '在评论中 @ 了你',
                                CommentNoticeKind.like => '赞了你的评论',
                                CommentNoticeKind.dislike => '给你的评论竖了中指',
                              },
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: isDislike
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: isDislike
                                    ? palette.primary
                                    : palette.textSecondary,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          timeLabel,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary.withValues(
                              alpha: 0.78,
                            ),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                    if (isDiscussion) ...[
                      const SizedBox(height: 5),
                      Text(
                        notice.excerpt.isNotEmpty
                            ? notice.excerpt
                            : '（剧透内容已折叠，点击定位查看）',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.45,
                          fontStyle: notice.excerpt.isEmpty
                              ? FontStyle.italic
                              : FontStyle.normal,
                          color: notice.excerpt.isNotEmpty
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                      ),
                    ],
                    if (quoteText != null) ...[
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Container(
                            width: 3,
                            height: 14,
                            decoration: BoxDecoration(
                              color: palette.outline.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              quoteText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.35,
                                fontStyle: quoteIsSpoilerHint
                                    ? FontStyle.italic
                                    : FontStyle.normal,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (isDiscussion && canWrite) ...[
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _QuickActionPill(
                            onTap: onQuickReply,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  size: 13.5,
                                  color: palette.textPrimary,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '回复',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _QuickActionPill(
                            selected: currentVote == CommentVote.like,
                            onTap: onQuickLike,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CommentVoteIconSlot(
                                  loading: busyVote == CommentVote.like,
                                  selected: currentVote == CommentVote.like,
                                  selectedIcon: Icons.thumb_up_rounded,
                                  unselectedIcon: Icons.thumb_up_outlined,
                                  color: currentVote == CommentVote.like
                                      ? palette.primary
                                      : palette.textPrimary,
                                  spinnerColor: palette.primary,
                                  size: 14,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  currentVote == CommentVote.like ? '已赞' : '赞',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: currentVote == CommentVote.like
                                        ? palette.primary
                                        : palette.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _QuickActionPill(
                            selected: currentVote == CommentVote.dislike,
                            compact: true,
                            semanticsLabel: '竖中指',
                            onTap: onQuickDislike,
                            child: CommentDislikeBirdSlot(
                              loading: busyVote == CommentVote.dislike,
                              selected: currentVote == CommentVote.dislike,
                              spinnerColor: palette.primary,
                              size: 15,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Right column: 52x52 rounded board game box cover + title caption.
              SizedBox(
                width: 54,
                child: Column(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: palette.outline.withValues(alpha: 0.35),
                        ),
                        color: palette.surfaceVariant,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: game != null
                            ? MobileGameCover(game: game!)
                            : Icon(
                                Icons.casino_outlined,
                                size: 22,
                                color: palette.textSecondary,
                              ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      gameTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.2,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionPill extends StatelessWidget {
  const _QuickActionPill({
    required this.onTap,
    required this.child,
    this.selected = false,
    this.compact = false,
    this.semanticsLabel,
  });

  final VoidCallback onTap;
  final Widget child;
  final bool selected;
  final bool compact;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final palette = _paletteOf(context);
    final pill = Material(
      color: selected ? palette.primaryContainer : palette.surfaceVariant,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          height: 30,
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );
    return semanticsLabel == null
        ? pill
        : Semantics(button: true, label: semanticsLabel, child: pill);
  }
}

class _DirectorySettings extends StatefulWidget {
  const _DirectorySettings(this.service);
  final GameCommentsService service;
  @override
  State<_DirectorySettings> createState() => _DirectorySettingsState();
}

class _DirectorySettingsState extends State<_DirectorySettings> {
  final name = TextEditingController();
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await widget.service.players();
      if (mounted) name.text = result['nickname'] as String? ?? '';
    } catch (_) {
      error = '读取失败，请稍后重试';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> save(String alias) async {
    setState(() => loading = true);
    try {
      await widget.service.setPublicNickname(alias);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = '保存失败，请检查昵称或网络';
        });
      }
    }
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('桌友发现'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('默认关闭。开启后，同一服务器的桌友可以通过公开昵称 @ 你，新评论也会显示这个昵称。关闭后仍会收到直接回复。'),
          TextField(
            controller: name,
            enabled: !loading,
            maxLength: 40,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: '公开昵称', errorText: error),
          ),
          if (loading) const LinearProgressIndicator(),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: loading ? null : () => save(''),
        child: const Text('关闭发现'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed:
            loading || name.text.trim().isEmpty || name.text.contains('@')
            ? null
            : () => save(name.text.trim()),
        child: const Text('开启并保存'),
      ),
    ],
  );
}

Future<void> openAndroidInteractions(
  NavigatorState navigator,
  ProviderContainer container,
  Map<String, String> tap,
) async {
  final service = container.read(commentsControllerProvider);
  if (service == null || !service.isActive() || tap['scope'] != service.scope) {
    return;
  }
  final id = tap['id'] ?? '';
  final item = (game: tap['game'] ?? '', comment: tap['comment'] ?? '');
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) {
        if (id.isEmpty || item.comment.isEmpty || item.game.isEmpty) {
          return const InteractionInboxPage();
        }
        final game = container
            .read(catalogSnapshotProvider)
            .where((g) => g.slug == item.game)
            .firstOrNull;
        return _CommentContext(service, item, game?.title ?? item.game, () {
          if (service.canWrite) {
            service.markRead([id]).catchError((Object _) {});
          }
        });
      },
    ),
  );
}

class _CommentContext extends ConsumerStatefulWidget {
  const _CommentContext(this.service, this.notice, this.title, this.onLocated);
  final GameCommentsService service;
  final ({String game, String comment}) notice;
  final String title;
  final VoidCallback onLocated;
  @override
  ConsumerState<_CommentContext> createState() => _ContextState();
}

class _ContextState extends ConsumerState<_CommentContext> {
  final focusKey = GlobalKey();
  final revealed = <String>{};
  late final Future<List<CommentOperation>> result = load();
  Future<List<CommentOperation>> load() async {
    final n = widget.notice;
    final rows = await widget.service.locate(n.game, n.comment);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.service.isActive()) return;
      widget.onLocated();
      final target = focusKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: 0.15);
    });
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notice;
    final active = identical(
      ref.watch(commentsControllerProvider),
      widget.service,
    );
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (active)
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => GameCommentsPage(
                    gameSlug: n.game,
                    gameTitle: widget.title,
                  ),
                ),
              ),
              child: const Text('全部评论'),
            ),
        ],
      ),
      body: !active
          ? const Center(child: Text('账号已切换'))
          : FutureBuilder(
              future: result,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('评论已失效或暂时无法加载'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final target = snapshot.data!.firstWhere(
                  (op) => op.id == n.comment,
                );
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final op in snapshot.data!)
                            Card(
                              key: op.id == n.comment ? focusKey : null,
                              color: op.id == n.comment
                                  ? colors.secondaryContainer
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      op.author,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    if (op.isSpoiler &&
                                        !revealed.contains(op.id))
                                      TextButton(
                                        onPressed: () =>
                                            setState(() => revealed.add(op.id)),
                                        child: const Text('包含剧透，点击查看'),
                                      )
                                    else ...[
                                      SelectableText.rich(
                                        mentionSpan(op, colors.primary),
                                      ),
                                      if (op.media.isNotEmpty)
                                        CommunityMediaGrid(
                                          media: op.media,
                                          mediaService: widget.service.media,
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          CommentComposer(
                            service: widget.service,
                            game: n.game,
                            gameTitle: widget.title,
                            reply: GameComment(
                              operation: target,
                              deleted: false,
                              likes: 0,
                              likedByMe: false,
                              pending: false,
                            ),
                            onSent: (_) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('回复已发送')),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class InteractionButton extends ConsumerWidget {
  const InteractionButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(commentsControllerProvider)?.readOnly != false) {
      return const SizedBox.shrink();
    }
    final count = ref.watch(unreadCommentCountProvider);
    return IconButton(
      tooltip: '互动消息',
      icon: Badge.count(
        count: count,
        isLabelVisible: count > 0,
        child: const Icon(Icons.chat_bubble_outline_rounded),
      ),
      onPressed: () => showInteractions(context),
    );
  }
}

Future<void> showInteractions(BuildContext context) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const InteractionInboxPage()),
    );
