import 'dart:async';

import 'package:app_ai_assistant/app_ai_assistant.dart' as shared;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:url_launcher/url_launcher.dart' show LaunchMode, launchUrl;

import '../../../features/assistant/models/rule_document_title.dart';
import 'assistant_reference.dart';

import '../../../features/assistant/models/answer_source.dart';
import '../../../features/assistant/models/chat_message.dart';
import '../../../features/assistant/models/evidence_chunk.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../features/assistant/services/citation_text_sanitizer.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_motion.dart';
import 'assistant_theme.dart';
import 'rule_source_location.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.onSpeak,
    required this.palette,
    this.speaking = false,
    this.speakTooltip = 'Speak',
    this.onCopy,
    this.copyTooltip = 'Copy',
    this.onRetry,
    this.retryTooltip = 'Retry',
    this.onRegenerate,
    this.regenerateTooltip,
    this.onEdit,
    this.editTooltip,
    this.onTapLink,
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
  final bool speaking;
  final String speakTooltip;
  final VoidCallback? onCopy;
  final String copyTooltip;
  final VoidCallback? onRetry;
  final String retryTooltip;
  final VoidCallback? onRegenerate;
  final String? regenerateTooltip;
  final VoidCallback? onEdit;
  final String? editTooltip;
  final void Function(String text, String? href, String title)? onTapLink;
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
  Widget build(BuildContext context) {
    final isUser = message.role == ChatRole.user;
    final String displayText = isUser
        ? message.text
        : sanitizeAssistantCitationText(message.text);
    final appearance = palette.assistantAppearance;
    final bool hasAssistantAction = _hasAssistantAction;
    final bool hideProvenance =
        message.isStreaming || message.isCancelled || message.isIncomplete;
    final AnswerSource? visibleSource = hideProvenance
        ? null
        : (message.isFailed && message.source == AnswerSource.rulebook)
        ? null
        : message.source;
    final List<RuleCitation> visibleCitations =
        !message.isStreaming &&
            (message.isComplete || message.citations.isNotEmpty)
        ? message.citations
        : const <RuleCitation>[];
    final List<EvidenceChunk> visibleEvidence =
        !message.isStreaming && (!hideProvenance || message.evidence.isNotEmpty)
        ? message.evidence
        : const <EvidenceChunk>[];
    final referenceCount = referencePassages(
      assistantReferenceEntries(visibleCitations, visibleEvidence),
    ).length;
    final String? interruptedStatusLabel = _interruptedStatusLabel(displayText);
    final bool inlineSourceInActions =
        !message.isStreaming &&
        (visibleSource != null ||
            (onSourceTap != null && referenceCount > 0)) &&
        (hasAssistantAction || onSourceTap != null);
    final bool hasAssistantReferences =
        message.role == ChatRole.assistant &&
        ((!inlineSourceInActions && visibleSource != null) ||
            visibleEvidence.isNotEmpty ||
            visibleCitations.isNotEmpty);
    final Widget bubble = shared.AssistantMessageBubble(
      message: shared.AssistantMessage(
        id: message.id,
        role: isUser
            ? shared.AssistantRole.user
            : shared.AssistantRole.assistant,
        text: displayText,
        timestamp: message.timestamp,
        streaming: message.isStreaming,
      ),
      palette: appearance,
      userFillColor:
          hoverRevealActions || Theme.of(context).brightness == Brightness.dark
          ? palette.surfaceVariant
          : Color.lerp(palette.pageBackground, palette.surfaceVariant, .8),
      copy: copy.assistantCopy,
      streamingLabel: copy.streaming,
      timeHint: copy.localized('显示消息时间', 'Show message times'),
      onCopy: _canCopy ? onCopy : null,
      copyTooltip: isUser ? copy.localized('复制', 'Copy') : copyTooltip,
      onSpeak: _canSpeak ? onSpeak : null,
      speaking: speaking,
      speakTooltip: speakTooltip,
      onRetry: _canRetry ? onRetry : null,
      retryTooltip: retryTooltip,
      onRegenerate: _canRegenerate ? onRegenerate : null,
      regenerateTooltip:
          regenerateTooltip ?? copy.localized('重新生成', 'Regenerate'),
      onEdit: _canEdit ? onEdit : null,
      editTooltip: editTooltip ?? copy.localized('编辑', 'Edit'),
      onTapLink:
          onTapLink ??
          (_, String? href, _) => unawaited(_openMarkdownLink(context, href)),
      onCitationTap:
          !isUser && onReferenceTap != null && visibleCitations.isNotEmpty
          ? (int index) {
              if (index >= 0 && index < visibleCitations.length) {
                onReferenceTap!(index);
              }
            }
          : null,
      allowPartialActions: true,
      avatar: const _MessageAssistantAvatar(),
      showTimestamp: showTimestamp,
      onTap: onTap,
      showAssistantAvatar: showAssistantAvatar,
      showAssistantActionLabels: showAssistantActionLabels,
      maxWidth: maxWidth,
      desktopLayout: desktopLayout,
      revealActionsOnHover: hoverRevealActions,
      alwaysShowActions: isLatest || AppMotion.reduced(context),
      actionTrailing: inlineSourceInActions
          ? _SourceLabel(
              source: visibleSource,
              referenceCount: onSourceTap == null ? 0 : referenceCount,
              onTap: onSourceTap,
              messageId: message.id,
              desktopLayout: desktopLayout,
              palette: palette,
              copy: copy,
            )
          : interruptedStatusLabel != null
          ? _InterruptedStateBadge(
              label: interruptedStatusLabel,
              isCancelled: message.isCancelled,
              palette: palette,
            )
          : null,
      details: shared.AssistantResponseReveal(
        key: ValueKey('assistant-references-${message.id}'),
        visible: hasAssistantReferences && !message.isStreaming,
        child: _AssistantReferenceSection(
          source: inlineSourceInActions ? null : visibleSource,
          evidence: visibleEvidence,
          citations: visibleCitations,
          onReferenceTap: onReferenceTap,
          desktopLayout: desktopLayout,
          palette: palette,
          copy: copy,
        ),
      ),
    );
    final bool tintFailed = !isUser && message.isFailed;
    final bool tintInterrupted =
        !isUser &&
        !message.isFailed &&
        (message.isIncomplete || (message.isCancelled && !_isStopPlaceholder));
    if (!tintFailed && !tintInterrupted) return bubble;
    final Color accent = tintFailed ? palette.error : palette.warning;
    return Container(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: tintFailed ? 0.05 : 0.04),
        border: Border.all(
          color: accent.withValues(alpha: tintFailed ? 0.26 : 0.22),
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: bubble,
    );
  }

  Future<void> _openMarkdownLink(BuildContext context, String? href) async {
    final Uri? uri = shared.AssistantCitationLink.parse(href);
    if (uri == null) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // External browser handler may be unavailable.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(copy.localized('无法打开链接', 'Could not open link')),
          action: SnackBarAction(
            label: copy.localized('复制链接', 'Copy link'),
            onPressed: () => unawaited(
              Clipboard.setData(ClipboardData(text: uri.toString())),
            ),
          ),
        ),
      );
  }

  String? _interruptedStatusLabel(String displayText) {
    if (message.role != ChatRole.assistant) return null;
    if (message.isFailed) {
      return copy.localized('生成失败', 'Generation failed');
    }
    if (message.isCancelled) {
      final String trimmed = displayText.trim();
      if (trimmed == '已停止生成' || trimmed == 'Generation stopped') {
        return null;
      }
      return copy.localized('已停止生成', 'Generation stopped');
    }
    if (message.isIncomplete) {
      return copy.localized('回答已中断', 'Answer interrupted');
    }
    return null;
  }

  bool get _isStopPlaceholder {
    if (!message.isCancelled) return false;
    final String trimmed = sanitizeAssistantCitationText(message.text).trim();
    return trimmed.isEmpty ||
        trimmed == '已停止生成' ||
        trimmed == 'Generation stopped';
  }

  bool get _hasAssistantAction =>
      message.role == ChatRole.assistant &&
      (_canCopy || _canSpeak || _canRetry || _canRegenerate);

  bool get _canCopy {
    if (onCopy == null || message.isStreaming || _isStopPlaceholder) {
      return false;
    }
    if (message.role == ChatRole.user) return message.text.trim().isNotEmpty;
    return message.text.trim().isNotEmpty &&
        sanitizeAssistantCitationText(message.text).trim().isNotEmpty;
  }

  bool get _canEdit =>
      onEdit != null &&
      message.role == ChatRole.user &&
      message.text.trim().isNotEmpty;

  bool get _canRegenerate =>
      onRegenerate != null &&
      message.role == ChatRole.assistant &&
      message.isComplete &&
      !message.isStreaming &&
      !message.canRetry;

  bool get _canSpeak =>
      onSpeak != null &&
      message.role == ChatRole.assistant &&
      message.isComplete &&
      sanitizeAssistantCitationText(message.text).trim().isNotEmpty;

  bool get _canRetry =>
      message.role == ChatRole.assistant &&
      !message.isStreaming &&
      message.canRetry &&
      message.retryPrompt?.trim().isNotEmpty == true &&
      onRetry != null;
}

