import 'dart:convert';

final RegExp _asciiControlChars = RegExp(r'[\x00-\x1F\x7F]');
final RegExp _evidenceFencePattern = RegExp(
  r'```+\s*evidence\b',
  caseSensitive: false,
);
final RegExp _whitespacePattern = RegExp(r'\s+');

/// Strictly validates a public HTTPS URL without credentials or control chars.
Uri? parseSafeHttpsUri(String? raw) {
  if (raw == null) return null;
  if (_asciiControlChars.hasMatch(raw)) return null;
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  if (uri.scheme.toLowerCase() != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty) return null;
  return uri;
}

class StructuredFaqSource {
  const StructuredFaqSource({
    required this.sourceId,
    required this.title,
    required this.permalink,
    required this.authority,
    this.retrievedAt,
  });

  final String sourceId;
  final String title;
  final Uri permalink;
  final String authority;
  final String? retrievedAt;

  static StructuredFaqSource? tryFromMap(Object? raw) {
    if (raw is! Map) return null;
    final String? sourceId = _requiredString(raw['source_id']);
    final String? title = _requiredString(raw['title']);
    final Uri? permalink = parseSafeHttpsUri(raw['permalink'] as String?);
    final String authority =
        _optionalString(raw['authority']) ?? 'official';
    if (sourceId == null || title == null || permalink == null) {
      return null;
    }
    return StructuredFaqSource(
      sourceId: sourceId,
      title: title,
      permalink: permalink,
      authority: authority,
      retrievedAt: _optionalString(raw['retrieved_at']),
    );
  }
}

class StructuredFaqItem {
  const StructuredFaqItem({
    required this.id,
    required this.order,
    this.sectionPath,
    required this.question,
    required this.bodyMarkdown,
    required this.authority,
    required this.contentOrigin,
    required this.rulesetIds,
    required this.rulesetLabels,
    required this.sources,
  });

  final String id;
  final int order;
  final String? sectionPath;
  final String question;
  final String bodyMarkdown;
  final String authority;
  final String contentOrigin;
  final List<String> rulesetIds;
  final List<String> rulesetLabels;
  final List<StructuredFaqSource> sources;

  String authorityLabel({required bool zh}) => _authorityLabel(authority, zh: zh);

  String provenanceLabel({required bool zh}) {
    final List<String> parts = <String>[
      authorityLabel(zh: zh),
      ...rulesetLabels.where((String label) => label.trim().isNotEmpty),
    ];
    return parts.join(' · ');
  }

  static String _authorityLabel(String code, {required bool zh}) =>
      switch (code.trim().toLowerCase()) {
        'official' => zh ? '官方 FAQ' : 'Official FAQ',
        'publisher' => zh ? '发行方 FAQ' : 'Publisher FAQ',
        'designer' => zh ? '设计师答疑' : 'Designer ruling',
        'community' => zh ? '社区整理' : 'Community notes',
        _ => zh ? '规则 FAQ' : 'Rule FAQ',
      };

  static StructuredFaqItem? tryFromMap(Object? raw) {
    if (raw is! Map) return null;
    final String? id = _requiredString(raw['id']);
    final Object? orderRaw = raw['order'];
    final int? order = orderRaw is int && orderRaw >= 1 ? orderRaw : null;
    final String? question = _requiredString(raw['question']);
    final String? bodyMarkdown = _requiredBody(raw['body_markdown']);
    final String? authority = _requiredString(raw['authority']);
    final String? contentOrigin = _requiredString(raw['content_origin']);
    if (id == null ||
        order == null ||
        question == null ||
        bodyMarkdown == null ||
        authority == null ||
        contentOrigin == null) {
      return null;
    }
    if (contentOrigin != 'original' && contentOrigin != 'local_summary') {
      return null;
    }
    if (_evidenceFencePattern.hasMatch(bodyMarkdown)) {
      return null;
    }
    final List<String>? rulesetIds = _requiredStringList(raw['ruleset_ids']);
    final List<String>? rulesetLabels = _requiredStringList(
      raw['ruleset_labels'],
    );
    if (rulesetIds == null ||
        rulesetLabels == null ||
        rulesetIds.length != rulesetLabels.length) {
      return null;
    }
    final Object? rawSources = raw['sources'];
    if (rawSources is! List) return null;
    final List<StructuredFaqSource> sources = <StructuredFaqSource>[];
    final Set<String> seenPermalinks = <String>{};
    for (final Object? entry in rawSources) {
      final StructuredFaqSource? parsed = StructuredFaqSource.tryFromMap(entry);
      if (parsed == null) continue;
      final String key = parsed.permalink.toString();
      if (seenPermalinks.add(key)) {
        sources.add(parsed);
      }
    }
    return StructuredFaqItem(
      id: id,
      order: order,
      sectionPath: _optionalString(raw['section_path']),
      question: question,
      bodyMarkdown: bodyMarkdown,
      authority: authority,
      contentOrigin: contentOrigin,
      rulesetIds: List<String>.unmodifiable(rulesetIds),
      rulesetLabels: List<String>.unmodifiable(rulesetLabels),
      sources: List<StructuredFaqSource>.unmodifiable(sources),
    );
  }
}

