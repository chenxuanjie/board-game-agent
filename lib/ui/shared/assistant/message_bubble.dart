import 'dart:math' as math;

import 'package:app_ai_assistant/app_ai_assistant.dart' show AssistantMarkdown;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show kTouchSlop, PointerDeviceKind;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../../features/assistant/models/answer_source.dart';
import '../../../features/assistant/models/chat_message.dart';
import '../../../features/assistant/models/evidence_chunk.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/localization/app_copy.dart';
import 'assistant_motion.dart';
import '../../../core/theme/app_motion.dart';
import 'assistant_toolbar_icon.dart';
import 'rule_source_location.dart';

class MessageBubble extends StatefulWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.onSpeak,
    required this.palette,
    this.speakTooltip = 'Speak',
    this.onCopy,
    this.copyTooltip = 'Copy',
    this.onRetry,
    this.retryTooltip = 'Retry',
    required this.copy,
    this.showTimestamp = false,
    this.onTap,
    this.showAssistantAvatar = true,
    this.showAssistantActionLabels = false,
    this.maxWidth = 720,
    this.desktopLayout = false,
    this.hoverRevealActions = false,
    this.isLatest = true,
    this.onSourceTap,
    this.onReferenceTap,
  });

  final ChatMessage message;
  final VoidCallback? onSpeak;
  final AppPalette palette;
  final String speakTooltip;
  final VoidCallback? onCopy;
  final String copyTooltip;
  final VoidCallback? onRetry;
  final String retryTooltip;
  final AppCopy copy;
  final bool showTimestamp;
  final VoidCallback? onTap;
  final bool showAssistantAvatar;
  final bool showAssistantActionLabels;
  final double maxWidth;
  final bool desktopLayout;
  final bool hoverRevealActions;
  final bool isLatest;
  final VoidCallback? onSourceTap;

  /// Citations are indexed first, followed by evidence chunks.
  final ValueChanged<int>? onReferenceTap;

  @override
  State<MessageBubble> createState() => _MessageBubbleState();

  Widget _build(BuildContext context, {required bool revealActions}) {
    final bool isUser = message.role == ChatRole.user;
    final ThemeData theme = Theme.of(context);
    final bool isDark = theme.brightness == Brightness.dark;
    final Color userBubbleFill = hoverRevealActions
        ? palette.surfaceVariant
        : isDark
        ? palette.surfaceVariant
        : Color.lerp(palette.pageBackground, palette.surfaceVariant, 0.8)!;
    final Color userForeground = palette.textPrimary;
    final TextStyle bodyStyle = theme.textTheme.bodyLarge!.copyWith(
      fontSize: 15.5,
      color: isUser ? userForeground : palette.textPrimary,
      height: desktopLayout ? 1.7 : 1.62,
    );
    final BorderRadius borderRadius = desktopLayout
        ? BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: const Radius.circular(16),
            bottomRight: Radius.circular(isUser ? 5 : 16),
          )
        : BorderRadius.circular(20).copyWith(
            bottomLeft: Radius.circular(isUser ? 20 : 6),
            bottomRight: Radius.circular(isUser ? 6 : 20),
          );
    final bool hasAssistantAction = _hasAssistantAction;
    final referenceCount = message.citations.length + message.evidence.length;
    final bool inlineSourceInActions =
        !message.isStreaming &&
        (message.source != null ||
            (onSourceTap != null && referenceCount > 0)) &&
        (hasAssistantAction || onSourceTap != null);
    final bool hasAssistantReferences =
        message.role == ChatRole.assistant &&
        ((!inlineSourceInActions && message.source != null) ||
            message.evidence.isNotEmpty ||
            message.citations.isNotEmpty);
    // User messages use a compact shadowless neutral pill. Assistant output is
    // an editorial response column aligned to the shared page rail.
    final EdgeInsets messagePadding = isUser
        ? desktopLayout
              ? const EdgeInsets.fromLTRB(16, 11, 16, 11)
              : const EdgeInsets.fromLTRB(15, 10, 15, 10)
        : EdgeInsets.zero;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double effectiveMaxWidth =
            isUser && !desktopLayout && constraints.hasBoundedWidth
            ? math.min(maxWidth, constraints.maxWidth * 0.82)
            : maxWidth;
        return Align(
          alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: effectiveMaxWidth),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: desktopLayout ? 10 : 9),
              child: Row(
                mainAxisSize: isUser ? MainAxisSize.min : MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (!isUser && showAssistantAvatar) ...<Widget>[
                    const Padding(
                      padding: EdgeInsets.only(top: 6, right: 8),
                      child: _MessageAssistantAvatar(),
                    ),
                  ],
                  Flexible(
                    fit: isUser ? FlexFit.loose : FlexFit.tight,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: isUser
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      children: <Widget>[
                        _TapToShowTimes(
                          onTap: onTap,
                          hint: copy.localized('显示消息时间', 'Show message times'),
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: borderRadius,
                            child: Ink(
                              decoration: isUser
                                  ? BoxDecoration(
                                      color: userBubbleFill,
                                      borderRadius: borderRadius,
                                    )
                                  : null,
                              child: InkWell(
                                // _TapToShowTimes handles pointer taps so that
                                // selectable message text also toggles the time
                                // without firing the callback twice.
                                onTap: null,
                                borderRadius: borderRadius,
                                child: Padding(
                                  padding: messagePadding,
                                  child: Column(
                                    crossAxisAlignment: isUser
                                        ? CrossAxisAlignment.end
                                        : CrossAxisAlignment.start,
                                    children: <Widget>[
                                      if (isUser)
                                        SelectableText(
                                          message.text,
                                          style: bodyStyle,
                                        )
                                      else if (message.text.trim().isEmpty &&
                                          message.isStreaming)
                                        _StreamingPlaceholder(
                                          palette: palette,
                                          label: copy.streaming,
                                        )
                                      else
                                        AssistantMarkdown(
                                          data: message.text,
                                          streaming: message.isStreaming,
                                          styleSheet:
                                              MarkdownStyleSheet.fromTheme(
                                                theme,
                                              ).copyWith(
                                                p: bodyStyle,
                                                h1: theme.textTheme.titleLarge
                                                    ?.copyWith(
                                                      color:
                                                          palette.textPrimary,
                                                    ),
                                                h2: theme.textTheme.titleMedium
                                                    ?.copyWith(
                                                      color:
                                                          palette.textPrimary,
                                                    ),
                                                h3: theme.textTheme.titleMedium
                                                    ?.copyWith(
                                                      color:
                                                          palette.textPrimary,
                                                    ),
                                                code: theme.textTheme.bodyMedium
                                                    ?.copyWith(
                                                      color:
                                                          palette.textPrimary,
                                                    ),
                                                strong: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  color: palette.textPrimary,
                                                ),
                                                blockquote: theme
                                                    .textTheme
                                                    .bodyMedium
                                                    ?.copyWith(
                                                      color: palette.textPrimary
                                                          .withValues(
                                                            alpha: 0.8,
                                                          ),
                                                    ),
                                                listBullet: bodyStyle,
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        AssistantResponseReveal(
                          key: ValueKey('assistant-actions-${message.id}'),
                          visible: hasAssistantAction || inlineSourceInActions,
                          child: _AssistantActions(
                            palette: palette,
                            copy: copy,
                            showLabels: showAssistantActionLabels,
                            revealButtons: revealActions,
                            iconOnlyRetry: hoverRevealActions,
                            source: message.source,
                            showSource: inlineSourceInActions,
                            referenceCount: onSourceTap == null
                                ? 0
                                : referenceCount,
                            onSourceTap: onSourceTap,
                            messageId: message.id,
                            onCopy: _canCopy ? onCopy : null,
                            copyTooltip: copyTooltip,
                            onSpeak: _canSpeak ? onSpeak : null,
                            speakTooltip: speakTooltip,
                            onRetry: _canRetry ? onRetry : null,
                            retryTooltip: retryTooltip,
                          ),
                        ),
                        AssistantResponseReveal(
                          key: ValueKey('assistant-references-${message.id}'),
                          visible:
                              hasAssistantReferences && !message.isStreaming,
                          child: _AssistantReferenceSection(
                            source: inlineSourceInActions
                                ? null
                                : message.source,
                            evidence: message.evidence,
                            citations: message.citations,
                            onReferenceTap: onReferenceTap,
                            palette: palette,
                            copy: copy,
                          ),
                        ),
                        if (showTimestamp)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: 4,
                              left: 4,
                              right: 4,
                            ),
                            child: Text(
                              _formatTime(message.timestamp),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: isUser
                                    ? userForeground.withValues(alpha: 0.68)
                                    : palette.textPrimary.withValues(
                                        alpha: 0.56,
                                      ),
                              ),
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
      },
    );
  }

  bool get _hasAssistantAction => _canCopy || _canSpeak || _canRetry;

  bool get _canCopy =>
      message.role == ChatRole.assistant &&
      !message.isStreaming &&
      !message.isFailed &&
      message.text.trim().isNotEmpty &&
      onCopy != null;

  bool get _canSpeak =>
      onSpeak != null &&
      message.role == ChatRole.assistant &&
      !message.isStreaming &&
      !message.isFailed &&
      message.text.trim().isNotEmpty;

  bool get _canRetry =>
      message.role == ChatRole.assistant &&
      !message.isStreaming &&
      message.canRetry &&
      message.retryPrompt?.trim().isNotEmpty == true &&
      onRetry != null;

  String _formatTime(DateTime value) {
    final String hour = value.hour.toString().padLeft(2, '0');
    final String minute = value.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _MessageBubbleState extends State<MessageBubble> {
  bool _hovered = false;
  bool _focused = false;
  bool _touched = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.hoverRevealActions || !widget._hasAssistantAction) {
      return widget._build(context, revealActions: true);
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        onPointerDown: (event) {
          if (event.kind == PointerDeviceKind.touch ||
              event.kind == PointerDeviceKind.stylus) {
            setState(() => _touched = true);
          }
        },
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (value) => setState(() => _focused = value),
          child: widget._build(
            context,
            revealActions:
                widget.isLatest ||
                _hovered ||
                _focused ||
                _touched ||
                AppMotion.reduced(context) ||
                MediaQuery.accessibleNavigationOf(context),
          ),
        ),
      ),
    );
  }
}

class _AssistantActions extends StatelessWidget {
  const _AssistantActions({
    required this.palette,
    required this.copy,
    required this.showLabels,
    required this.source,
    required this.showSource,
    required this.referenceCount,
    required this.onSourceTap,
    required this.messageId,
    required this.revealButtons,
    required this.iconOnlyRetry,
    required this.onCopy,
    required this.copyTooltip,
    required this.onSpeak,
    required this.speakTooltip,
    required this.onRetry,
    required this.retryTooltip,
  });

  final AppPalette palette;
  final AppCopy copy;
  final bool showLabels;
  final AnswerSource? source;
  final bool showSource;
  final int referenceCount;
  final VoidCallback? onSourceTap;
  final String messageId;
  final bool revealButtons;
  final bool iconOnlyRetry;
  final VoidCallback? onCopy;
  final String copyTooltip;
  final VoidCallback? onSpeak;
  final String speakTooltip;
  final VoidCallback? onRetry;
  final String retryTooltip;

  @override
  Widget build(BuildContext context) {
    final density = iconOnlyRetry
        ? VisualDensity.compact
        : VisualDensity.standard;
    final iconBounds = BoxConstraints.tightFor(
      width: iconOnlyRetry ? 36 : 48,
      height: iconOnlyRetry ? 36 : 48,
    );
    final Widget buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (onCopy != null)
          if (showLabels)
            TextButton.icon(
              onPressed: onCopy,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.copy,
                size: 15.5,
                color: palette.textSecondary,
              ),
              label: Text(copyTooltip),
              style: TextButton.styleFrom(
                foregroundColor: palette.textSecondary,
                visualDensity: density,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            )
          else
            IconButton(
              tooltip: copyTooltip,
              visualDensity: density,
              padding: EdgeInsets.zero,
              constraints: iconBounds,
              onPressed: onCopy,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.copy,
                size: iconOnlyRetry ? 18 : 17.5,
                color: palette.textSecondary,
              ),
            ),
        if (onSpeak != null)
          if (showLabels)
            TextButton.icon(
              onPressed: onSpeak,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.speak,
                size: 16,
                color: palette.textSecondary,
              ),
              label: Text(speakTooltip),
              style: TextButton.styleFrom(
                foregroundColor: palette.textSecondary,
                visualDensity: density,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            )
          else
            IconButton(
              tooltip: speakTooltip,
              visualDensity: density,
              padding: EdgeInsets.zero,
              constraints: iconBounds,
              onPressed: onSpeak,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.speak,
                size: iconOnlyRetry ? 18.5 : 18,
                color: palette.textSecondary,
              ),
            ),
        if (onRetry != null)
          if (iconOnlyRetry ||
              (!showLabels && (onCopy != null || onSpeak != null)))
            IconButton(
              tooltip: retryTooltip,
              visualDensity: density,
              padding: EdgeInsets.zero,
              constraints: iconBounds,
              onPressed: onRetry,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.retry,
                size: 18,
                color: palette.primary,
              ),
            )
          else
            TextButton.icon(
              onPressed: onRetry,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.retry,
                size: 15.5,
                color: palette.primary,
              ),
              label: Text(retryTooltip),
              style: TextButton.styleFrom(
                foregroundColor: palette.primary,
                visualDensity: density,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            ),
      ],
    );

    final actions = Transform.translate(
      offset: iconOnlyRetry ? const Offset(-8, 0) : Offset.zero,
      child: iconOnlyRetry
          ? AnimatedOpacity(
              key: ValueKey('desktop-message-actions-$messageId'),
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 140),
              ),
              opacity: revealButtons ? 1 : 0,
              alwaysIncludeSemantics: true,
              child: IgnorePointer(ignoring: !revealButtons, child: buttons),
            )
          : buttons,
    );
    if (!showSource) {
      return Padding(padding: const EdgeInsets.only(top: 6), child: actions);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: <Widget>[
          actions,
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: _SourceLabel(
                source: source,
                referenceCount: referenceCount,
                onTap: onSourceTap,
                messageId: messageId,
                palette: palette,
                copy: copy,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AssistantReferenceSection extends StatelessWidget {
  const _AssistantReferenceSection({
    required this.source,
    required this.evidence,
    required this.citations,
    this.onReferenceTap,
    required this.palette,
    required this.copy,
  });

  final AnswerSource? source;
  final List<EvidenceChunk> evidence;
  final List<RuleCitation> citations;
  final ValueChanged<int>? onReferenceTap;
  final AppPalette palette;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (source != null)
            _SourceLabel(source: source!, palette: palette, copy: copy),
          if (evidence.isNotEmpty) ...<Widget>[
            if (source != null) const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (index, item) in evidence.indexed)
                  if (onReferenceTap case final onTap?)
                    ActionChip(
                      avatar: Icon(
                        Icons.menu_book_rounded,
                        size: 15,
                        color: palette.primary,
                      ),
                      label: Text(
                        item.sourceName,
                        style: TextStyle(color: palette.textPrimary),
                      ),
                      onPressed: () => onTap(citations.length + index),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: palette.outline),
                      backgroundColor: palette.surfaceContainer,
                    )
                  else
                    Chip(
                      avatar: Icon(
                        Icons.menu_book_rounded,
                        size: 15,
                        color: palette.primary,
                      ),
                      label: Text(item.sourceName),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide.none,
                      backgroundColor: palette.primaryContainer.withValues(
                        alpha: 0.18,
                      ),
                    ),
              ],
            ),
          ],
          if (citations.isNotEmpty) ...<Widget>[
            if (source != null || evidence.isNotEmpty)
              const SizedBox(height: 6),
            _CitationList(
              citations: citations,
              palette: palette,
              copy: copy,
              onCitationTap: onReferenceTap,
            ),
          ],
        ],
      ),
    );
  }
}

