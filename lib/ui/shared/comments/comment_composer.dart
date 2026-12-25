import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/color_scheme_option.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/community_media_service.dart';
import '../../../features/community/services/game_comments_service.dart';
import '../app_failure_notice.dart';
import '../community/community_emoji_catalog.dart';
import '../community/community_emoji_font.dart';
import '../community/community_emoji_picker.dart';
import '../community/community_media_uploader.dart';
import 'comment_action_feedback.dart';
import 'comment_mentions.dart';

/// Bilibili-inspired lightweight comment composer:
/// - Desktop / narrow Web (>= 560px): two-stage inline composer (compact idle
///   single-line bar with avatar -> smooth focus expansion with minimal icon
///   toolbar, compact inline stars, emoji popover, and on-demand photo strip;
///   collapses cleanly when blurred empty).
/// - Mobile (< 560px): ultra-light keyboard-docked sheet with zero form header
///   chrome, zero empty photo brick, and a single compact tool row.
class CommentComposer extends StatefulWidget {
  const CommentComposer({
    super.key,
    required this.service,
    required this.game,
    this.gameTitle,
    this.reply,
    this.mobileSheet = false,
    this.inlineRootId,
    this.initialOpenEmoji = false,
    this.initialPickPhoto = false,
    this.imagePicker,
    required this.onSent,
    this.onCancel,
  });

  final GameCommentsService service;
  final String game;
  final String? gameTitle;
  final GameComment? reply;
  final bool mobileSheet;
  final String? inlineRootId;
  final bool initialOpenEmoji;
  final bool initialPickPhoto;
  final CommunityImagePicker? imagePicker;
  final ValueChanged<String> onSent;
  final VoidCallback? onCancel;

