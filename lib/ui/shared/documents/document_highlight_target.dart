class DocumentHighlightTarget {
  const DocumentHighlightTarget({
    this.page,
    this.section,
    this.lineStart,
    this.lineEnd,
    this.quote,
  });

  final int? page, lineStart, lineEnd;
  final String? section, quote;

  bool get hasMarkdownAnchor =>
      (lineStart ?? 0) > 0 ||
      section?.trim().isNotEmpty == true ||
      quote?.trim().isNotEmpty == true;

  @override
  bool operator ==(Object other) =>
      other is DocumentHighlightTarget &&
      page == other.page &&
      section == other.section &&
      lineStart == other.lineStart &&
      lineEnd == other.lineEnd &&
      quote == other.quote;

  @override
  int get hashCode => Object.hash(page, section, lineStart, lineEnd, quote);
}
