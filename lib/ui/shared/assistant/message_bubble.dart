import 'dart:math' as math;

import 'package:app_ai_assistant/app_ai_assistant.dart' show AssistantMarkdown;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../../features/assistant/models/answer_source.dart';
import '../../../features/assistant/models/chat_message.dart';
import '../../../features/assistant/models/evidence_chunk.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/localization/app_copy.dart';
import 'assistant_motion.dart';
import 'assistant_toolbar_icon.dart';

class MessageBubble extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    final bool isUser = message.role == ChatRole.user;
    final ThemeData theme = Theme.of(context);
    final bool isDark = theme.brightness == Brightness.dark;
    final Color userBubbleFill = isDark
        ? palette.surfaceVariant
        : Color.lerp(palette.pageBackground, palette.surfaceVariant, 0.8)!;
    final Color userForeground = palette.textPrimary;
    final TextStyle bodyStyle = theme.textTheme.bodyLarge!.copyWith(
      fontSize: desktopLayout ? 14.5 : 15.5,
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
    final bool inlineSourceInActions =
        hasAssistantAction && message.source != null && !message.isStreaming;
    final bool hasAssistantReferences =
        message.role == ChatRole.assistant &&
        ((!inlineSourceInActions && message.source != null) ||
            message.evidence.isNotEmpty ||
            message.citations.isNotEmpty);
    // User messages use a compact shadowless neutral pill. Assistant output is
    // an editorial response column aligned to the shared page rail.
    final EdgeInsets messagePadding = isUser
        ? desktopLayout
              ? const EdgeInsets.fromLTRB(15, 10, 15, 10)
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
              padding: const EdgeInsets.symmetric(vertical: 9),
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
                          visible: hasAssistantAction,
                          child: _AssistantActions(
                            palette: palette,
                            copy: copy,
                            showLabels: showAssistantActionLabels,
                            inlineSource: inlineSourceInActions
                                ? message.source
                                : null,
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
      message.role == ChatRole.assistant && message.isFailed && onRetry != null;

  String _formatTime(DateTime value) {
    final String hour = value.hour.toString().padLeft(2, '0');
    final String minute = value.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _AssistantActions extends StatelessWidget {
  const _AssistantActions({
    required this.palette,
    required this.copy,
    required this.showLabels,
    required this.inlineSource,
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
  final AnswerSource? inlineSource;
  final VoidCallback? onCopy;
  final String copyTooltip;
  final VoidCallback? onSpeak;
  final String speakTooltip;
  final VoidCallback? onRetry;
  final String retryTooltip;

  @override
  Widget build(BuildContext context) {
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
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            )
          else
            IconButton(
              tooltip: copyTooltip,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              onPressed: onCopy,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.copy,
                size: 17.5,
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
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            )
          else
            IconButton(
              tooltip: speakTooltip,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              onPressed: onSpeak,
              icon: AssistantVectorIcon(
                glyph: AssistantVectorGlyph.speak,
                size: 18,
                color: palette.textSecondary,
              ),
            ),
        if (onRetry != null)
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
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
          ),
      ],
    );

    if (inlineSource == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Transform.translate(
          offset: showLabels ? Offset.zero : const Offset(-8, 0),
          child: buttons,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: <Widget>[
          Transform.translate(
            offset: showLabels ? Offset.zero : const Offset(-8, 0),
            child: buttons,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: _SourceLabel(
                source: inlineSource!,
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
    required this.palette,
    required this.copy,
  });

  final AnswerSource? source;
  final List<EvidenceChunk> evidence;
  final List<RuleCitation> citations;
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
              children: evidence
                  .map(
                    (evidence) => Chip(
                      avatar: Icon(
                        Icons.menu_book_rounded,
                        size: 15,
                        color: palette.primary,
                      ),
                      label: Text(evidence.sourceName),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide.none,
                      backgroundColor: palette.primaryContainer.withValues(
                        alpha: 0.18,
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          if (citations.isNotEmpty) ...<Widget>[
            if (source != null || evidence.isNotEmpty)
              const SizedBox(height: 6),
            _CitationList(
              citations: citations,
              palette: palette,
              title: copy.evidenceTitle,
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
    required this.title,
  });

  final List<RuleCitation> citations;
  final AppPalette palette;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.textSecondary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        for (final RuleCitation citation in citations)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _CitationItem(citation: citation, palette: palette),
          ),
      ],
    );
  }
}

class _CitationItem extends StatelessWidget {
  const _CitationItem({required this.citation, required this.palette});

  final RuleCitation citation;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final bool isWeb = citation.sourceType == 'web';
    final String title = citation.title?.trim().isNotEmpty == true
        ? citation.title!.trim()
        : isWeb
        ? '联网网页'
        : _fileName(citation.path) ?? '规则资料';
    final String? detail = isWeb ? citation.url : _documentLocation(citation);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: palette.primaryContainer.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            isWeb ? Icons.language_rounded : Icons.menu_book_rounded,
            size: 15,
            color: palette.primary,
          ),
          const SizedBox(width: 7),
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
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String? _documentLocation(RuleCitation citation) {
    final List<String> parts = <String>[];
    if (citation.page != null) parts.add('第 ${citation.page} 页');
    if (citation.lineStart != null) {
      parts.add(
        citation.lineEnd == null
            ? '第 ${citation.lineStart} 行'
            : '第 ${citation.lineStart}-${citation.lineEnd} 行',
      );
    }
    if (citation.section?.trim().isNotEmpty == true) {
      parts.add(citation.section!.trim());
    }
    if (parts.isNotEmpty) return parts.join(' · ');
    return _fileName(citation.path);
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
  const _TapToShowTimes({required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  State<_TapToShowTimes> createState() => _TapToShowTimesState();
}

class _TapToShowTimesState extends State<_TapToShowTimes> {
  Offset? _pointerDownPosition;

  @override
  Widget build(BuildContext context) {
    return Listener(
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
      child: widget.child,
    );
  }
}

class _SourceLabel extends StatelessWidget {
  const _SourceLabel({
    required this.source,
    required this.palette,
    required this.copy,
  });

  final AnswerSource source;
  final AppPalette palette;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color badgeInk = isDark
        ? Color.lerp(palette.primary, Colors.white, 0.28)!
        : Color.lerp(palette.primary, palette.textPrimary, 0.28)!;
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
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
              size: 12.5,
              color: badgeInk,
            )
          else
            Icon(icon, size: 13.5, color: badgeInk),
          const SizedBox(width: 4.5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: 12,
                color: badgeInk,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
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