  @override
  State<CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<CommentComposer> {
  final _text = MentionController();
  final _focusNode = FocusNode();
  late final CommunityMediaUploadController _uploader =
      CommunityMediaUploadController(
        mediaService: widget.service.media,
        imagePicker: widget.imagePicker,
      );

  String _id = GameCommentsService.newId();
  int? _rating;
  bool _isSpoiler = false;
  bool _ratingOpen = false;
  late bool _emojiOpen = widget.initialOpenEmoji;
  bool _ready = false,
      _sending = false,
      _sentSuccess = false,
      _enqueued = false;
  bool _attempted = false;
  bool _finishing = false;
  bool _loadingDraft = false, _asRoot = false, _recovered = false;
  bool _focused = false;
  bool _hovered = false;
  bool _expanded = false;
  String? _error;

  static const _quickEmojis = CommunityEmojiCatalog.quickRow;

  bool get _isRootPublish => widget.reply == null || _asRoot;

  bool get _hasDraftContent =>
      _text.text.trim().isNotEmpty ||
      !_uploader.isEmpty ||
      _rating != null ||
      _isSpoiler;

  bool _isExpandedFor(bool needsAction) =>
      _expanded ||
      _focused ||
      _emojiOpen ||
      _hasDraftContent ||
      _sending ||
      _enqueued ||
      widget.reply != null ||
      widget.onCancel != null ||
      needsAction;

  void _requestKeyboardFocus() {
    if (!mounted || _emojiOpen || _sending || _enqueued) return;
    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
    unawaited(
      SystemChannels.textInput
          .invokeMethod<void>('TextInput.show')
          .catchError((Object _) {}),
    );
  }

  void _hideKeyboard() {
    if (_focusNode.hasFocus) _focusNode.unfocus();
    unawaited(
      SystemChannels.textInput
          .invokeMethod<void>('TextInput.hide')
          .catchError((Object _) {}),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_confirmed);
    _uploader.addListener(_onMediaChanged);
    _focusNode.addListener(_onFocusChanged);
    unawaited(CommunityEmojiFontLoader.ensureLoaded());
    unawaited(_load());
    if (widget.inlineRootId != null ||
        (widget.mobileSheet &&
            !widget.initialOpenEmoji &&
            !widget.initialPickPhoto)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _requestKeyboardFocus();
      });
    }
    if (widget.mobileSheet && widget.initialPickPhoto) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _uploader.canAddMore) {
          unawaited(_uploader.pickAndUpload());
        }
      });
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final hasFocus = _focusNode.hasFocus;
    setState(() {
      _focused = hasFocus;
      if (hasFocus) {
        _expanded = true;
      }
    });
  }

  void _collapseIfEmpty() {
    if (!mounted) return;
    final needsAction = widget.service.issues.any((issue) => issue.id == _id);
    if (_focusNode.hasFocus) _focusNode.unfocus();
    if (!_hasDraftContent &&
        !_sending &&
        !_enqueued &&
        widget.reply == null &&
        widget.onCancel == null &&
        !needsAction) {
      if (_expanded || _emojiOpen) {
        setState(() {
          _expanded = false;
          _emojiOpen = false;
        });
      }
    } else if (_emojiOpen) {
      setState(() => _emojiOpen = false);
    }
  }

  void _onMediaChanged() {
    if (!mounted) return;
    setState(() {
      if (!_uploader.hasFailed) _error = null;
      if (!_uploader.isEmpty) _expanded = true;
    });
    if (_ready && !_loadingDraft && !_enqueued && !_sending && !_finishing) {
      _markEdited();
      unawaited(
        _persist().catchError((Object _) {
          if (mounted) setState(() => _error = '草稿未保存，请重试');
        }),
      );
    }
  }

  void _confirmed() {
    if (mounted &&
        _ready &&
        _enqueued &&
        !_sending &&
        widget.service.wasWithdrawn(_id)) {
      unawaited(_load());
      return;
    }
    if (mounted &&
        _ready &&
        _enqueued &&
        !_sending &&
        !_finishing &&
        !widget.service.pendingIds.contains(_id) &&
        !widget.service.wasWithdrawn(_id)) {
      unawaited(
        _finishSent().catchError((Object _) {
          if (mounted) setState(() => _error = '评论已发送，草稿清理未完成，请重试');
        }),
      );
    }
  }

  Future<void> _finishSent() async {
    if (_finishing) return;
    _finishing = true;
    try {
      final sent = _id;

      if (!mounted) return;
      if (!AppMotion.reduced(context)) {
        setState(() {
          _sending = false;
          _sentSuccess = true;
        });
        await Future<void>.delayed(const Duration(milliseconds: 240));
        if (!mounted) return;
      }
      setState(() {
        _text.clear();
        _attempted = false;
        _rating = null;
        _ratingOpen = false;
        _isSpoiler = false;
        _emojiOpen = false;
        _expanded = false;
        _sentSuccess = false;
        _id = GameCommentsService.newId();
        _enqueued = false;
        _asRoot = false;
        _recovered = false;
        _error = null;
      });
      _uploader.clear();
      if (AppPalette.of(context).scheme == ColorSchemeOption.warmwoodStudy) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(_isRootPublish ? '评论已发布' : '回复已发布'),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 3),
            ),
          );
      }
      widget.onSent(sent);
    } finally {
      _finishing = false;
    }
  }

  Future<void> _load() async {
    if (_loadingDraft) return;
    _loadingDraft = true;
    try {
      final draft = await widget.service.readDraft(
        widget.game,
        widget.reply?.id,
      );
      if (!mounted) return;
      if (draft != null) {
        _text.restore(
          draft['text'] as String? ?? '',
          CommentMention.parse(draft['mentions']),
        );
        _id = draft['id'] as String? ?? GameCommentsService.newId();
        _rating = (draft['rating'] as num?)?.toInt();
        _isSpoiler = draft['isSpoiler'] == true;
        _asRoot = draft['asRoot'] as bool? ?? false;
        _recovered = draft['recovered'] as bool? ?? false;
        _attempted = draft['attempted'] == true;
        _enqueued = widget.service.pendingIds.contains(_id);
        final rawMedia = draft['media'];
        if (rawMedia is List) {
          final restored = [
            for (final item in rawMedia.whereType<Map<String, dynamic>>())
              CommentMedia.fromJson(item),
          ];
          _uploader.restore(restored);
        }
        if (_hasDraftContent || _enqueued) {
          _expanded = true;
        }
      }
      setState(() => _ready = true);
      _confirmed();
      if ((widget.mobileSheet &&
              !widget.initialOpenEmoji &&
              !widget.initialPickPhoto) ||
          widget.inlineRootId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _requestKeyboardFocus();
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '草稿读取未完成，请重试');
    } finally {
      _loadingDraft = false;
    }
  }

  Future<void> _persist() =>
      widget.service.saveDraft(widget.game, widget.reply?.id, {
        'id': _id,
        'text': _text.text,
        'mentions': [for (final m in _text.mentions) m.toJson()],
        'rating': _rating,
        'media': [for (final item in _uploader.uploadedMedia) item.toJson()],
        'isSpoiler': _isSpoiler,
        'enqueued': _enqueued,
        'attempted': _attempted,
        'asRoot': _asRoot,
        'recovered': _recovered,
      });

  void _markEdited() {
    if (!_attempted) return;
    _attempted = false;
    _id = GameCommentsService.newId();
  }

  void _textChanged(String _) {
    _edited();
    unawaited(
      _text.pick(
        context,
        widget.service,
        widget.game,
        widget.inlineRootId ?? widget.reply?.operation.root ?? widget.reply?.id,
        _edited,
      ),
    );
  }

  void _edited() {
    _markEdited();
    if (mounted) setState(() => _error = null);
    unawaited(
      _persist().catchError((Object _) {
        if (mounted) setState(() => _error = '草稿未保存，请重试');
      }),
    );
  }

  bool get _canSubmit {
    final hasContent =
        _text.text.trim().isNotEmpty || _uploader.uploadedMedia.isNotEmpty;
    return _ready &&
        !_sending &&
        widget.service.canWrite &&
        hasContent &&
        !_uploader.hasUploading &&
        !_uploader.hasFailed;
  }

  String _friendlyFailureReason(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '发送失败，请稍后重试';
    if (raw.contains('本机内容已保留') || raw == '发送未完成，请重试') {
      return '发送失败，请检查网络后重试';
    }
    return raw.replaceFirst(RegExp(r'[。！!]$'), '');
  }

  Future<void> _send() async {
    if (!_ready || _sending) return;
    if (_uploader.hasUploading) {
      setState(() => _error = '图片正在上传中，请稍候');
      return;
    }
    if (_uploader.hasFailed) {
      setState(() => _error = '有图片上传失败，请重试或移除后再发布');
      return;
    }
    final uploaded = _uploader.uploadedMedia;
    if (_text.text.trim().isEmpty && uploaded.isEmpty) return;

    final sendingId = _id;
    setState(() {
      _sending = true;
      _error = null;
    });
    String? failureReason;
    var persisted = false;
    var applied = false;
    try {
      _attempted = true;
      await _persist();
      persisted = true;
      if (!mounted) return;
      await widget.service.publish(
        game: widget.game,
        text: _text.text,
        mentions: _text.trimmed,
        rating: _isRootPublish ? _rating : null,
        parent: _asRoot ? null : widget.reply?.id,
        media: uploaded,
        isSpoiler: _isSpoiler,
        operationId: sendingId,
        optimisticRow: false,
        draftParent: widget.reply?.id,
      );
      await widget.service.synchronize();
      if (!mounted) return;
      final succeeded =
          !widget.service.pendingIds.contains(sendingId) &&
          !widget.service.wasWithdrawn(sendingId);
      if (!succeeded) {
        final issue = widget.service.issues
            .where((issue) => issue.id == sendingId)
            .firstOrNull;
        failureReason = _friendlyFailureReason(
          issue?.message ?? widget.service.error,
        );
      } else {
        applied = true;
        await _finishSent();
      }
    } catch (failure) {
      failureReason = _friendlyFailureReason(
        failure is StateError ? failure.message.toString() : null,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (failureReason != null && mounted) {
      if (applied || !persisted) {
        setState(() => _error = applied ? '发送已确认，草稿清理失败，请重试' : '草稿未保存，请重试');
        return;
      }
      setState(() => _sending = true);
      try {
        await widget.service.deferPublish(
          sendingId,
          widget.game,
          widget.reply?.id,
        );
      } catch (_) {
        if (mounted) {
          setState(() {
            _enqueued = widget.service.pendingIds.contains(sendingId);
            _error = '发送记录保存失败，请重试';
          });
        }
        return;
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      if (!mounted) return;
      setState(() {
        _enqueued = widget.service.pendingIds.contains(sendingId);
        _expanded = true;
      });
      showAppFailureNotice(
        context,
        _enqueued ? failureReason : '$failureReason，内容已退回草稿',
      );
    }
  }

  Future<void> _recoverIssue() async {
    if (_sending || !_ready || !widget.service.canWrite) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.service.withdrawRejected(_id, asRoot: widget.reply != null);
      await _load();
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = failure is StateError
              ? failure.message.toString()
              : '草稿恢复未完成，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _insertEmoji(String emoji) {
    if (!_ready || _sending || _enqueued) return;
    insertEmojiAtSelection(_text, emoji, maxLength: 1000);
    _edited();
  }

  void _backspace() {
    if (!_ready || _sending || _enqueued) return;
    final text = _text.text;
    if (text.isEmpty) return;
    final chars = text.characters;
    _text.text = chars.skipLast(1).toString();
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    _edited();
  }

  String _selfInitial() {
    final name = widget.service.displayName().trim();
    if (name.isEmpty) return '我';
    return name.characters.first.toUpperCase();
  }

  @override
  void dispose() {
    widget.service.removeListener(_confirmed);
    _uploader.removeListener(_onMediaChanged);
    _uploader.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _text.dispose();
    super.dispose();
  }

  Widget _sendButton(
    BuildContext context,
    bool needsAction, {
    bool pill = false,
  }) {
    final palette = AppPalette.of(context);
    final busyOrDone = _sending || _sentSuccess;
    final canTap =
        !busyOrDone &&
        (needsAction ? (_ready && widget.service.canWrite) : _canSubmit);
    return FilledButton(
      key: const ValueKey('comment-send'),
      onPressed: canTap ? (needsAction ? _recoverIssue : _send) : null,
      style: FilledButton.styleFrom(
        backgroundColor: palette.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: busyOrDone
            ? palette.primary
            : palette.primary.withValues(alpha: 0.32),
        disabledForegroundColor: Colors.white,
        shape: const StadiumBorder(),
        minimumSize: Size(pill ? 62 : 66, pill ? 34 : 32),
        padding: EdgeInsets.symmetric(horizontal: pill ? 18 : 18, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        elevation: 0,
      ),
      child: CommentSubmitButtonContent(
        label: needsAction
            ? '修改'
            : _enqueued
            ? '重试发送'
            : '发布',
        loading: _sending,
        succeeded: _sentSuccess,
        fontSize: 13.5,
        spinnerSize: 14.5,
      ),
    );
  }

  Widget _borderlessStarInline(BuildContext context, bool editable) {
    return CommentStarRating(
      value: _rating,
      iconSize: 17,
      compactLabel: true,
      onChanged: !editable
          ? null
          : (value) {
              setState(() => _rating = value);
              _edited();
            },
    );
  }

  Widget _spoilerToggle(BuildContext context, bool editable, {String? label}) {
    return _MinimalIconAction(
      key: const ValueKey('comment-spoiler-toggle'),
      icon: CommentMinimalIconKind.spoiler,
      tooltip: _isSpoiler ? '取消剧透折叠' : '标记剧透折叠',
      active: _isSpoiler,
      label: label ?? (_isSpoiler ? '剧透' : null),
      size: label != null ? 19 : 22,
      onTap: !editable
          ? null
          : () {
              setState(() => _isSpoiler = !_isSpoiler);
              _edited();
            },
    );
  }

  Widget _quickEmojiRow(BuildContext context, bool editable) {
    final palette = AppPalette.of(context);
    return Padding(
      key: const ValueKey('comment-quick-emoji-bar'),
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: MediaQuery.withNoTextScaling(
        child: ValueListenableBuilder<CommunityEmojiFontState>(
          valueListenable: CommunityEmojiFontLoader.state,
          builder: (context, fontState, _) {
            final ready = fontState == CommunityEmojiFontState.ready;
            final dotColor = palette.outline.withValues(alpha: 0.28);
            return AnimatedSwitcher(
              duration: AppMotion.duration(context, AppMotion.content),
              child: !ready
                  ? Row(
                      key: const ValueKey('comment-quick-emoji-skeleton'),
                      children: [
                        for (var i = 0; i < _quickEmojis.length; i++)
                          Expanded(
                            child: SizedBox(
                              height: 38,
                              child: Center(
                                child: Container(
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    color: dotColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  : Row(
                      key: const ValueKey('comment-quick-emoji-ready'),
                      children: [
                        for (final emoji in _quickEmojis)
                          Expanded(
                            child: Material(
                              type: MaterialType.transparency,
                              child: InkWell(
                                key: ValueKey('quick-emoji-$emoji'),
                                customBorder: const CircleBorder(),
                                splashColor: palette.primary.withValues(
                                  alpha: 0.12,
                                ),
                                highlightColor: palette.primary.withValues(
                                  alpha: 0.08,
                                ),
                                onTap: !editable
                                    ? null
                                    : () => _insertEmoji(emoji),
                                child: SizedBox(
                                  height: 38,
                                  child: Center(
                                    child: Text(
                                      emoji,
                                      style: const TextStyle(
                                        fontSize: 23,
                                        height: 1.15,
                                        fontFamilyFallback:
                                            kCommunityEmojiFontFallback,
                                      ),
                                    ),
                                  ),
                                ),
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

  @override
  Widget build(BuildContext context) {
    final needsAction = widget.service.issues.any((issue) => issue.id == _id);
    if (widget.inlineRootId != null && !_enqueued && !_recovered) {
      return _inlineReplyComposer(context);
    }
    if (widget.mobileSheet) {
      return _buildMobileDock(context, needsAction);
    }
    return _buildInlineComposer(context, needsAction);
  }

  Widget _buildInlineComposer(BuildContext context, bool needsAction) {
    final palette = AppPalette.of(context);
    final editable = _ready && !_sending && !_enqueued;
    final expanded = _isExpandedFor(needsAction);
    final titleHint = widget.gameTitle != null
        ? '聊聊你的《${widget.gameTitle}》体验、策略心得或开箱感受…'
        : '聊聊你的桌游体验、策略心得或开箱感受…';

    final idleBg = Color.alphaBlend(
      palette.secondary.withValues(alpha: _hovered ? 0.06 : 0.02),
      palette.surfaceContainer,
    );

    return TapRegion(
      onTapOutside: (_) => _collapseIfEmpty(),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: CircleAvatar(
                radius: 19,
                backgroundColor: palette.primary,
                foregroundColor: Colors.white,
                child: Text(
                  _selfInitial(),
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.reply != null || widget.onCancel != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.reply != null
                                  ? (_asRoot
                                        ? '改发为新评论'
                                        : '回复 ${widget.reply!.operation.author}')
                                  : '追加一条新评论',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                          if (widget.onCancel != null)
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: widget.onCancel,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                child: Text(
                                  '收起',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (widget.reply != null && _recovered && !_enqueued)
                    CheckboxListTile(
                      value: _asRoot,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('作为新评论发布'),
                      onChanged: !editable
                          ? null
                          : (value) {
                              setState(() => _asRoot = value ?? false);
                              _edited();
                            },
                    ),
                  MouseRegion(
                    onEnter: (_) => setState(() => _hovered = true),
                    onExit: (_) => setState(() => _hovered = false),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      decoration: BoxDecoration(
                        color: expanded ? palette.surface : idleBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: expanded
                              ? palette.primary.withValues(alpha: 0.55)
                              : _hovered
                              ? palette.outline.withValues(alpha: 0.55)
                              : Colors.transparent,
                          width: 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              14,
                              expanded ? 11 : 12,
                              14,
                              expanded ? 10 : 12,
                            ),
                            child: CallbackShortcuts(
                              bindings: {
                                const SingleActivator(
                                  LogicalKeyboardKey.enter,
                                  control: true,
                                ): () {
                                  if (_canSubmit) unawaited(_send());
                                },
                                const SingleActivator(
                                  LogicalKeyboardKey.enter,
                                  meta: true,
                                ): () {
                                  if (_canSubmit) unawaited(_send());
                                },
                              },
                              child: TextField(
                                key: const ValueKey('comment-input'),
                                controller: _text,
                                focusNode: _focusNode,
                                enabled: editable,
                                onTap: () {
                                  if (!_expanded) {
                                    setState(() => _expanded = true);
                                  }
                                },
                                onChanged: _textChanged,
                                minLines: expanded ? 3 : 1,
                                maxLines: expanded ? 6 : 1,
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
                                  height: 1.55,
                                  color: palette.textPrimary,
                                ),
                                decoration: InputDecoration(
                                  hintText: _isRootPublish
                                      ? titleHint
                                      : '写下你的回复…（支持图文）',
                                  hintStyle: TextStyle(
                                    color: palette.textSecondary.withValues(
                                      alpha: 0.68,
                                    ),
                                    fontSize: 13.5,
                                  ),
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
                          ),
                          ListenableBuilder(
                            listenable: _uploader,
                            builder: (context, _) {
                              if (_uploader.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  0,
                                  14,
                                  11,
                                ),
                                child: CommunityMediaUploadStrip(
                                  controller: _uploader,
                                  enabled: editable,
                                  tileSize: 58,
                                  showAddTile: true,
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: !expanded
                        ? const SizedBox.shrink()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 9),
                                child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 12,
                                      runSpacing: 6,
                                      children: [
                                        if (_isRootPublish)
                                          _borderlessStarInline(
                                            context,
                                            editable,
                                          ),
                                        _MinimalIconAction(
                                          key: const ValueKey(
                                            'comment-emoji-toggle',
                                          ),
                                          icon: CommentMinimalIconKind.emoji,
                                          tooltip: '插入表情',
                                          active: _emojiOpen,
                                          size: 20,
                                          onTap: !editable
                                              ? null
                                              : () => setState(
                                                  () =>
                                                      _emojiOpen = !_emojiOpen,
                                                ),
                                        ),
                                        ListenableBuilder(
                                          listenable: _uploader,
                                          builder: (context, _) =>
                                              _MinimalIconAction(
                                                key: const ValueKey(
                                                  'comment-photo-pick',
                                                ),
                                                icon: CommentMinimalIconKind
                                                    .photo,
                                                tooltip: '添加配图（最多 9 张）',
                                                label: _uploader.isEmpty
                                                    ? null
                                                    : '${_uploader.count}/${CommunityMediaService.maxPhotosPerMessage}',
                                                active: !_uploader.isEmpty,
                                                size: 20,
                                                onTap:
                                                    !editable ||
                                                        !_uploader.canAddMore
                                                    ? null
                                                    : () => unawaited(
                                                        _uploader
                                                            .pickAndUpload(),
                                                      ),
                                              ),
                                        ),
                                        _spoilerToggle(
                                          context,
                                          editable,
                                          label: '剧透折叠',
                                        ),
                                      ],
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '${_text.text.length}/1000',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: palette.textSecondary
                                                .withValues(alpha: 0.78),
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        _sendButton(context, needsAction),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (_emojiOpen && editable)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: palette.outline.withValues(
                                            alpha: 0.7,
                                          ),
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: CommunityEmojiPicker(
                                        onEmojiSelected: _insertEmoji,
                                        onBackspacePressed: _backspace,
                                        height: 248,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: palette.error,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                        if (!_ready)
                          TextButton(onPressed: _load, child: const Text('重试')),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Xiaohongshu-inspired minimalist keyboard-docked panel for mobile (< 560px):
  /// auto-opens soft keyboard, borderless minimalist icon row, expandable
  /// half-star rating bar, and a single quick-tap emoji strip above keyboard.
  Widget _buildMobileDock(BuildContext context, bool needsAction) {
    final palette = AppPalette.of(context);
    final editable = _ready && !_sending && !_enqueued;
    final inputEnabled = !_sending && !_enqueued;
    final hint = _isRootPublish
        ? (widget.gameTitle != null
              ? '聊聊你的《${widget.gameTitle}》体验，随手写一句…'
              : '聊聊你的桌游体验，随手写一句…')
        : '回复 ${widget.reply!.operation.author}…';

    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.reply != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _asRoot
                            ? '改发为新评论'
                            : '回复 ${widget.reply!.operation.author}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap:
                          widget.onCancel ?? () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          '取消',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (widget.reply != null && _recovered && !_enqueued)
              CheckboxListTile(
                value: _asRoot,
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('作为新评论发布'),
                onChanged: !editable
                    ? null
                    : (value) {
                        setState(() => _asRoot = value ?? false);
                        _edited();
                      },
              ),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
              decoration: BoxDecoration(
                color: palette.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: TextField(
                key: const ValueKey('comment-input'),
                controller: _text,
                focusNode: _focusNode,
                autofocus: !widget.initialOpenEmoji && !widget.initialPickPhoto,
                enabled: inputEnabled,
                readOnly: !_ready,
                onTap: () {
                  if (_emojiOpen) setState(() => _emojiOpen = false);
                },
                onChanged: _textChanged,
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
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.5,
                  color: palette.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: TextStyle(
                    fontSize: 14,
                    color: palette.textSecondary.withValues(alpha: 0.65),
                  ),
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
            ListenableBuilder(
              listenable: _uploader,
              builder: (context, _) {
                if (_uploader.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: CommunityMediaUploadStrip(
                    controller: _uploader,
                    enabled: editable,
                    gridMode: false,
                    showAddTile: true,
                    tileSize: 56,
                  ),
                );
              },
            ),
            if (_isRootPublish)
              AnimatedSize(
                duration: AppMotion.duration(context, AppMotion.content),
                curve: AppMotion.curve,
                alignment: Alignment.topCenter,
                child: !_ratingOpen || !editable
                    ? const SizedBox.shrink()
                    : Padding(
                        key: const ValueKey('comment-mobile-rating-strip'),
                        padding: const EdgeInsets.only(top: 10, bottom: 2),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            CommentStarRating(
                              value: _rating,
                              iconSize: 24,
                              onChanged: (value) {
                                setState(() => _rating = value);
                                _edited();
                              },
                            ),
                            if (_rating != null)
                              InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: () {
                                  setState(() => _rating = null);
                                  _edited();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    '清除评分',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.textSecondary,
                                    ),
                                  ),
                                ),
                              )
                            else
                              Text(
                                '轻点星星打分',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textSecondary.withValues(
                                    alpha: 0.78,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListenableBuilder(
                          listenable: _uploader,
                          builder: (context, _) => _MinimalIconAction(
                            key: const ValueKey('comment-photo-pick'),
                            icon: CommentMinimalIconKind.photo,
                            tooltip: '添加配图（最多 9 张）',
                            label: _uploader.isEmpty
                                ? null
                                : '${_uploader.count}',
                            active: !_uploader.isEmpty,
                            onTap: !editable || !_uploader.canAddMore
                                ? null
                                : () => unawaited(_uploader.pickAndUpload()),
                          ),
                        ),
                        const SizedBox(width: 12),
                        _MinimalIconAction(
                          key: const ValueKey('comment-emoji-toggle'),
                          icon: _emojiOpen
                              ? CommentMinimalIconKind.keyboard
                              : CommentMinimalIconKind.emoji,
                          tooltip: _emojiOpen ? '切回键盘' : '更多表情',
                          active: _emojiOpen,
                          onTap: !editable
                              ? null
                              : () {
                                  if (_emojiOpen) {
                                    setState(() => _emojiOpen = false);
                                    WidgetsBinding.instance
                                        .addPostFrameCallback(
                                          (_) => _requestKeyboardFocus(),
                                        );
                                  } else {
                                    setState(() {
                                      _emojiOpen = true;
                                      _ratingOpen = false;
                                    });
                                    _hideKeyboard();
                                  }
                                },
                        ),
                        if (_isRootPublish) ...[
                          const SizedBox(width: 12),
                          _MinimalIconAction(
                            key: const ValueKey('comment-rating-toggle'),
                            icon: CommentMinimalIconKind.star,
                            filled: _rating != null,
                            tooltip: _rating != null
                                ? '已评 $_rating 分，点击调整'
                                : '给这款桌游打分',
                            active: _rating != null || _ratingOpen,
                            label: _rating != null ? '$_rating分' : null,
                            onTap: !editable
                                ? null
                                : () => setState(
                                    () => _ratingOpen = !_ratingOpen,
                                  ),
                          ),
                        ],
                        const SizedBox(width: 12),
                        _spoilerToggle(context, editable),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                _sendButton(context, needsAction, pill: true),
              ],
            ),
            if (!_emojiOpen && editable) _quickEmojiRow(context, editable),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _error!,
                      style: TextStyle(color: palette.error, fontSize: 12.5),
                    ),
                  ),
                  if (!_ready)
                    TextButton(onPressed: _load, child: const Text('重试')),
                ],
              ),
            ],
            if (_emojiOpen && editable) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: CommunityEmojiPicker(
                  onEmojiSelected: _insertEmoji,
                  onBackspacePressed: _backspace,
                  height: 228,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _inlineReplyComposer(BuildContext context) {
    final palette = AppPalette.of(context);
    final target = widget.reply!;
    final canSend = _canSubmit;
    final locked = !_ready || _sending || _enqueued;

    return CallbackShortcuts(
      key: ValueKey('inline-reply-composer-${widget.inlineRootId}'),
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel!,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (canSend) unawaited(_send());
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
          if (canSend) unawaited(_send());
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  target.id == widget.inlineRootId
                      ? '回复 ${target.operation.author}'
                      : '回复 @${target.operation.author}',
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: widget.onCancel!,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Text(
                    '取消',
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (!_uploader.isEmpty) ...[
            const SizedBox(height: 8),
            CommunityMediaUploadStrip(
              controller: _uploader,
              enabled: !locked,
              tileSize: 54,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: palette.surfaceContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.centerLeft,
                  child: TextField(
                    key: ValueKey('inline-reply-input-${widget.inlineRootId}'),
                    controller: _text,
                    focusNode: _focusNode,
                    autofocus: true,
                    enabled: !_sending && !_enqueued,
                    readOnly: !_ready,
                    maxLines: 1,
                    maxLength: 1000,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) {
                      if (canSend) unawaited(_send());
                    },
                    onChanged: _textChanged,
                    buildCounter:
                        (
                          _, {
                          required currentLength,
                          required isFocused,
                          maxLength,
                        }) => null,
                    style: TextStyle(fontSize: 13, color: palette.textPrimary),
                    decoration: InputDecoration(
                      hintText: '写下你的回复…',
                      hintStyle: TextStyle(
                        fontSize: 12.5,
                        color: palette.textSecondary.withValues(alpha: 0.72),
                      ),
                      filled: false,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _MinimalIconAction(
                key: ValueKey('inline-reply-emoji-${widget.inlineRootId}'),
                tooltip: '插入表情',
                active: _emojiOpen,
                size: 20,
                onTap: locked
                    ? null
                    : () => setState(() => _emojiOpen = !_emojiOpen),
                icon: CommentMinimalIconKind.emoji,
              ),
              const SizedBox(width: 4),
              _MinimalIconAction(
                key: ValueKey('inline-reply-photo-${widget.inlineRootId}'),
                tooltip:
                    '楼中楼配图 (${_uploader.count}/${CommunityMediaService.maxPhotosPerMessage})',
                active: !_uploader.isEmpty,
                label: _uploader.isEmpty ? null : '${_uploader.count}',
                size: 20,
                onTap: locked || !_uploader.canAddMore
                    ? null
                    : () => unawaited(_uploader.pickAndUpload()),
                icon: CommentMinimalIconKind.photo,
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: ValueKey('inline-reply-send-${widget.inlineRootId}'),
                onPressed: canSend && !_sentSuccess
                    ? () => unawaited(_send())
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.primary,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: _sending || _sentSuccess
                      ? palette.primary
                      : palette.primary.withValues(alpha: 0.38),
                  disabledForegroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  minimumSize: const Size(58, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: CommentSubmitButtonContent(
                  label: '发送',
                  loading: _sending,
                  succeeded: _sentSuccess,
                  fontSize: 12.5,
                  spinnerSize: 13.5,
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(_error!, style: TextStyle(color: palette.error, fontSize: 12)),
          ],
          if (_emojiOpen && !locked) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: CommunityEmojiPicker(
                onEmojiSelected: (emoji) {
                  _insertEmoji(emoji);
                },
                height: 220,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Cohesive thin-stroke (1.65px) minimalist icon family shared across
/// comment triggers and composers (zero boxy frames).
enum CommentMinimalIconKind { photo, emoji, keyboard, star, spoiler }

class CommentMinimalIcon extends StatelessWidget {
  const CommentMinimalIcon({
    super.key,
    required this.kind,
    required this.color,
    this.size = 22,
    this.filled = false,
  });

  final CommentMinimalIconKind kind;
  final Color color;
  final double size;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _MinimalIconPainter(kind: kind, color: color, filled: filled),
    );
  }
}

class _MinimalIconPainter extends CustomPainter {
  const _MinimalIconPainter({
    required this.kind,
    required this.color,
    required this.filled,
  });

  final CommentMinimalIconKind kind;
  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    switch (kind) {
      case CommentMinimalIconKind.photo:
        canvas.drawRRect(
          RRect.fromLTRBR(3.2, 4.4, 20.8, 19.6, const Radius.circular(3.6)),
          stroke,
        );
        canvas.drawCircle(const Offset(8.6, 9.2), 1.35, stroke);
        final mountain = Path()
          ..moveTo(4.0, 17.6)
          ..lineTo(9.0, 12.8)
          ..lineTo(12.2, 15.8)
          ..lineTo(15.8, 11.6)
          ..lineTo(20.1, 16.3);
        canvas.drawPath(mountain, stroke);
      case CommentMinimalIconKind.emoji:
        canvas.drawCircle(const Offset(12, 12), 8.8, stroke);
        canvas.drawCircle(const Offset(9.0, 10.3), 1.05, fill);
        canvas.drawCircle(const Offset(15.0, 10.3), 1.05, fill);
        final smile = Path()
          ..moveTo(8.5, 13.8)
          ..quadraticBezierTo(12.0, 17.0, 15.5, 13.8);
        canvas.drawPath(smile, stroke);
      case CommentMinimalIconKind.keyboard:
        canvas.drawRRect(
          RRect.fromLTRBR(2.6, 5.4, 21.4, 18.6, const Radius.circular(3.0)),
          stroke,
        );
        for (final x in [6.6, 10.2, 13.8, 17.4]) {
          canvas.drawCircle(Offset(x, 9.4), 0.85, fill);
        }
        for (final x in [8.4, 12.0, 15.6]) {
          canvas.drawCircle(Offset(x, 12.5), 0.85, fill);
        }
        canvas.drawLine(
          const Offset(8.2, 15.5),
          const Offset(15.8, 15.5),
          stroke,
        );
      case CommentMinimalIconKind.star:
        final star = Path();
        const cx = 12.0;
        const cy = 12.3;
        const outerR = 8.9;
        const innerR = 4.15;
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? outerR : innerR;
          final angle = -math.pi / 2 + i * math.pi / 5;
          final x = cx + r * math.cos(angle);
          final y = cy + r * math.sin(angle);
          if (i == 0) {
            star.moveTo(x, y);
          } else {
            star.lineTo(x, y);
          }
        }
        star.close();
        if (filled) {
          canvas.drawPath(star, fill);
        }
        canvas.drawPath(star, stroke);
      case CommentMinimalIconKind.spoiler:
        final upper = Path()
          ..moveTo(3.2, 12.0)
          ..quadraticBezierTo(12.0, 3.6, 20.8, 12.0);
        final lower = Path()
          ..moveTo(3.2, 12.0)
          ..quadraticBezierTo(12.0, 20.4, 20.8, 12.0);
        canvas.drawPath(upper, stroke);
        canvas.drawPath(lower, stroke);
        canvas.drawCircle(const Offset(12, 12), 2.4, stroke);
        canvas.drawLine(
          const Offset(4.6, 4.6),
          const Offset(19.4, 19.4),
          stroke,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MinimalIconPainter old) =>
      old.kind != kind || old.color != color || old.filled != filled;
}

/// Borderless minimalist icon action with generous touch target and zero box chrome.
class _MinimalIconAction extends StatelessWidget {
  const _MinimalIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.filled = false,
    this.label,
    this.size = 22,
  });

  final CommentMinimalIconKind icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool active;
  final bool filled;
  final String? label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = onTap == null
        ? palette.disabledForeground
        : active
        ? palette.primary
        : palette.textPrimary.withValues(alpha: 0.74);
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: label == null
              ? const CircleBorder()
              : const StadiumBorder(),
          splashColor: palette.primary.withValues(alpha: 0.12),
          hoverColor: palette.secondary.withValues(alpha: 0.08),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: label == null ? 6 : 6,
                vertical: 5,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CommentMinimalIcon(
                    kind: icon,
                    color: color,
                    size: size,
                    filled: filled,
                  ),
                  if (label != null) ...[
                    const SizedBox(width: 4),
                    Text(
                      label!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active ? palette.primary : palette.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Five stars represent ten integer points. Each half is selectable; selecting
/// the current point again clears the optional rating.
class CommentStarRating extends StatelessWidget {
  const CommentStarRating({
    super.key,
    required this.value,
    required this.onChanged,
    this.iconSize = 24,
    this.showValueLabel = true,
    this.compactLabel = false,
  });

  final int? value;
  final ValueChanged<int?>? onChanged;
  final double iconSize;
  final bool showValueLabel;
  final bool compactLabel;

  void _step(int delta) {
    final next = ((value ?? 0) + delta).clamp(0, 10);
    onChanged?.call(next == 0 ? null : next);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final score = value ?? 0;
    final starSlot = iconSize + (compactLabel ? 2 : 3);
    return Semantics(
      label: '评分',
      value: value == null ? '未评分' : '$value 分',
      increasedValue: score < 10 ? '${score + 1} 分' : '10 分',
      decreasedValue: score > 1 ? '${score - 1} 分' : '未评分',
      onIncrease: onChanged == null ? null : () => _step(1),
      onDecrease: onChanged == null ? null : () => _step(-1),
      child: Focus(
        onKeyEvent: (_, event) {
          if (onChanged == null || event is! KeyDownEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
              event.logicalKey == LogicalKeyboardKey.arrowUp) {
            _step(1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
              event.logicalKey == LogicalKeyboardKey.arrowDown) {
            _step(-1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.delete ||
              event.logicalKey == LogicalKeyboardKey.backspace) {
            onChanged!(null);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var star = 0; star < 5; star++)
              SizedBox(
                width: starSlot,
                height: compactLabel ? 28 : 32,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      score >= (star + 1) * 2
                          ? Icons.star_rounded
                          : score == star * 2 + 1
                          ? Icons.star_half_rounded
                          : Icons.star_outline_rounded,
                      size: iconSize,
                      color: score > star * 2
                          ? palette.primary
                          : palette.textSecondary.withValues(alpha: 0.45),
                    ),
                    Row(
                      children: [
                        for (final half in [1, 2])
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: onChanged == null
                                  ? null
                                  : () {
                                      final chosen = star * 2 + half;
                                      onChanged!(
                                        chosen == value ? null : chosen,
                                      );
                                    },
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            if (showValueLabel) ...[
              const SizedBox(width: 4),
              Text(
                value == null
                    ? (compactLabel ? '评分' : '未选')
                    : (compactLabel ? '$value分' : '$value 分'),
                style: TextStyle(
                  fontSize: compactLabel ? 11.5 : 12,
                  fontWeight: FontWeight.w600,
                  color: value == null
                      ? palette.textSecondary
                      : palette.primary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
