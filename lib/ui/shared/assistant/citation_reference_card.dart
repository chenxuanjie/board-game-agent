import 'dart:async';
import 'dart:math' as math;

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantCitationLink;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../features/assistant/models/rule_document_title.dart';
import 'assistant_reference.dart';
import 'rule_source_location.dart';

bool isWebRuleCitation(RuleCitation citation) =>
    !citation.isStructuredFaqCitation &&
    (citation.sourceType == 'web' ||
        citation.sourceType == 'web_search' ||
        citation.permalink != null);

String resolveRuleCitationTitle(
  RuleCitation citation,
  AppCopy copy, {
  String? fallbackPath,
  String? resourceTitle,
}) {
  if (citation.isIndexedPassage && citation.displaySectionTitle != null) {
    return citation.displaySectionTitle!;
  }
  if (isWebRuleCitation(citation)) {
    final String? trimmed = citation.title?.trim();
    return trimmed != null && trimmed.isNotEmpty
        ? trimmed
        : copy.localized('联网网页', 'Web page');
  }
  final String? citedTitle = citation.title?.trim();
  final String? preferredTitle = citedTitle != null && citedTitle.isNotEmpty
      ? citedTitle
      : resourceTitle;
  return ruleDocumentTitle(
    fallbackPath ?? citation.sourceId,
    title: preferredTitle,
    language: copy.language,
  );
}

/// Clean reference card showing title, concise metadata, optional highlighted
/// adopted passage with context, and a plain open action.
class CitationReferenceCard extends StatefulWidget {
  const CitationReferenceCard({
    super.key,
    required this.citation,
    required this.title,
    required this.palette,
    required this.copy,
    this.cardKey,
    this.selected = false,
    this.pulseRequest = 0,
    this.disambiguateEdition = false,
    this.mergedPages,
    this.onOpenDocument,
    this.openDocumentLabel,
    this.onOpenUrl,
    this.compact = true,
  });

  final RuleCitation citation;
  final String title;
  final AppPalette palette;
  final AppCopy copy;
  final Key? cardKey;
  final bool selected;
  final int pulseRequest;
  final bool disambiguateEdition;
  final String? mergedPages;
  final VoidCallback? onOpenDocument;
  final String? openDocumentLabel;
  final ValueChanged<Uri>? onOpenUrl;
  final bool compact;

  @override
  State<CitationReferenceCard> createState() => _CitationReferenceCardState();
}

