import 'comment_mentions.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:readmore/readmore.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/color_scheme_option.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/game_comments_service.dart';
import '../community/community_media_grid.dart';
import '../community/community_media_uploader.dart';
import 'comment_action_feedback.dart';
import 'comment_reply_thread.dart';

/// Root comment card aligned 1:1 with the v3 HTML preview:
/// - Clean author header with inline timestamp, optional pinned/rating/spoiler/(已编辑)
///   badges, and subtle author-only `⋯` menu.
/// - Bottom action bar strictly matches the preview pills:
///   bordered rounded-full Like pill + bordered rounded-full Dislike pill (no public count)
///   + subtle Reply pill.
/// - Inline edit locks rating & original photos; embedded Bilibili-style nested replies.
class CommentCard extends StatefulWidget {
  const CommentCard({
    super.key,
    required this.service,
    required this.gameSlug,
    required this.comment,
    required this.preview,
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
    this.onOpenAllReplies,
  });

  final GameCommentsService service;
  final String gameSlug;
  final GameComment comment;
  final bool preview;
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
  final VoidCallback? onOpenAllReplies;

  @override
  State<CommentCard> createState() => _CommentCardState();
}

class _CommentCardState extends State<CommentCard> {
  bool _editing = false;
  bool _savingEdit = false;
  bool _spoilerRevealed = false;
  bool _editSpoiler = false;
  String? _editError;
  final _editController = MentionController();
  final _editFocus = FocusNode();

  @override
  void dispose() {
    _editController.dispose();
    _editFocus.dispose();
    super.dispose();
  }

  void _startEdit() {
    setState(() {
      _editing = true;
      _editController.restore(
        widget.comment.operation.text,
        widget.comment.operation.mentions,
      );
      _editSpoiler = widget.comment.operation.isSpoiler;
      _editError = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editFocus.requestFocus();
    });
  }

  void _cancelEdit() {
    setState(() {
      _editing = false;
      _editError = null;
    });
  }