class _CitationList extends StatelessWidget {
  const _CitationList({
    required this.citations,
    required this.palette,
    required this.copy,
    this.onCitationTap,
  });

  final List<RuleCitation> citations;
  final AppPalette palette;
  final AppCopy copy;
  final ValueChanged<int>? onCitationTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          copy.evidenceTitle,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.textSecondary,
            fontSize: onCitationTap != null ? 13 : null,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        for (final (index, citation) in citations.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _CitationItem(
              citation: citation,
              palette: palette,
              copy: copy,
              onTap: onCitationTap == null ? null : () => onCitationTap!(index),
            ),
          ),
      ],
    );
  }
}

class _CitationItem extends StatelessWidget {
  const _CitationItem({
    required this.citation,
    required this.palette,
    required this.copy,
    this.onTap,
  });

  final RuleCitation citation;
  final VoidCallback? onTap;
  final AppPalette palette;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final bool isWeb = citation.sourceType == 'web';
    final String title = citation.title?.trim().isNotEmpty == true
        ? citation.title!.trim()
        : isWeb
        ? copy.localized('联网网页', 'Web page')
        : _fileName(citation.path) ?? copy.localized('规则资料', 'Rule document');
    final String? detail = isWeb
        ? citation.url
        : formatRuleSourceLocation(citation, copy) ?? _fileName(citation.path);
    final item = Container(
      width: double.infinity,
      padding: onTap != null
          ? const EdgeInsets.symmetric(horizontal: 11, vertical: 8)
          : const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: palette.primaryContainer.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            isWeb ? Icons.language_rounded : Icons.menu_book_rounded,
            size: onTap != null ? 16 : 15,
            color: palette.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: palette.textPrimary,
                    fontSize: onTap != null ? 13.5 : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (detail != null && detail.trim().isNotEmpty)
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                      fontSize: onTap != null ? 12.5 : null,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return onTap == null
        ? item
        : Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(10),
              child: item,
            ),
          );
  }

  String? _fileName(String? path) {
    final String value = path?.trim() ?? '';
    if (value.isEmpty) return null;
    return value.split(RegExp(r'[\\/]')).last;
  }
}