class _CitationReferenceCardState extends State<CitationReferenceCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );
    if (widget.pulseRequest > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _triggerPulse());
    }
  }

  @override
  void didUpdateWidget(covariant CitationReferenceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulseRequest > 0 &&
        widget.pulseRequest != oldWidget.pulseRequest) {
      _triggerPulse();
    } else if (!widget.selected && _pulseController.isAnimating) {
      _pulseController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  void _triggerPulse() {
    if (!mounted || widget.pulseRequest <= 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulseController.value = 0.0;
      return;
    }
    _pulseController.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final RuleCitation citation = widget.citation;
    final AppPalette palette = widget.palette;
    final AppCopy copy = widget.copy;
    final Uri? publicUri = AssistantCitationLink.parse(
      citation.permalink ?? citation.url,
    );
    final String? individualMeta = formatRuleSourceLocation(
      citation,
      copy,
      title: widget.title,
      compact: true,
      disambiguateEdition: widget.disambiguateEdition,
      includePage: widget.mergedPages == null,
      includePassageLocation: widget.mergedPages == null,
    );
    final String? meta = widget.mergedPages == null
        ? individualMeta
        : [?individualMeta, widget.mergedPages!].join(' · ');
    final bool hasPassage =
        citation.hasExcerpt || (citation.quote?.trim().isNotEmpty ?? false);
    final String openLabel =
        widget.openDocumentLabel ??
        (citation.isIndexedPassage
            ? copy.localized('查看对应规则', 'View cited passage')
            : copy.localized('打开原文', 'Open source'));

    final Widget content = Column(
      key: widget.cardKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          widget.title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: palette.textPrimary,
          ),
        ),
        if (meta != null && meta.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          SelectableText(
            meta,
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: palette.textSecondary,
            ),
          ),
        ],
        if (hasPassage) ...<Widget>[
          const SizedBox(height: 7),
          _buildExcerpt(palette, copy, citation),
        ],
        if (publicUri != null && widget.onOpenDocument == null) ...<Widget>[
          const SizedBox(height: 4),
          _buildWebFooter(context, palette, copy, publicUri),
        ] else if (widget.onOpenDocument != null) ...<Widget>[
          const SizedBox(height: 2),
          TextButton(
            onPressed: widget.onOpenDocument,
            style: TextButton.styleFrom(
              foregroundColor: palette.textPrimary,
              minimumSize: Size(0, widget.compact ? 36 : 48),
              tapTargetSize: widget.compact
                  ? MaterialTapTargetSize.shrinkWrap
                  : MaterialTapTargetSize.padded,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.open_in_new_rounded, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    openLabel,
                    style: const TextStyle(fontSize: 13.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );

    return Semantics(
      selected: widget.selected,
      child: AnimatedBuilder(
        animation: _pulseController,
        child: content,
        builder: (BuildContext _, Widget? child) {
          final bool pulsing = _pulseController.isAnimating;
          final double wave = pulsing
              ? (1 - math.cos(_pulseController.value * math.pi * 4)) / 2
              : 0.0;
          return Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: widget.selected
                  ? palette.primaryContainer.withValues(
                      alpha: 0.45 + wave * 0.30,
                    )
                  : palette.surface,
              border: Border.all(
                color: pulsing
                    ? palette.primary.withValues(alpha: 0.55 + wave * 0.40)
                    : widget.selected
                    ? palette.focusRing
                    : palette.outline,
              ),
              borderRadius: BorderRadius.circular(11),
              boxShadow: pulsing
                  ? <BoxShadow>[
                      BoxShadow(
                        color: palette.primary.withValues(
                          alpha: 0.16 + wave * 0.24,
                        ),
                        spreadRadius: 1.0 + wave * 3.5,
                        blurRadius: wave * 8.0,
                      ),
                    ]
                  : null,
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap:
                  widget.onOpenDocument ??
                  (publicUri == null || widget.onOpenUrl == null
                      ? null
                      : () => widget.onOpenUrl!(publicUri)),
              child: child,
            ),
          );
        },
      ),
    );
  }

  Widget _buildExcerpt(
    AppPalette palette,
    AppCopy copy,
    RuleCitation citation,
  ) {
    final String? match = citation.excerptMatch;
    final String? full = citation.excerptFull;
    final bool hasHighlight = match != null && match.isNotEmpty;
    final bool canToggle = full != null && full.trim().isNotEmpty;
    final TextStyle contextStyle = TextStyle(
      fontSize: 13.5,
      height: 1.55,
      color: hasHighlight ? palette.textSecondary : palette.textPrimary,
    );
    final TextStyle highlightStyle = TextStyle(
      fontSize: 13.5,
      height: 1.55,
      color: palette.textPrimary,
      fontWeight: FontWeight.w600,
      backgroundColor: palette.warning.withValues(alpha: 0.28),
    );

    final List<InlineSpan> spans = <InlineSpan>[];
    if (_expanded && canToggle) {
      _appendWithHighlight(spans, full, match, contextStyle, highlightStyle);
    } else if (citation.hasExcerpt) {
      if (citation.excerptBefore != null) {
        spans.add(TextSpan(text: citation.excerptBefore, style: contextStyle));
      }
      if (hasHighlight) {
        spans.add(TextSpan(text: match, style: highlightStyle));
      }
      if (citation.excerptAfter != null) {
        spans.add(TextSpan(text: citation.excerptAfter, style: contextStyle));
      }
      if (spans.isEmpty && canToggle) {
        spans.add(TextSpan(text: full, style: contextStyle));
      }
    } else {
      spans.add(TextSpan(text: citation.quote!.trim(), style: contextStyle));
    }

    final Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SelectableText.rich(TextSpan(children: spans)),
        if (canToggle)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: Text(
                  _expanded
                      ? copy.localized('收起', 'Show less')
                      : copy.localized('展开完整条款', 'Show full passage'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: palette.textSecondary,
                    decoration: TextDecoration.underline,
                    decorationColor: palette.textSecondary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    if (!hasHighlight) return body;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: palette.surfaceContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(
            width: 2.5,
            color: palette.warning.withValues(alpha: 0.72),
          ),
        ),
      ),
      child: body,
    );
  }

  void _appendWithHighlight(
    List<InlineSpan> spans,
    String full,
    String? match,
    TextStyle contextStyle,
    TextStyle highlightStyle,
  ) {
    if (match != null && match.isNotEmpty) {
      final int index = full.indexOf(match);
      if (index >= 0) {
        if (index > 0) {
          spans.add(
            TextSpan(text: full.substring(0, index), style: contextStyle),
          );
        }
        spans.add(TextSpan(text: match, style: highlightStyle));
        final int end = index + match.length;
        if (end < full.length) {
          spans.add(TextSpan(text: full.substring(end), style: contextStyle));
        }
        return;
      }
    }
    spans.add(TextSpan(text: full, style: contextStyle));
  }

  Widget _buildWebFooter(
    BuildContext context,
    AppPalette palette,
    AppCopy copy,
    Uri uri,
  ) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            uri.host,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: palette.textSecondary),
          ),
        ),
        IconButton(
          tooltip: copy.localized('复制链接', 'Copy link'),
          icon: Icon(
            Icons.copy_rounded,
            size: 16,
            color: palette.textSecondary,
          ),
          constraints: BoxConstraints.tightFor(
            width: widget.compact ? 32 : 48,
            height: widget.compact ? 32 : 48,
          ),
          padding: EdgeInsets.zero,
          visualDensity: widget.compact
              ? VisualDensity.compact
              : VisualDensity.standard,
          onPressed: () async {
            var ok = true;
            try {
              await Clipboard.setData(ClipboardData(text: uri.toString()));
            } catch (_) {
              ok = false;
            }
            if (context.mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text(
                    ok
                        ? copy.localized('链接已复制', 'Link copied')
                        : copy.localized('复制失败，请重试', 'Could not copy link'),
                  ),
                ),
              );
            }
          },
        ),
        if (widget.onOpenUrl != null)
          TextButton.icon(
            onPressed: () => widget.onOpenUrl!(uri),
            style: TextButton.styleFrom(
              foregroundColor: palette.textPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size(0, widget.compact ? 32 : 48),
              tapTargetSize: widget.compact
                  ? MaterialTapTargetSize.shrinkWrap
                  : MaterialTapTargetSize.padded,
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: Text(
              copy.localized('打开原帖', 'Open link'),
              style: const TextStyle(fontSize: 13),
            ),
          ),
      ],
    );
  }
}