enum StructuredFaqMatchStatus { none, matched, ambiguous, notFound }

class StructuredFaqMatchResult {
  const StructuredFaqMatchResult._(this.status, [this.index]);

  const StructuredFaqMatchResult.none()
    : this._(StructuredFaqMatchStatus.none);
  const StructuredFaqMatchResult.matched(int index)
    : this._(StructuredFaqMatchStatus.matched, index);
  const StructuredFaqMatchResult.ambiguous()
    : this._(StructuredFaqMatchStatus.ambiguous);
  const StructuredFaqMatchResult.notFound()
    : this._(StructuredFaqMatchStatus.notFound);

  final StructuredFaqMatchStatus status;
  final int? index;
}

class StructuredFaqDocument {
  const StructuredFaqDocument({
    required this.schemaVersion,
    required this.gameId,
    required this.gameSlug,
    required this.gameTitle,
    this.gameSubtitle,
    required this.language,
    required this.itemCount,
    required this.items,
  });

  static const int supportedSchemaVersion = 1;
  static const int maxPayloadBytes = 1024 * 1024;

  final int schemaVersion;
  final String gameId;
  final String gameSlug;
  final String gameTitle;
  final String? gameSubtitle;
  final String language;
  final int itemCount;
  final List<StructuredFaqItem> items;

  String eyebrowText({required bool zh}) {
    final String suffix = zh ? '官方规则答疑' : 'Official Rules FAQ';
    final String? sub = gameSubtitle?.trim();
    if (sub != null && sub.isNotEmpty) {
      return '${sub.toUpperCase()} · $suffix';
    }
    return suffix;
  }

  String headlineText({required bool zh}) =>
      zh ? '《$gameTitle》常见规则判例' : '$gameTitle · Rules FAQ';

  /// Resolves an anchor target cleanly.
  ///
  /// 1. Exact match on [faqItemId] takes strict priority (returns [notFound]
  ///    rather than guessing if an explicit ID is missing).
  /// 2. Legacy fallback on [section] or [queryText] succeeds only when a single
  ///    item matches uniquely (multiple matches return [ambiguous]).
  StructuredFaqMatchResult findMatch({
    String? faqItemId,
    String? section,
    String? queryText,
  }) {
    final String? explicitId = _optionalString(faqItemId);
    if (explicitId != null) {
      for (int i = 0; i < items.length; i++) {
        if (items[i].id == explicitId) {
          return StructuredFaqMatchResult.matched(i);
        }
      }
      return const StructuredFaqMatchResult.notFound();
    }

    final String? normalizedSection = _normalizeForMatch(section);
    final String? normalizedQuery = _normalizeForMatch(queryText);
    if (normalizedSection == null && normalizedQuery == null) {
      return const StructuredFaqMatchResult.none();
    }

    if (normalizedSection != null) {
      final List<int> exact = <int>[];
      final List<int> partial = <int>[];
      for (int i = 0; i < items.length; i++) {
        final String? itemSection = _normalizeForMatch(items[i].sectionPath);
        final String itemQuestion = _normalizeForMatch(items[i].question) ?? '';
        if (itemSection == normalizedSection ||
            itemQuestion == normalizedSection) {
          exact.add(i);
        } else if ((itemSection != null &&
                (itemSection.contains(normalizedSection) ||
                    normalizedSection.contains(itemSection))) ||
            itemQuestion.contains(normalizedSection)) {
          partial.add(i);
        }
      }
      if (exact.length == 1) return StructuredFaqMatchResult.matched(exact[0]);
      if (exact.length > 1) return const StructuredFaqMatchResult.ambiguous();
      if (partial.length == 1) {
        return StructuredFaqMatchResult.matched(partial[0]);
      }
      if (partial.length > 1) return const StructuredFaqMatchResult.ambiguous();
    }

    if (normalizedQuery != null) {
      final List<int> hits = <int>[];
      for (int i = 0; i < items.length; i++) {
        final String itemQuestion = _normalizeForMatch(items[i].question) ?? '';
        final String itemBody = _normalizeForMatch(items[i].bodyMarkdown) ?? '';
        if (itemQuestion.contains(normalizedQuery) ||
            itemBody.contains(normalizedQuery)) {
          hits.add(i);
        }
      }
      if (hits.length == 1) return StructuredFaqMatchResult.matched(hits[0]);
      if (hits.length > 1) return const StructuredFaqMatchResult.ambiguous();
    }

    return const StructuredFaqMatchResult.notFound();
  }