class _InterruptedStateBadge extends StatelessWidget {
  const _InterruptedStateBadge({
    required this.label,
    required this.isCancelled,
    required this.palette,
  });

  final String label;
  final bool isCancelled;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final Color foreground = isCancelled ? palette.warning : palette.error;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isCancelled
                ? Icons.stop_circle_outlined
                : Icons.error_outline_rounded,
            size: 13,
            color: foreground,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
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
    this.desktopLayout = false,
    required this.palette,
    required this.copy,
  });

  final AnswerSource? source;
  final List<EvidenceChunk> evidence;
  final List<RuleCitation> citations;
  final ValueChanged<int>? onReferenceTap;
  final bool desktopLayout;
  final AppPalette palette;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final entries = assistantReferenceEntries(citations, evidence);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (source != null)
            _SourceLabel(source: source!, palette: palette, copy: copy),
          if (entries.isNotEmpty) ...[
            if (source != null) const SizedBox(height: 6),
            _CitationList(
              citations: entries,
              palette: palette,
              copy: copy,
              desktopLayout: desktopLayout,
              onCitationTap: onReferenceTap,
            ),
          ],
        ],
      ),
    );
  }
}

class _CitationList extends StatefulWidget {
  const _CitationList({
    required this.citations,
    required this.palette,
    required this.copy,
    this.desktopLayout = false,
    this.onCitationTap,
  });

