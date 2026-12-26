/// A normalized highlight rectangle (`0..1`, top-left origin) on a PDF page.
class PdfHighlightRect {
  const PdfHighlightRect({
    required this.page,
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
  });

  final int page;
  final double x0;
  final double y0;
  final double x1;
  final double y1;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'page': page,
    'x0': x0,
    'y0': y0,
    'x1': x1,
    'y1': y1,
  };

  static PdfHighlightRect? tryFromMap(Object? raw) {
    if (raw is! Map) return null;
    final Object? pageRaw = raw['page'];
    final Object? x0Raw = raw['x0'];
    final Object? y0Raw = raw['y0'];
    final Object? x1Raw = raw['x1'];
    final Object? y1Raw = raw['y1'];
    if (pageRaw is! int || pageRaw < 1) return null;
    if (x0Raw is! num || y0Raw is! num || x1Raw is! num || y1Raw is! num) {
      return null;
    }
    final double x0 = x0Raw.toDouble();
    final double y0 = y0Raw.toDouble();
    final double x1 = x1Raw.toDouble();
    final double y1 = y1Raw.toDouble();
    if (!x0.isFinite || !y0.isFinite || !x1.isFinite || !y1.isFinite) {
      return null;
    }
    if (x0 < 0 || x1 > 1 || x0 >= x1 || y0 < 0 || y1 > 1 || y0 >= y1) {
      return null;
    }
    return PdfHighlightRect(page: pageRaw, x0: x0, y0: y0, x1: x1, y1: y1);
  }

  static List<PdfHighlightRect> parseList(Object? raw) {
    if (raw is! List || raw.isEmpty) return const <PdfHighlightRect>[];
    final List<PdfHighlightRect> parsed = <PdfHighlightRect>[];
    for (final Object? item in raw.take(12)) {
      final PdfHighlightRect? rect = tryFromMap(item);
      if (rect != null) parsed.add(rect);
    }
    return parsed.isEmpty
        ? const <PdfHighlightRect>[]
        : List<PdfHighlightRect>.unmodifiable(parsed);
  }

  @override
  bool operator ==(Object other) =>
      other is PdfHighlightRect &&
      page == other.page &&
      x0 == other.x0 &&
      y0 == other.y0 &&
      x1 == other.x1 &&
      y1 == other.y1;

  @override
  int get hashCode => Object.hash(page, x0, y0, x1, y1);
}

/// A verified citation resolved by the application from a rule source ID.
class RuleCitation {
  const RuleCitation({
    required this.sourceType,
    required this.sourceId,
    this.title,
    this.path,
    this.url,
    this.language,
    this.page,
    this.lineStart,
    this.lineEnd,
    this.section,
    this.quote,
    this.excerptBefore,
    this.excerptMatch,
    this.excerptAfter,
    this.excerptFull,
    this.rects = const <PdfHighlightRect>[],
    this.anchorText,
    this.fileSha256,
    this.edition,
    this.publicationRevision,
    this.evidenceId,
    this.resourceId,
    this.sourceAuthority,
    this.contentOrigin,
    this.editionScope,
    this.expansionId,
    this.expansionLabel,
    this.sourceLanguage,
    this.pageEnd,
    this.rulesetLabel,
    this.permalink,
    this.author,
    this.postedAt,
    this.retrievedAt,
    this.updatedAt,
    this.group,
    this.rulesetId,
    this.knowledgeReleaseId,
    this.documentType,
    this.faqItemId,
  });

  final String sourceType;
  final String sourceId;
  final String? title;
  final String? path;
  final String? url;
  final String? language;
  final int? page;
  final int? lineStart;
  final int? lineEnd;
  final String? section;
  final String? quote;
  final String? excerptBefore;
  final String? excerptMatch;
  final String? excerptAfter;
  final String? excerptFull;
  final List<PdfHighlightRect> rects;
  final String? anchorText;
  final String? fileSha256;
  final String? edition;
  final int? publicationRevision;
  final String? evidenceId;
  final String? resourceId;
  final String? sourceAuthority;
  final String? contentOrigin;
  final String? editionScope;
  final String? expansionId;
  final String? expansionLabel;
  final String? sourceLanguage;
  final int? pageEnd;
  final String? rulesetLabel;
  final String? permalink;
  final String? author;
  final String? postedAt;
  final String? retrievedAt;
  final String? updatedAt;
  final String? group;
  final String? rulesetId;
  final String? knowledgeReleaseId;
  final String? documentType;
  final String? faqItemId;