  static StructuredFaqDocument? tryParseBytes(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxPayloadBytes) return null;
    try {
      final String text = utf8.decode(bytes, allowMalformed: false);
      return tryParseJson(text);
    } on FormatException {
      return null;
    }
  }

  static StructuredFaqDocument? tryParseJson(String raw) {
    if (raw.isEmpty) return null;
    if (utf8.encode(raw).length > maxPayloadBytes) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final Object? schemaRaw = decoded['schema_version'];
    if (schemaRaw is! int || schemaRaw != supportedSchemaVersion) {
      return null;
    }
    final String? gameId = _requiredString(decoded['game_id']);
    final String? gameSlug = _requiredString(decoded['game_slug']);
    final String? gameTitle = _requiredString(decoded['game_title']);
    final String? language = _requiredString(decoded['language']);
    final Object? countRaw = decoded['item_count'];
    final Object? itemsRaw = decoded['items'];
    if (gameId == null ||
        gameSlug == null ||
        gameTitle == null ||
        language == null ||
        countRaw is! int ||
        itemsRaw is! List ||
        itemsRaw.isEmpty ||
        countRaw != itemsRaw.length) {
      return null;
    }
    final List<StructuredFaqItem> items = <StructuredFaqItem>[];
    final Set<String> seenIds = <String>{};
    for (final Object? entry in itemsRaw) {
      final StructuredFaqItem? parsed = StructuredFaqItem.tryFromMap(entry);
      if (parsed == null || !seenIds.add(parsed.id)) {
        return null;
      }
      items.add(parsed);
    }
    return StructuredFaqDocument(
      schemaVersion: schemaRaw,
      gameId: gameId,
      gameSlug: gameSlug,
      gameTitle: gameTitle,
      gameSubtitle: _optionalString(decoded['game_subtitle']),
      language: language,
      itemCount: countRaw,
      items: List<StructuredFaqItem>.unmodifiable(items),
    );
  }
}

/// Fast header check used when sniffing verified publication bytes so
/// structured FAQ JSON never falls through into Markdown rendering.
bool looksLikeStructuredFaqJson(List<int> bytes) {
  if (bytes.isEmpty || bytes.length > StructuredFaqDocument.maxPayloadBytes) {
    return false;
  }
  int index = 0;
  // Skip UTF-8 BOM if present.
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    index = 3;
  }
  while (index < bytes.length &&
      (bytes[index] == 0x20 ||
          bytes[index] == 0x09 ||
          bytes[index] == 0x0A ||
          bytes[index] == 0x0D)) {
    index++;
  }
  if (index >= bytes.length || bytes[index] != 0x7B) {
    return false;
  }
  try {
    final Object? decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) return false;
    return decoded.containsKey('schema_version') && decoded.containsKey('items');
  } on FormatException {
    return false;
  }
}

String? _requiredString(Object? value) {
  if (value is! String) return null;
  if (value.contains('\u0000')) return null;
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String? _requiredBody(Object? value) {
  if (value is! String) return null;
  if (value.contains('\u0000')) return null;
  final String normalized = value.replaceAll('\r\n', '\n').trim();
  return normalized.isEmpty ? null : normalized;
}

String? _optionalString(Object? value) {
  if (value is! String) return null;
  if (value.contains('\u0000')) return null;
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

List<String>? _requiredStringList(Object? value) {
  if (value is! List || value.isEmpty) return null;
  final List<String> result = <String>[];
  for (final Object? entry in value) {
    final String? text = _requiredString(entry);
    if (text == null) return null;
    result.add(text);
  }
  return result;
}

String? _normalizeForMatch(String? raw) {
  final String? value = _optionalString(raw);
  if (value == null) return null;
  return value.toLowerCase().replaceAll(_whitespacePattern, ' ');
}