  final List<({int index, RuleCitation citation})> citations;
  final AppPalette palette;
  final AppCopy copy;
  final bool desktopLayout;
  final ValueChanged<int>? onCitationTap;

  @override
  State<_CitationList> createState() => _CitationListState();
}

class _CitationListState extends State<_CitationList> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final groups = referencePassages(widget.citations);
    final copy = widget.copy,
        palette = widget.palette,
        onCitationTap = widget.onCitationTap;
    final limit = groups.length <= 4
        ? groups.length
        : groups.length < 8
        ? 3
        : 4;
    final visible = expanded ? groups.length : limit;
    final Set<int> disambiguate = disambiguatedCitationIndices(
      groups
          .map((group) => group.entryFor(null).citation)
          .toList(growable: false),
    );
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
        for (int i = 0; i < visible; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _CitationItem(
              citation: groups[i].entryFor(null).citation,
              mergedPages: groups[i].pageLabel(copy),
              documentTitle: groups[i].title(copy),
              palette: palette,
              copy: copy,
              disambiguateEdition: disambiguate.contains(i),
              desktopLayout: widget.desktopLayout,
              onTap: onCitationTap == null
                  ? null
                  : () => onCitationTap(groups[i].entryFor(null).index),
            ),
          ),
        if (groups.length > limit)
          TextButton.icon(
            onPressed: () => setState(() => expanded = !expanded),
            icon: Icon(
              expanded ? Icons.expand_less : Icons.expand_more,
              size: 18,
            ),
            label: Text(
              expanded
                  ? copy.localized('收起引用', 'Show fewer sources')
                  : copy.localized(
                      '查看其余 ${groups.length - limit} 条引用',
                      'Show ${groups.length - limit} more sources',
                    ),
            ),
          ),
      ],
    );
  }
}

class _CitationItem extends StatelessWidget {
  const _CitationItem({
    required this.citation,
    this.mergedPages,
    this.documentTitle,
    required this.palette,
    required this.copy,
    this.disambiguateEdition = false,
    this.desktopLayout = false,
    this.onTap,
  });

