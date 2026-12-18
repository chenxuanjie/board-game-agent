import 'package:flutter/foundation.dart' show listEquals;

import '../../../features/assistant/models/rule_citation.dart'
    show PdfHighlightRect;

export '../../../features/assistant/models/rule_citation.dart'
    show PdfHighlightRect;

class DocumentHighlightTarget {
  const DocumentHighlightTarget({
    this.page,
    this.section,
    this.lineStart,
    this.lineEnd,
    this.quote,
    this.rects = const <PdfHighlightRect>[],
    this.anchorText,
    this.faqItemId,
  });

  final int? page, lineStart, lineEnd;
  final String? section, quote, anchorText, faqItemId;
  final List<PdfHighlightRect> rects;

  bool get hasMarkdownAnchor =>
      (lineStart ?? 0) > 0 ||
      section?.trim().isNotEmpty == true ||
      quote?.trim().isNotEmpty == true;

  bool get hasFaqAnchor =>
      faqItemId?.trim().isNotEmpty == true ||
      section?.trim().isNotEmpty == true ||
      quote?.trim().isNotEmpty == true ||
      anchorText?.trim().isNotEmpty == true;

  @override
  bool operator ==(Object other) =>
      other is DocumentHighlightTarget &&
      page == other.page &&
      section == other.section &&
      lineStart == other.lineStart &&
      lineEnd == other.lineEnd &&
      quote == other.quote &&
      anchorText == other.anchorText &&
      faqItemId == other.faqItemId &&
      listEquals(rects, other.rects);

  @override
  int get hashCode => Object.hash(
    page,
    section,
    lineStart,
    lineEnd,
    quote,
    anchorText,
    faqItemId,
    Object.hashAll(rects),
  );
}
