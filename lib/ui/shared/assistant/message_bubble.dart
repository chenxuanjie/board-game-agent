import '../../../features/assistant/models/rule_document_title.dart';
import 'assistant_reference.dart';
import 'package:app_ai_assistant/app_ai_assistant.dart' as shared;
import 'package:flutter/material.dart';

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
    final List<RuleCitation> visibleCitations = message.isComplete
        ? message.citations
        : const <RuleCitation>[];
    final List<EvidenceChunk> visibleEvidence = hideProvenance
        ? const <EvidenceChunk>[]
        : message.evidence;
    final referenceCount = assistantReferenceEntries(
      visibleCitations,
      visibleEvidence,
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
    return shared.AssistantMessageBubble(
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
      copyTooltip: copyTooltip,
      onSpeak: _canSpeak ? onSpeak : null,
      speaking: speaking,
      speakTooltip: speakTooltip,
      onRetry: _canRetry ? onRetry : null,
      retryTooltip: retryTooltip,
      allowPartialActions: !message.isFailed,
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
          palette: palette,
          copy: copy,
        ),
      ),
    );
  }

  String? _interruptedStatusLabel(String displayText) {
    if (message.role != ChatRole.assistant) return null;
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

  bool get _hasAssistantAction => _canCopy || _canSpeak || _canRetry;

  bool get _canCopy =>
      message.role == ChatRole.assistant &&
      !message.isStreaming &&
      !message.isFailed &&
      !_isStopPlaceholder &&
      message.text.trim().isNotEmpty &&
      sanitizeAssistantCitationText(message.text).trim().isNotEmpty &&
      onCopy != null;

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

  final List<({int index, RuleCitation citation})> citations;
  final AppPalette palette;
  final AppCopy copy;
  final ValueChanged<int>? onCitationTap;

  @override
  Widget build(BuildContext context) {
    final Set<int> disambiguate = disambiguatedCitationIndices(
      citations.map((entry) => entry.citation).toList(growable: false),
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
        for (int i = 0; i < citations.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _CitationItem(
              citation: citations[i].citation,
              palette: palette,
              copy: copy,
              disambiguateEdition: disambiguate.contains(i),
              onTap: onCitationTap == null
                  ? null
                  : () => onCitationTap!(citations[i].index),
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
    this.disambiguateEdition = false,
    this.onTap,
  });

  final RuleCitation citation;
  final VoidCallback? onTap;
  final AppPalette palette;
  final AppCopy copy;
  final bool disambiguateEdition;

  @override
  Widget build(BuildContext context) {
    final bool isWeb =
        citation.sourceType == 'web' ||
        citation.sourceType == 'web_search' ||
        citation.permalink != null;
    final path = citation.path ?? citation.sourceId;
    final rawName = path.replaceAll('\\', '/').split('/').last;
    final title = isWeb
        ? citation.title ?? copy.localized('联网网页', 'Web page')
        : ruleDocumentTitle(
            path,
            title: citation.title,
            language: copy.language,
          );
    final quote = citation.quote?.trim().replaceAll(RegExp(r'\s+'), ' ');
    final bool hasStructuredRuleMetadata =
        citation.evidenceId != null ||
        citation.sourceAuthority != null ||
        citation.editionScope != null ||
        citation.edition != null ||
        citation.rulesetLabel != null ||
        citation.author != null ||
        (citation.section?.trim().isNotEmpty ?? false);
    final detail = isWeb && !hasStructuredRuleMetadata
        ? shared.AssistantCitationLink.parse(
            citation.permalink ?? citation.url,
          )?.host
        : formatRuleSourceLocation(
                citation,
                copy,
                title: title,
                compact: true,
                disambiguateEdition: disambiguateEdition,
              ) ??
              (quote == null
                  ? null
                  : String.fromCharCodes(quote.runes.take(60)));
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
                if (detail != null &&
                    detail.trim().isNotEmpty &&
                    detail.toLowerCase() != title.toLowerCase() &&
                    detail.toLowerCase() != rawName.toLowerCase())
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