  final RuleCitation citation;
  final String? mergedPages;
  final String? documentTitle;
  final VoidCallback? onTap;
  final AppPalette palette;
  final AppCopy copy;
  final bool disambiguateEdition;
  final bool desktopLayout;

  @override
  Widget build(BuildContext context) {
    final bool isWeb =
        citation.sourceType == 'web' ||
        citation.sourceType == 'web_search' ||
        citation.permalink != null;
    final effectiveTap = onTap;
    final path = citation.path ?? citation.sourceId;
    final rawName = path.replaceAll('\\', '/').split('/').last;
    final title =
        documentTitle ??
        (citation.isIndexedPassage ? citation.displaySectionTitle : null) ??
        (isWeb
            ? citation.title ?? copy.localized('联网网页', 'Web page')
            : ruleDocumentTitle(
                path,
                title: citation.title,
                language: copy.language,
              ));
    final quote = citation.quote?.trim().replaceAll(RegExp(r'\s+'), ' ');
    final bool hasStructuredRuleMetadata =
        citation.evidenceId != null ||
        citation.sourceAuthority != null ||
        citation.editionScope != null ||
        citation.edition != null ||
        citation.rulesetLabel != null ||
        citation.author != null ||
        (citation.section?.trim().isNotEmpty ?? false);
    final baseDetail = isWeb && !hasStructuredRuleMetadata
        ? shared.AssistantCitationLink.parse(
            citation.permalink ?? citation.url,
          )?.host
        : formatRuleSourceLocation(
                citation,
                copy,
                title: title,
                compact: true,
                disambiguateEdition: disambiguateEdition,
                includePage: mergedPages == null,
                includePassageLocation: mergedPages == null,
              ) ??
              (quote == null || documentTitle != null || mergedPages != null
                  ? null
                  : String.fromCharCodes(quote.runes.take(60)));
    final detail = mergedPages == null
        ? baseDetail
        : [?baseDetail, mergedPages!].join(' · ');
    final String? displayDetail =
        detail != null &&
            detail.trim().isNotEmpty &&
            detail.toLowerCase() != title.toLowerCase() &&
            detail.toLowerCase() != rawName.toLowerCase()
        ? detail
        : null;
    final foreground = palette.textPrimary;
    final secondaryForeground = palette.textSecondary;
    final item = Container(
      width: double.infinity,
      constraints: BoxConstraints(
        minHeight: effectiveTap != null && !desktopLayout ? 48 : 0,
      ),
      padding: effectiveTap != null
          ? const EdgeInsets.symmetric(horizontal: 11, vertical: 8)
          : const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: palette.primaryContainer.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Icon(
            isWeb ? Icons.language_rounded : Icons.menu_book_rounded,
            size: effectiveTap != null ? 16 : 15,
            color: palette.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  ruleHeading(citation, title, copy),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: foreground,
                    fontSize: onTap != null ? 13.5 : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (displayDetail != null)
                  Text(
                    keepCitationPageTogether(displayDetail),
                    maxLines: mergedPages == null ? 2 : null,
                    overflow: mergedPages == null
                        ? TextOverflow.ellipsis
                        : TextOverflow.clip,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: secondaryForeground,
                      fontSize: onTap != null ? 12.5 : null,
                    ),
                  ),
              ],
            ),
          ),
          if (effectiveTap != null) ...<Widget>[
            const SizedBox(width: 6),
            Icon(
              isWeb &&
                      !citation.isIndexedPassage &&
                      !citation.isStructuredFaqCitation
                  ? Icons.open_in_new_rounded
                  : Icons.chevron_right_rounded,
              size: isWeb ? 14 : 16,
              color: palette.textSecondary,
            ),
          ],
        ],
      ),
    );
    return effectiveTap == null
        ? item
        : Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: effectiveTap,
              borderRadius: BorderRadius.circular(10),
              child: item,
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
    this.desktopLayout = false,
    this.onTap,
  });

  final AnswerSource? source;
  final int referenceCount;
  final String? messageId;
  final bool desktopLayout;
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
            shared.AssistantVectorIcon(
              glyph: shared.AssistantVectorGlyph.spark,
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
                constraints: BoxConstraints(
                  minWidth: desktopLayout ? 0 : 48,
                  minHeight: desktopLayout ? 32 : 48,
                ),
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