/// Modal sheet displaying the same clean citation cards on mobile / narrow screens.
Future<void> showCitationReferencesSheet(
  BuildContext context, {
  required List<({int index, RuleCitation citation})> references,
  required AppPalette palette,
  required AppCopy copy,
  required String Function(RuleCitation citation) resolveTitle,
  required ValueChanged<int> onOpenReference,
  int? initialIndex,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: palette.pageBackground,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (BuildContext sheetContext) {
      return _CitationReferencesSheetBody(
        references: references,
        palette: palette,
        copy: copy,
        resolveTitle: resolveTitle,
        onOpenReference: onOpenReference,
        initialIndex: initialIndex,
        onClose: () => Navigator.of(sheetContext).pop(),
      );
    },
  );
}

class _CitationReferencesSheetBody extends StatefulWidget {
  const _CitationReferencesSheetBody({
    required this.references,
    required this.palette,
    required this.copy,
    required this.resolveTitle,
    required this.onOpenReference,
    required this.onClose,
    this.initialIndex,
  });

  final List<({int index, RuleCitation citation})> references;
  final AppPalette palette;
  final AppCopy copy;
  final String Function(RuleCitation citation) resolveTitle;
  final ValueChanged<int> onOpenReference;
  final VoidCallback onClose;
  final int? initialIndex;