  bool get isIndexedPassage =>
      resourceId == null &&
      evidenceId != null &&
      sourceType != 'web_search' &&
      publicationRevision != null &&
      (section != null || title != null);

  String? get displaySectionTitle {
    final leaf = section?.split(' > ').last.trim();
    if (leaf == null || leaf.isEmpty) return null;
    return leaf;
  }

  bool get isStructuredFaqCitation =>
      documentType == 'faq' &&
      (faqItemId?.trim().isNotEmpty ?? false) &&
      (resourceId?.trim().isNotEmpty ?? false) &&
      (fileSha256?.trim().isNotEmpty ?? false) &&
      publicationRevision != null;

  bool get hasExcerpt =>
      (excerptBefore?.trim().isNotEmpty ?? false) ||
      (excerptMatch?.trim().isNotEmpty ?? false) ||
      (excerptAfter?.trim().isNotEmpty ?? false) ||
      (excerptFull?.trim().isNotEmpty ?? false);

  static String? _nonEmptyString(Object? value) {
    if (value is! String) return null;
    return value.trim().isEmpty ? null : value;
  }

  RuleCitation withPassage(Map<String, dynamic> passage) {
    final before = _nonEmptyString(passage['before']);
    final match = _nonEmptyString(passage['match']);
    final after = _nonEmptyString(passage['after']);
    final full = _nonEmptyString(passage['full']);
    final parsedRects = PdfHighlightRect.parseList(passage['rects']);
    final anchor = _nonEmptyString(passage['anchorText']);
    if (before == null &&
        match == null &&
        after == null &&
        full == null &&
        parsedRects.isEmpty &&
        anchor == null) {
      return this;
    }
    return RuleCitation(
      sourceType: sourceType,
      sourceId: sourceId,
      title: title,
      path: path,
      url: url,
      language: language,
      page: page,
      lineStart: lineStart,
      lineEnd: lineEnd,
      section: section,
      quote: quote ?? match,
      excerptBefore: before ?? excerptBefore,
      excerptMatch: match ?? excerptMatch,
      excerptAfter: after ?? excerptAfter,
      excerptFull: full ?? excerptFull,
      rects: parsedRects.isNotEmpty ? parsedRects : rects,
      anchorText: anchor ?? anchorText,
      fileSha256: fileSha256,
      edition: edition,
      publicationRevision: publicationRevision,
      evidenceId: evidenceId,
      resourceId: resourceId,
      sourceAuthority: sourceAuthority,
      contentOrigin: contentOrigin,
      editionScope: editionScope,
      expansionId: expansionId,
      expansionLabel: expansionLabel,
      sourceLanguage: sourceLanguage,
      pageEnd: pageEnd,
      rulesetLabel: rulesetLabel,
      permalink: permalink,
      author: author,
      postedAt: postedAt,
      retrievedAt: retrievedAt,
      updatedAt: updatedAt,
      group: group,
      rulesetId: rulesetId,
      knowledgeReleaseId: knowledgeReleaseId,
      documentType: documentType,
      faqItemId: faqItemId,
    );
  }

