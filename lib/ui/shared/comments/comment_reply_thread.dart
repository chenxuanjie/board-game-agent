import 'comment_mentions.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/game_comments_service.dart';
import 'comment_action_feedback.dart';
import 'comment_composer.dart';
import '../community/community_media_grid.dart';
import '../community/community_media_uploader.dart';

/// Bilibili-style nested reply thread embedded in-place inside a root comment card,
/// styled 1:1 with the v3 HTML preview:
/// - Soft filled surfaceContainer block (no heavy outer border).
/// - Inline author + text (`阿哲：内容…`) with ultra-clean bottom action line.
/// - Single-row pill inline reply composer directly below a hairline divider:
///   `[ 写下你的回复… ] [ 😊 ] [ 📷 ] [ 发送 ]` with up to 9 photos & emoji picker.
class CommentReplyThread extends StatefulWidget {
  const CommentReplyThread({
    super.key,
    required this.service,
    required this.gameSlug,
    required this.root,
    required this.replyTarget,
    required this.onStartReply,
    required this.onCloseReply,
    required this.onVote,
    required this.onDelete,
    required this.onEditSaved,
    this.votingButtons = const {},
    this.deletingIds = const {},
    required this.formatTime,
    this.imagePicker,
    this.thumbBuilder,
  });

  final GameCommentsService service;
  final String gameSlug;
  final GameComment root;
  final GameComment? replyTarget;
  final ValueChanged<GameComment> onStartReply;
  final VoidCallback onCloseReply;
  final Future<void> Function(GameComment comment, CommentVote desired) onVote;
  final Future<void> Function(GameComment comment) onDelete;
  final Future<void> Function(
    GameComment comment,
    String text,
    bool isSpoiler,
    List<CommentMention> mentions,
  )
  onEditSaved;
  final Map<String, CommentVote> votingButtons;
  final Set<String> deletingIds;
  final String Function(DateTime date) formatTime;
  final CommunityImagePicker? imagePicker;
  final CommunityThumbBuilder? thumbBuilder;

  @override
  State<CommentReplyThread> createState() => _CommentReplyThreadState();
}

class _CommentReplyThreadState extends State<CommentReplyThread> {
  String? _editingReplyId;
  final _editController = MentionController();
  bool _editSpoiler = false;
  bool _editSaving = false;
  String? _editError;
  final Set<String> _revealedSpoilers = <String>{};

  @override
  void dispose() {
    _editController.dispose();
    super.dispose();
  }

  void _beginEditReply(GameComment reply) {
    setState(() {
      _editingReplyId = reply.id;
      _editController.restore(reply.operation.text, reply.operation.mentions);
      _editSpoiler = reply.operation.isSpoiler;
      _editError = null;
    });
  }

  void _cancelEditReply() {
    setState(() {
      _editingReplyId = null;
      _editError = null;
    });
  }