class _StreamingPlaceholder extends StatelessWidget {
  const _StreamingPlaceholder({required this.palette, required this.label});

  final AppPalette palette;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: palette.primary,
          ),
        ),
        const SizedBox(width: 8),
        Text(label),
      ],
    );
  }
}

class _TapToShowTimes extends StatefulWidget {
  const _TapToShowTimes({
    required this.onTap,
    required this.hint,
    required this.child,
  });

  final String hint;

  final VoidCallback? onTap;
  final Widget child;

  @override
  State<_TapToShowTimes> createState() => _TapToShowTimesState();
}

class _TapToShowTimesState extends State<_TapToShowTimes> {
  Offset? _pointerDownPosition;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      onTap: widget.onTap,
      onTapHint: widget.onTap == null ? null : widget.hint,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          _pointerDownPosition = event.position;
        },
        onPointerUp: (event) {
          final Offset? downPosition = _pointerDownPosition;
          _pointerDownPosition = null;
          if (downPosition == null || widget.onTap == null) {
            return;
          }
          if ((event.position - downPosition).distance <= kTouchSlop) {
            widget.onTap!();
          }
        },
        onPointerCancel: (_) {
          _pointerDownPosition = null;
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            alignment: Alignment.centerLeft,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _SourceLabel extends StatelessWidget {
  const _SourceLabel({
    required this.source,
    required this.palette,
    required this.copy,
    this.referenceCount = 0,
    this.messageId,
    this.onTap,
  });

  final AnswerSource? source;
  final int referenceCount;
  final String? messageId;
  final VoidCallback? onTap;
  final AppPalette palette;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color badgeInk = isDark
        ? Color.lerp(palette.primary, Colors.white, 0.28)!
        : Color.lerp(palette.primary, palette.textPrimary, 0.42)!;
    final Color badgeBg = palette.primary.withValues(
      alpha: isDark ? 0.14 : 0.085,
    );
    final String label = switch (source) {
      AnswerSource.rulebook => copy.answerSourceRulebook,
      AnswerSource.official => copy.answerSourceOfficial,
      AnswerSource.community => copy.answerSourceCommunity,
      AnswerSource.web => copy.answerSourceWeb,
      AnswerSource.modelKnowledge => copy.answerSourceModelKnowledge,
      AnswerSource.generalAdvice => copy.answerSourceGeneral,
      AnswerSource.insufficient => copy.answerSourceInsufficient,
      null => copy.evidenceTitle,
    };
    final bool useSpark =
        source == AnswerSource.modelKnowledge ||
        source == AnswerSource.generalAdvice;
    final IconData icon = switch (source) {
      AnswerSource.rulebook => Icons.menu_book_rounded,
      AnswerSource.official => Icons.verified_rounded,
      AnswerSource.community => Icons.groups_rounded,
      AnswerSource.web => Icons.language_rounded,
      AnswerSource.modelKnowledge => Icons.auto_awesome_rounded,
      AnswerSource.generalAdvice => Icons.auto_awesome_rounded,
      AnswerSource.insufficient => Icons.info_outline_rounded,
      null => Icons.menu_book_rounded,
    };
    final badge = Container(
      padding: onTap != null
          ? const EdgeInsets.symmetric(horizontal: 11, vertical: 4.5)
          : const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: badgeBg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (useSpark)
            AssistantVectorIcon(
              glyph: AssistantVectorGlyph.spark,
              size: onTap != null ? 13 : 12.5,
              color: badgeInk,
            )
          else
            Icon(icon, size: onTap != null ? 14 : 13.5, color: badgeInk),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              referenceCount == 0
                  ? label
                  : copy.localized(
                      '$label · $referenceCount 处引用',
                      '$label · $referenceCount ${referenceCount == 1 ? 'source' : 'sources'}',
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: onTap != null ? 12.5 : 12,
                color: badgeInk,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
    return onTap == null
        ? badge
        : Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('desktop-message-source-$messageId'),
              onTap: onTap,
              borderRadius: BorderRadius.circular(999),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: Center(widthFactor: 1, heightFactor: 1, child: badge),
              ),
            ),
          );
  }
}

class _MessageAssistantAvatar extends StatelessWidget {
  const _MessageAssistantAvatar();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.asset(
        'branding/app_icon.png',
        width: 30,
        height: 30,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
        errorBuilder: (context, error, stackTrace) => Container(
          width: 30,
          height: 30,
          color: Theme.of(context).colorScheme.primary,
          alignment: Alignment.center,
          child: const Icon(Icons.casino_rounded, size: 18),
        ),
      ),
    );
  }
}