  Map<String, dynamic> toMap({bool includeQuote = true}) => <String, dynamic>{
    'sourceType': sourceType,
    'sourceId': sourceId,
    if (title != null) 'title': title,
    if (path != null) 'path': path,
    if (url != null) 'url': url,
    if (language != null) 'language': language,
    if (page != null) 'page': page,
    if (lineStart != null) 'lineStart': lineStart,
    if (lineEnd != null) 'lineEnd': lineEnd,
    if (section != null) 'section': section,
    if (includeQuote && quote != null) 'quote': quote,
    if (includeQuote && excerptBefore != null) 'excerptBefore': excerptBefore,
    if (includeQuote && excerptMatch != null) 'excerptMatch': excerptMatch,
    if (includeQuote && excerptAfter != null) 'excerptAfter': excerptAfter,
    if (includeQuote && excerptFull != null) 'excerptFull': excerptFull,
    if (includeQuote && rects.isNotEmpty)
      'rects': rects.map((PdfHighlightRect r) => r.toMap()).toList(),
    if (includeQuote && anchorText != null) 'anchorText': anchorText,
    if (fileSha256 != null) 'fileSha256': fileSha256,
    if (edition != null) 'edition': edition,
    if (publicationRevision != null) 'publicationRevision': publicationRevision,
    if (evidenceId != null) 'evidenceId': evidenceId,
    if (resourceId != null) 'resourceId': resourceId,
    if (sourceAuthority != null) 'sourceAuthority': sourceAuthority,
    if (contentOrigin != null) 'contentOrigin': contentOrigin,
    if (editionScope != null) 'editionScope': editionScope,
    if (expansionId != null) 'expansionId': expansionId,
    if (expansionLabel != null) 'expansionLabel': expansionLabel,
    if (sourceLanguage != null) 'sourceLanguage': sourceLanguage,
    if (pageEnd != null) 'pageEnd': pageEnd,
    if (rulesetLabel != null) 'rulesetLabel': rulesetLabel,
    if (permalink != null) 'permalink': permalink,
    if (author != null) 'author': author,
    if (postedAt != null) 'postedAt': postedAt,
    if (retrievedAt != null) 'retrievedAt': retrievedAt,
    if (updatedAt != null) 'updatedAt': updatedAt,
    if (group != null) 'group': group,
    if (rulesetId != null) 'rulesetId': rulesetId,
    if (knowledgeReleaseId != null) 'knowledgeReleaseId': knowledgeReleaseId,
    if (documentType != null) 'documentType': documentType,
    if (faqItemId != null) 'faqItemId': faqItemId,
  };

  factory RuleCitation.fromMap(Map<String, dynamic> map) => RuleCitation(
    sourceType: map['sourceType'] as String? ?? 'unknown',
    sourceId: map['sourceId'] as String? ?? '',
    title: map['title'] as String?,
    path: map['path'] as String?,
    url: map['url'] as String?,
    language: map['language'] as String?,
    page: map['page'] as int?,
    lineStart: map['lineStart'] as int?,
    lineEnd: map['lineEnd'] as int?,
    section: map['section'] as String?,
    quote: map['quote'] as String?,
    excerptBefore: _nonEmptyString(map['excerptBefore']),
    excerptMatch: _nonEmptyString(map['excerptMatch']),
    excerptAfter: _nonEmptyString(map['excerptAfter']),
    excerptFull: _nonEmptyString(map['excerptFull']),
    rects: PdfHighlightRect.parseList(map['rects']),
    anchorText: _nonEmptyString(map['anchorText']),
    fileSha256: map['fileSha256'] as String?,
    edition: map['edition'] as String?,
    publicationRevision: (map['publicationRevision'] as num?)?.toInt(),
    evidenceId: map['evidenceId'] as String?,
    resourceId: map['resourceId'] as String?,
    sourceAuthority: map['sourceAuthority'] as String?,
    contentOrigin: map['contentOrigin'] as String?,
    editionScope: map['editionScope'] as String?,
    expansionId: map['expansionId'] as String?,
    expansionLabel: map['expansionLabel'] as String?,
    sourceLanguage: map['sourceLanguage'] as String?,
    pageEnd: map['pageEnd'] as int?,
    rulesetLabel: map['rulesetLabel'] as String?,
    permalink: map['permalink'] as String?,
    author: map['author'] as String?,
    postedAt: map['postedAt'] as String?,
    retrievedAt: map['retrievedAt'] as String?,
    updatedAt: map['updatedAt'] as String?,
    group: map['group'] as String?,
    rulesetId: map['rulesetId'] as String?,
    knowledgeReleaseId: map['knowledgeReleaseId'] as String?,
    documentType: _nonEmptyString(map['documentType']),
    faqItemId: _nonEmptyString(map['faqItemId']),
  );
}