  Future<void> _saveEdit() async {
    if (_savingEdit) return;
    final trimmed = _editController.text.trim();
    if (trimmed.isEmpty && widget.comment.operation.media.isEmpty) {
      setState(() => _editError = '评论正文不能为空');
      return;
    }
    setState(() {
      _savingEdit = true;
      _editError = null;
    });
    try {
      await widget.onEditSaved(
        widget.comment,
        trimmed,
        _editSpoiler,
        _editController.trimmed,
      );
      if (mounted) {
        setState(() => _editing = false);
      }
    } catch (failure) {
      if (mounted) {
        setState(
          () => _editError = failure is StateError
              ? failure.message.toString()
              : '保存失败，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _savingEdit = false);
    }
  }

  String _avatarInitial(String author) {
    final trimmed = author.trim();
    if (trimmed.isEmpty) return '玩';
    return trimmed.characters.first.toUpperCase();
  }

  Color _avatarBg(AppPalette palette, String seed) {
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

  bool _needsReadMore(String text) =>
      text.length > 140 || '\n'.allMatches(text).length >= 5;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final service = widget.service;
    final comment = widget.comment;
    final op = comment.operation;
    final isMine = !comment.deleted && op.uid == service.uid;
    final spoilerHidden =
        !comment.deleted && op.isSpoiler && !_spoilerRevealed && !_editing;

    final compact = MediaQuery.sizeOf(context).width < 560;
    return Container(
      key: ValueKey('comment-${comment.id}'),
      padding: EdgeInsets.symmetric(vertical: compact ? 15 : 17),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: palette.outline.withValues(alpha: 0.32)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: compact ? 16 : 19,
            backgroundColor: comment.deleted
                ? palette.surfaceContainer
                : _avatarBg(palette, op.author),
            foregroundColor: comment.deleted
                ? palette.textSecondary
                : Colors.white,
            child: comment.deleted
                ? Icon(Icons.person_outline_rounded, size: compact ? 16 : 18)
                : Text(
                    _avatarInitial(op.author),
                    style: TextStyle(
                      fontSize: compact ? 12.5 : 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
          SizedBox(width: compact ? 10 : 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              comment.deleted ? '已删除评论' : op.author,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: comment.deleted
                                    ? palette.textSecondary
                                    : palette.textPrimary,
                              ),
                            ),
                            if (!comment.deleted && op.isPinned)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.secondaryContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '置顶',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: palette.secondary,
                                  ),
                                ),
                              ),
                            if (!comment.deleted && op.rating != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.primaryContainer,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.star_rounded,
                                      size: 12.5,
                                      color: palette.primary,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      '${op.rating} 分',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: palette.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (!comment.deleted && op.isSpoiler)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.surfaceContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '含剧透',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ),
                            if (!comment.deleted && op.isEdited)
                              Text(
                                '已编辑',
                                key: ValueKey('comment-edited-${comment.id}'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: palette.textSecondary.withValues(
                                    alpha: 0.8,
                                  ),
                                ),
                              ),
                            if (comment.pending &&
                                service.loading &&
                                !service.issues.any(
                                  (issue) => issue.id == comment.id,
                                ))
                              Text(
                                '发送中',
                                style: TextStyle(
                                  color: palette.warning,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (isMine && !_editing && !comment.pending)
                      if (widget.deletingIds.contains(comment.id))
                        Padding(
                          key: ValueKey('comment-deleting-${comment.id}'),
                          padding: const EdgeInsets.fromLTRB(8, 3, 3, 2),
                          child: CommentInlineSpinner(
                            size: 15,
                            color: palette.error,
                            strokeWidth: 1.75,
                          ),
                        )
                      else
                        PopupMenuButton<String>(
                          key: ValueKey('comment-menu-${comment.id}'),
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
                                    '删除评论',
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
                              _startEdit();
                            } else if (choice == 'delete') {
                              unawaited(widget.onDelete(comment));
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
                            child: Icon(
                              Icons.more_horiz_rounded,
                              size: 18,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_editing)
                  _buildInlineEditor(context)
                else if (comment.deleted)
                  SelectableText(
                    '该评论已被作者删除，下方讨论保留。',
                    style: TextStyle(
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                      color: palette.textSecondary,
                      height: 1.5,
                    ),
                  )
                else if (spoilerHidden)
                  _buildSpoilerMask(context)
                else ...[
                  if (op.text.isNotEmpty) _buildBodyText(context, op.text),
                  if (op.media.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    CommunityMediaGrid(
                      media: op.media,
                      mediaService: service.media,
                      thumbBuilder: widget.thumbBuilder,
                    ),
                  ],
                ],
                if (!comment.deleted && !_editing) ...[
                  const SizedBox(height: 12),
                  _buildActionRow(context),
                ],
                if (!widget.preview)
                  CommentReplyThread(
                    service: service,
                    gameSlug: widget.gameSlug,
                    root: comment,
                    replyTarget: widget.replyTarget,
                    onStartReply: widget.onStartReply,
                    onCloseReply: widget.onCloseReply,
                    onVote: widget.onVote,
                    onDelete: widget.onDelete,
                    onEditSaved: widget.onEditSaved,
                    votingButtons: widget.votingButtons,
                    deletingIds: widget.deletingIds,
                    formatTime: widget.formatTime,
                    imagePicker: widget.imagePicker,
                    thumbBuilder: widget.thumbBuilder,
                  )
                else if (comment.replyCount > 0 ||
                    comment.previewReplies.isNotEmpty)
                  _buildPreviewRepliesLink(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBodyText(BuildContext context, String text) {
    final palette = AppPalette.of(context);
    final style = TextStyle(
      fontSize: 14,
      height: 1.6,
      color: palette.textPrimary,
    );
    if (widget.comment.operation.mentions.isNotEmpty) {
      return SelectableText.rich(
        mentionSpan(widget.comment.operation, palette.primary, style: style),
      );
    }
    if (_needsReadMore(text)) {
      return ReadMoreText(
        text,
        trimMode: TrimMode.Line,
        trimLines: 5,
        trimCollapsedText: ' 展开全文',
        trimExpandedText: ' 收起',
        style: style,
        moreStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: palette.primary,
        ),
        lessStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: palette.primary,
        ),
      );
    }
    return SelectableText(text, style: style);
  }

  Widget _buildSpoilerMask(BuildContext context) {
    final palette = AppPalette.of(context);
    Widget blurredBar(double factor) => FractionallySizedBox(
      widthFactor: factor,
      alignment: Alignment.centerLeft,
      child: Container(
        height: 10,
        decoration: BoxDecoration(
          color: palette.outline.withValues(alpha: 0.32),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: palette.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    blurredBar(0.92),
                    const SizedBox(height: 8),
                    blurredBar(0.76),
                    const SizedBox(height: 8),
                    blurredBar(0.54),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Material(
                color: palette.surface,
                shape: StadiumBorder(
                  side: BorderSide(
                    color: palette.outline.withValues(alpha: 0.75),
                  ),
                ),
                elevation: 1,
                shadowColor: palette.shadow.withValues(alpha: 0.12),
                child: InkWell(
                  key: ValueKey('comment-spoiler-${widget.comment.id}'),
                  customBorder: const StadiumBorder(),
                  onTap: () => setState(() => _spoilerRevealed = true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.visibility_outlined,
                          size: 15,
                          color: palette.primary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '含策略剧透 · 点击查看内容',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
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
        ),
      ),
    );
  }

  Widget _buildInlineEditor(BuildContext context) {
    final palette = AppPalette.of(context);
    final rating = widget.comment.operation.rating;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _cancelEdit,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            unawaited(_saveEdit()),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            unawaited(_saveEdit()),
      },
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: palette.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: palette.inputSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: palette.outline.withValues(alpha: 0.75),
                ),
              ),
              child: TextField(
                key: ValueKey('comment-edit-input-${widget.comment.id}'),
                controller: _editController,
                onChanged: (_) => unawaited(
                  _editController.pick(
                    context,
                    widget.service,
                    widget.gameSlug,
                    widget.comment.id,
                    () {},
                  ),
                ),
                focusNode: _editFocus,
                enabled: !_savingEdit,
                minLines: 2,
                maxLines: 6,
                maxLength: 1000,
                buildCounter:
                    (
                      _, {
                      required currentLength,
                      required isFocused,
                      maxLength,
                    }) => null,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: palette.textPrimary,
                ),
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
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _editError!,
                  style: TextStyle(color: palette.error, fontSize: 12),
                ),
              ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: Checkbox(
                            value: _editSpoiler,
                            visualDensity: VisualDensity.compact,
                            onChanged: _savingEdit
                                ? null
                                : (v) =>
                                      setState(() => _editSpoiler = v ?? false),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '剧透折叠',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '·',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary.withValues(alpha: 0.6),
                      ),
                    ),
                    Text(
                      rating != null
                          ? '原评分 ★ $rating 分 · 评分与配图已锁定'
                          : '评分与配图已锁定',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      key: ValueKey('comment-edit-cancel-${widget.comment.id}'),
                      onPressed: _savingEdit ? null : _cancelEdit,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: palette.surface,
                        foregroundColor: palette.textSecondary,
                        side: BorderSide(
                          color: palette.outline.withValues(alpha: 0.75),
                        ),
                        shape: const StadiumBorder(),
                        minimumSize: const Size(56, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('取消', style: TextStyle(fontSize: 12.5)),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: ValueKey('comment-edit-save-${widget.comment.id}'),
                      onPressed: _savingEdit
                          ? null
                          : () => unawaited(_saveEdit()),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.primary,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: _savingEdit
                            ? palette.primary
                            : palette.primary.withValues(alpha: 0.4),
                        disabledForegroundColor: Colors.white,
                        shape: const StadiumBorder(),
                        minimumSize: const Size(74, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: CommentSubmitButtonContent(
                        label: '保存修改',
                        loading: _savingEdit,
                        fontSize: 12.5,
                        spinnerSize: 14,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Clean Bilibili-style flat footer action line:
  /// `2 小时前   👍 24   👎 [已踩]   💬 3 回复`
  Widget _buildActionRow(BuildContext context) {
    final palette = AppPalette.of(context);
    final service = widget.service;
    final comment = widget.comment;
    final votingButton = widget.votingButtons[comment.id];
    final voteBusy = votingButton != null || service.voteInFlight(comment.id);
    final likeLoading = votingButton == CommentVote.like;
    final dislikeLoading = votingButton == CommentVote.dislike;

    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          widget.formatTime(comment.operation.at),
          style: TextStyle(
            fontSize: 12,
            color: palette.textSecondary.withValues(alpha: 0.82),
          ),
        ),
        _CommentActionPill(
          key: ValueKey('comment-like-${comment.id}'),
          tooltip: comment.likedByMe ? '取消点赞' : '赞',
          bordered: false,
          active: comment.likedByMe,
          activeBackground: palette.primaryContainer.withValues(alpha: 0.65),
          activeBorder: Colors.transparent,
          activeForeground: palette.primary,
          onTap: service.canWrite && !voteBusy
              ? () => unawaited(
                  widget.onVote(
                    comment,
                    comment.likedByMe ? CommentVote.none : CommentVote.like,
                  ),
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CommentVoteIconSlot(
                loading: likeLoading,
                selected: comment.likedByMe,
                color: comment.likedByMe
                    ? palette.primary
                    : palette.textSecondary,
                spinnerColor: palette.primary,
                size: 15,
                motion166: true,
                selectedIcon: Icons.thumb_up_rounded,
                unselectedIcon: Icons.thumb_up_outlined,
              ),
              const SizedBox(width: 5),
              DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: comment.likedByMe
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: comment.likedByMe
                      ? palette.primary
                      : palette.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                child: palette.scheme == ColorSchemeOption.warmwoodStudy
                    ? CommentLikeCount(
                        value: comment.likes,
                        selected: comment.likedByMe,
                      )
                    : Text('${comment.likes}'),
              ),
            ],
          ),
        ),
        _CommentActionPill(
          key: ValueKey('comment-dislike-${comment.id}'),
          tooltip: comment.dislikedByMe ? '取消鄙视' : '鄙视',
          bordered: false,
          active: comment.dislikedByMe,
          activeBackground: palette.primaryContainer.withValues(alpha: 0.65),
          activeBorder: Colors.transparent,
          activeForeground: palette.primary,
          onTap: service.canWrite && !voteBusy
              ? () => unawaited(
                  widget.onVote(
                    comment,
                    comment.dislikedByMe
                        ? CommentVote.none
                        : CommentVote.dislike,
                  ),
                )
              : null,
          child: CommentDislikeBirdSlot(
            loading: dislikeLoading,
            selected: comment.dislikedByMe,
            spinnerColor: palette.primary,
            size: 16.5,
          ),
        ),
        _CommentActionPill(
          key: ValueKey('comment-reply-${comment.id}'),
          tooltip: '回复评论',
          bordered: false,
          active: false,
          activeBackground: palette.surfaceContainer,
          activeBorder: Colors.transparent,
          activeForeground: palette.textSecondary,
          onTap: service.canWrite ? () => widget.onStartReply(comment) : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.sms_outlined, size: 15, color: palette.textSecondary),
              const SizedBox(width: 5),
              Text(
                comment.replyCount > 0 ? '${comment.replyCount} 回复' : '回复',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewRepliesLink(BuildContext context) {
    final palette = AppPalette.of(context);
    final comment = widget.comment;
    final count = comment.replyCount > comment.previewReplies.length
        ? comment.replyCount
        : comment.previewReplies.length;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: palette.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: widget.onOpenAllReplies,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final reply in comment.previewReplies.take(2))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: reply.operation.author,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                          TextSpan(
                            text:
                                '：${reply.operation.text.isEmpty ? '[图片]' : reply.operation.text}',
                            style: TextStyle(color: palette.textSecondary),
                          ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, height: 1.45),
                    ),
                  ),
                Text(
                  '展开全部 $count 条回复 ▾',
                  style: TextStyle(
                    color: palette.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CommentActionPill extends StatelessWidget {
  const _CommentActionPill({
    super.key,
    required this.tooltip,
    required this.active,
    required this.activeBackground,
    required this.activeBorder,
    required this.activeForeground,
    required this.onTap,
    required this.child,
    this.bordered = true,
  });

  final String tooltip;
  final bool active;
  final bool bordered;
  final Color activeBackground;
  final Color activeBorder;
  final Color activeForeground;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final bg = active ? activeBackground : Colors.transparent;
    final side = bordered
        ? BorderSide(
            color: active
                ? activeBorder
                : palette.outline.withValues(alpha: 0.8),
          )
        : BorderSide.none;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: bg,
        shape: bordered
            ? StadiumBorder(side: side)
            : RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        child: InkWell(
          customBorder: bordered
              ? const StadiumBorder()
              : RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          hoverColor: palette.secondary.withValues(alpha: 0.08),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: bordered ? 30 : 26,
              minWidth: bordered ? 38 : 28,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: bordered ? 11 : 6,
                vertical: bordered ? 5 : 3,
              ),
              child: Center(widthFactor: 1, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Animated numeric counter for warmwood like count transitions.
class CommentLikeCount extends StatefulWidget {
  const CommentLikeCount({
    super.key,
    required this.value,
    required this.selected,
  });
  final int value;
  final bool selected;

  @override
  State<CommentLikeCount> createState() => _CommentLikeCountState();
}

class _CommentLikeCountState extends State<CommentLikeCount>
    with SingleTickerProviderStateMixin {
  late int previous = widget.value;
  late bool previousSelected = widget.selected;
  late final AnimationController motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 350),
    value: 1,
  );

  @override
  void didUpdateWidget(covariant CommentLikeCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        oldWidget.selected != widget.selected) {
      previous = oldWidget.value;
      previousSelected = oldWidget.selected;
      if (AppMotion.reduced(context)) {
        motion.value = 1;
      } else {
        motion.forward(from: 0);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) motion.value = 1;
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final defaultStyle = DefaultTextStyle.of(context).style;
    Color color(bool selected) =>
        selected ? palette.primary : palette.textSecondary;
    return Semantics(
      label: '${widget.value}',
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: motion,
          builder: (context, _) {
            final f = Curves.easeOutCubic.transform(
              ((motion.value * .35 - .05) / .3).clamp(0.0, 1.0),
            );
            final direction = widget.selected ? -1.0 : 1.0;
            return ClipRect(
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Opacity(
                    opacity: 0,
                    child: Text(
                      '${widget.value > previous ? widget.value : previous}',
                      style: defaultStyle,
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(0, 26 * f * direction),
                    child: Text(
                      '$previous',
                      style: defaultStyle.copyWith(
                        color: color(previousSelected),
                      ),
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(0, 26 * (f - 1) * direction),
                    child: Text(
                      '${widget.value}',
                      style: defaultStyle.copyWith(
                        color: color(widget.selected),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