  Future<void> _saveEditReply(GameComment reply) async {
    if (_editSaving) return;
    final trimmed = _editController.text.trim();
    if (trimmed.isEmpty && reply.operation.media.isEmpty) {
      setState(() => _editError = '回复正文不能为空');
      return;
    }
    setState(() {
      _editSaving = true;
      _editError = null;
    });
    try {
      await widget.onEditSaved(
        reply,
        trimmed,
        _editSpoiler,
        _editController.trimmed,
      );
      if (mounted) {
        setState(() => _editingReplyId = null);
      }
    } catch (failure) {
      if (mounted) {
        setState(
          () => _editError = failure is StateError
              ? failure.message.toString()
              : '编辑未完成，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _editSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final service = widget.service;
    final thread = service.replyThreadFor(widget.root.id);
    final allLoaded = service.repliesFor(widget.gameSlug, widget.root.id);
    final totalCount = thread.expanded
        ? (thread.totalCount > allLoaded.length
              ? thread.totalCount
              : allLoaded.length)
        : (widget.root.replyCount > allLoaded.length
              ? widget.root.replyCount
              : allLoaded.length);
    final displayed = thread.expanded ? allLoaded : allLoaded.take(2).toList();
    final hiddenCount = (totalCount - displayed.length).clamp(0, totalCount);
    final showReplyInput = widget.replyTarget != null && service.canWrite;

    if (displayed.isEmpty && totalCount == 0 && !showReplyInput) {
      return const SizedBox.shrink();
    }

    return Container(
      key: ValueKey('reply-thread-${widget.root.id}'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: palette.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < displayed.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _replyTile(context, displayed[i]),
          ],
          if (thread.loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          if (thread.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      thread.error!,
                      style: TextStyle(color: palette.error, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: () => unawaited(
                      service.loadReplies(widget.gameSlug, widget.root.id),
                    ),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          if (!thread.loading &&
              ((!thread.expanded && hiddenCount > 0) ||
                  (thread.expanded && thread.hasMore) ||
                  (thread.expanded && totalCount > 2)))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 14,
                children: [
                  if (!thread.expanded && hiddenCount > 0)
                    InkWell(
                      key: ValueKey('expand-replies-${widget.root.id}'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => unawaited(
                        service.loadReplies(widget.gameSlug, widget.root.id),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          '共 $totalCount 条回复，点击查看剩余 $hiddenCount 条 ▾',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  if (thread.expanded && thread.hasMore)
                    InkWell(
                      key: ValueKey('load-more-replies-${widget.root.id}'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => unawaited(
                        service.loadReplies(
                          widget.gameSlug,
                          widget.root.id,
                          more: true,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          '加载更多回复 ▾',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.primary,
                          ),
                        ),
                      ),
                    ),
                  if (thread.expanded && totalCount > 2)
                    InkWell(
                      key: ValueKey('collapse-replies-${widget.root.id}'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => service.collapseReplies(widget.root.id),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          '收起回复 ▴',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (showReplyInput) ...[
            if (displayed.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(
                  height: 1,
                  color: palette.outline.withValues(alpha: 0.55),
                ),
              ),
            CommentComposer(
              key: ValueKey((
                service.scope,
                widget.gameSlug,
                widget.replyTarget!.id,
              )),
              service: service,
              game: widget.gameSlug,
              reply: widget.replyTarget,
              inlineRootId: widget.root.id,
              imagePicker: widget.imagePicker,
              onCancel: widget.onCloseReply,
              onSent: (_) {
                unawaited(service.loadReplies(widget.gameSlug, widget.root.id));
                widget.onCloseReply();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _replyTile(BuildContext context, GameComment reply) {
    final palette = AppPalette.of(context);
    final service = widget.service;
    final op = reply.operation;
    final isMine = !reply.deleted && op.uid == service.uid;
    final isEditing = _editingReplyId == reply.id;
    final hiddenSpoiler =
        op.isSpoiler && !_revealedSpoilers.contains(reply.id) && !isEditing;
    final hasParentTag =
        op.parentAuthor != null &&
        op.parentAuthor!.isNotEmpty &&
        op.replyTo != op.root;

    return Column(
      key: ValueKey('comment-${reply.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: isEditing
                  ? _inlineEditReplyBox(context, reply)
                  : hiddenSpoiler
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          op.author,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        InkWell(
                          onTap: () =>
                              setState(() => _revealedSpoilers.add(reply.id)),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: palette.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: palette.outline.withValues(alpha: 0.6),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.visibility_off_outlined,
                                  size: 13.5,
                                  color: palette.textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '含剧透内容 · 点击查看',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    )
                  : SelectableText.rich(
                      TextSpan(
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: palette.textPrimary,
                        ),
                        children: [
                          TextSpan(
                            text: op.author,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          if (hasParentTag) ...[
                            TextSpan(
                              text: ' 回复 ',
                              style: TextStyle(color: palette.textSecondary),
                            ),
                            TextSpan(
                              text: '@${op.parentAuthor}',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: palette.primary,
                              ),
                            ),
                          ],
                          TextSpan(
                            text: '：',
                            style: TextStyle(color: palette.textSecondary),
                          ),
                          if (op.text.isNotEmpty)
                            mentionSpan(op, palette.primary),
                          if (op.isEdited)
                            TextSpan(
                              text: ' (已编辑)',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: palette.textSecondary,
                              ),
                            ),
                          if (reply.pending)
                            TextSpan(
                              text: ' · 发送中',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: palette.warning,
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
            if (isMine && !isEditing)
              if (widget.deletingIds.contains(reply.id))
                Padding(
                  key: ValueKey('comment-deleting-${reply.id}'),
                  padding: const EdgeInsets.fromLTRB(8, 2, 2, 1),
                  child: CommentInlineSpinner(
                    size: 14,
                    color: palette.error,
                    strokeWidth: 1.7,
                  ),
                )
              else
                PopupMenuButton<String>(
                  key: ValueKey('comment-menu-${reply.id}'),
                  tooltip: '更多操作',
                  popUpAnimationStyle: AppMotion.menuStyle(context),
                  position: PopupMenuPosition.under,
                  offset: const Offset(0, 4),
                  padding: EdgeInsets.zero,
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'edit',
                      height: 40,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: palette.textPrimary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '编辑正文',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: palette.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      height: 40,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.delete_outline_rounded,
                            size: 16,
                            color: palette.error,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '删除回复',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: palette.error,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  onSelected: (choice) {
                    if (choice == 'edit') {
                      _beginEditReply(reply);
                    } else if (choice == 'delete') {
                      unawaited(widget.onDelete(reply));
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 1, 2, 1),
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: 16.5,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
          ],
        ),
        if (!isEditing && !hiddenSpoiler && op.media.isNotEmpty) ...[
          const SizedBox(height: 6),
          CommunityMediaGrid(
            media: op.media,
            mediaService: service.media,
            compact: true,
            thumbBuilder: widget.thumbBuilder,
          ),
        ],
        if (!isEditing) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                widget.formatTime(op.at),
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textSecondary.withValues(alpha: 0.85),
                ),
              ),
              _ReplyMiniAction(
                key: ValueKey('comment-like-${reply.id}'),
                selectedIcon: Icons.thumb_up_rounded,
                unselectedIcon: Icons.thumb_up_outlined,
                label: reply.likes > 0 ? '${reply.likes}' : null,
                tooltip: reply.likedByMe ? '取消点赞' : '赞',
                active: reply.likedByMe,
                loading: widget.votingButtons[reply.id] == CommentVote.like,
                motion166: true,
                activeColor: palette.primary,
                onTap:
                    service.canWrite &&
                        !widget.votingButtons.containsKey(reply.id) &&
                        !service.voteInFlight(reply.id)
                    ? () => unawaited(
                        widget.onVote(
                          reply,
                          reply.likedByMe ? CommentVote.none : CommentVote.like,
                        ),
                      )
                    : null,
              ),
              _ReplyDislikeBirdAction(
                key: ValueKey('comment-dislike-${reply.id}'),
                tooltip: reply.dislikedByMe ? '取消鄙视' : '鄙视',
                active: reply.dislikedByMe,
                loading: widget.votingButtons[reply.id] == CommentVote.dislike,
                onTap:
                    service.canWrite &&
                        !widget.votingButtons.containsKey(reply.id) &&
                        !service.voteInFlight(reply.id)
                    ? () => unawaited(
                        widget.onVote(
                          reply,
                          reply.dislikedByMe
                              ? CommentVote.none
                              : CommentVote.dislike,
                        ),
                      )
                    : null,
              ),
              if (service.canWrite)
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => widget.onStartReply(reply),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Text(
                      '回复',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _inlineEditReplyBox(BuildContext context, GameComment reply) {
    final palette = AppPalette.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _cancelEditReply,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            unawaited(_saveEditReply(reply)),
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: palette.inputSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.outline.withValues(alpha: 0.8)),
            ),
            child: TextField(
              key: ValueKey('comment-edit-input-${reply.id}'),
              controller: _editController,
              onChanged: (_) => unawaited(
                _editController.pick(
                  context,
                  widget.service,
                  widget.gameSlug,
                  widget.root.id,
                  () {},
                ),
              ),
              enabled: !_editSaving,
              minLines: 2,
              maxLines: 5,
              maxLength: 1000,
              buildCounter:
                  (
                    _, {
                    required currentLength,
                    required isFocused,
                    maxLength,
                  }) => null,
              style: TextStyle(fontSize: 13, color: palette.textPrimary),
              decoration: const InputDecoration(
                filled: false,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
              ),
            ),
          ),
          if (_editError != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _editError!,
                style: TextStyle(color: palette.error, fontSize: 12),
              ),
            ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _editSaving ? null : _cancelEditReply,
                style: TextButton.styleFrom(
                  foregroundColor: palette.textSecondary,
                  minimumSize: const Size(48, 30),
                ),
                child: const Text('取消', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: ValueKey('comment-edit-save-${reply.id}'),
                onPressed: _editSaving
                    ? null
                    : () => unawaited(_saveEditReply(reply)),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.primary,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: _editSaving
                      ? palette.primary
                      : palette.primary.withValues(alpha: 0.4),
                  disabledForegroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  minimumSize: const Size(58, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                child: CommentSubmitButtonContent(
                  label: '保存',
                  loading: _editSaving,
                  fontSize: 12,
                  spinnerSize: 13,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Exact Figure 3 single-row inline reply bar directly inside the warm reply block:
  ///   回复 @阿哲                                              取消
  ///   [ 写下你的回复…                 ]  [ 😊 ]  [ 📷 ]  [ 发送 ]
}

class _ReplyMiniAction extends StatelessWidget {
  const _ReplyMiniAction({
    super.key,
    required this.selectedIcon,
    required this.unselectedIcon,
    required this.tooltip,
    required this.active,
    required this.loading,
    required this.activeColor,
    required this.onTap,
    this.motion166 = false,
    this.label,
  });

  final IconData selectedIcon;
  final IconData unselectedIcon;
  final String tooltip;
  final bool active;
  final bool loading;
  final Color activeColor;
  final VoidCallback? onTap;
  final bool motion166;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final fg = active ? activeColor : palette.textSecondary;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? activeColor.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CommentVoteIconSlot(
                  loading: loading,
                  selected: active,
                  selectedIcon: selectedIcon,
                  unselectedIcon: unselectedIcon,
                  color: fg,
                  spinnerColor: activeColor,
                  size: 14,
                  motion166: motion166,
                ),
                if (label != null) ...[
                  const SizedBox(width: 3),
                  Text(
                    label!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: fg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReplyDislikeBirdAction extends StatelessWidget {
  const _ReplyDislikeBirdAction({
    super.key,
    required this.tooltip,
    required this.active,
    required this.loading,
    required this.onTap,
  });

  final String tooltip;
  final bool active;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? palette.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            child: CommentDislikeBirdSlot(
              loading: loading,
              selected: active,
              spinnerColor: palette.primary,
              size: 15.5,
            ),
          ),
        ),
      ),
    );
  }
}
