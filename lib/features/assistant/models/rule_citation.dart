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
  );
}