  @override
  State<_CitationReferencesSheetBody> createState() =>
      _CitationReferencesSheetBodyState();
}

class _CitationReferencesSheetBodyState
    extends State<_CitationReferencesSheetBody> {
  final GlobalKey _targetKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.initialIndex != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final BuildContext? targetContext = _targetKey.currentContext;
        if (targetContext == null) return;
        unawaited(
          Scrollable.ensureVisible(
            targetContext,
            alignment: 0.12,
            duration: AppMotion.duration(context, AppMotion.scroll),
            curve: AppMotion.curve,
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = widget.palette;
    final AppCopy copy = widget.copy;
    final groups = groupAssistantReferenceEntries(
      widget.references,
    ).expand((g) => g.passages).toList();
    final Set<int> disambiguate = disambiguatedCitationIndices(
      groups
          .map((group) => group.entryFor(widget.initialIndex).citation)
          .toList(growable: false),
    );
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.62,
      minChildSize: 0.35,
      maxChildSize: 0.92,
      builder: (BuildContext _, ScrollController scrollController) {
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.outline,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
              child: Row(
                children: <Widget>[
                  Text(
                    copy.localized('回答引用', 'Answer sources'),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: copy.localized('关闭', 'Close'),
                    onPressed: widget.onClose,
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                    ),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.outline),
            Expanded(
              child: SingleChildScrollView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                child: Column(
                  children: <Widget>[
                    for (int i = 0; i < groups.length; i++)
                      Builder(
                        builder: (BuildContext _) {
                          final group = groups[i];
                          final entry = group.entryFor(widget.initialIndex);
                          final bool isTarget = group.containsIndex(
                            widget.initialIndex,
                          );
                          return CitationReferenceCard(
                            key: isTarget ? _targetKey : null,
                            cardKey: ValueKey(
                              'sheet-rule-source-${entry.index}',
                            ),
                            citation: entry.citation,
                            title:
                                (group.title(copy) == null
                                    ? null
                                    : entry.citation.displaySectionTitle) ??
                                (isWebRuleCitation(entry.citation)
                                    ? null
                                    : group.title(copy)) ??
                                widget.resolveTitle(entry.citation),
                            mergedPages: group.title(copy) == null
                                ? null
                                : group.pageLabel(copy),
                            palette: palette,
                            copy: copy,
                            selected: isTarget,
                            pulseRequest: isTarget ? 1 : 0,
                            disambiguateEdition: disambiguate.contains(i),
                            compact: false,
                            onOpenDocument:
                                entry.citation.isIndexedPassage ||
                                    entry.citation.resourceId != null ||
                                    !isWebRuleCitation(entry.citation) ||
                                    AssistantCitationLink.parse(
                                          entry.citation.permalink ??
                                              entry.citation.url,
                                        ) ==
                                        null
                                ? () {
                                    widget.onClose();
                                    widget.onOpenReference(entry.index);
                                  }
                                : null,
                            openDocumentLabel:
                                entry.citation.isStructuredFaqCitation
                                ? copy.localized('查看 FAQ 条目', 'View FAQ entry')
                                : null,
                            onOpenUrl: (_) {
                              widget.onClose();
                              widget.onOpenReference(entry.index);
                            },
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
