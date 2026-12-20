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
  if (uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      raw.contains(RegExp(r'[\s\\]')) ||
      raw.split('/').elementAtOrNull(2)?.contains('@') == true) {
    return null;
  }
  return uri;
}

bool _fields(Map row, String names) =>
    row.keys.every(names.split(' ').contains);
bool _id(Object? value) =>
    value is String &&
    value.length <= 128 &&
    RegExp(r'^[a-z0-9][a-z0-9.-]*$').hasMatch(value);
bool _date(Object? value) =>
    value is String &&
    DateTime.tryParse(value)?.toIso8601String().split('T').first == value;
const _roles = {
  'official': ['support', 'publisher'],
  'designer_ruling': ['designer', 'publisher'],
  'community': ['community'],
};

class FaqPicture {
  const FaqPicture(
    this.id,
    this.resourceId,
    this.digest,
    this.width,
    this.height,
    this.alt,
  );
  final String id, resourceId, digest, alt;
  final int width, height;
  static FaqPicture? parse(Object? x, String game) {
    if (x is! Map ||
        !_fields(x, 'id resource_id file_sha256 width height alt') ||
        !_id(x['id']) ||
        x['resource_id'] != '$game:media:${x["id"]}' ||
        x['width'] is! int ||
        x['width'] <= 0 ||
        x['height'] is! int ||
        x['height'] <= 0 ||
        _requiredString(x['alt']) == null ||
        x['file_sha256'] is! String ||
        !RegExp(r'^(?!0{64})[a-f0-9]{64}$').hasMatch(x['file_sha256'])) {
      return null;
    }
    return FaqPicture(
      x['id'],
      x['resource_id'],
      x['file_sha256'],
      x['width'],
      x['height'],
      x['alt'],
    );
  }
}

class StructuredFaqSource {
  const StructuredFaqSource({
    required this.sourceId,
    required this.title,
    required this.permalink,
    required this.authority,
    this.retrievedAt,
    required this.role,
    this.author,
    this.postId,
    this.postedAt,
    this.questionUrl,
  });

  final String sourceId;
  final String title;
  final Uri permalink;
  final String authority;
  final String? retrievedAt, author, postId, postedAt;
  final Uri? questionUrl;
  final String role;

  static StructuredFaqSource? tryFromMap(Object? raw) {
    if (raw is! Map) return null;
    if (!_fields(
          raw,
          'source_id title permalink authority author_role retrieved_at author posted_at post_id question_url page_start page_end',
        ) ||
        !_id(raw['source_id']) ||
        !_date(raw['retrieved_at']) ||
        raw['permalink'] is! String ||
        _roles[raw['authority']]?.contains(raw['author_role']) != true) {
      return null;
    }
    final String? sourceId = _requiredString(raw['source_id']);
    final String? title = _requiredString(raw['title']);
    final Uri? permalink = parseSafeHttpsUri(raw['permalink'] as String?);
    final String authority = raw['authority'] as String;
    if (sourceId == null || title == null || permalink == null) {
      return null;
    }
    if (raw.containsKey('page_start') || raw.containsKey('page_end')) {
      final start = raw['page_start'];
      final end = raw['page_end'];
      if (authority != 'official' ||
          start is! int ||
          end is! int ||
          start < 1 ||
          end < start ||
          permalink.fragment != 'page=$start') {
        return null;
      }
    }
    final post = _optionalString(raw['post_id']);
    final question = parseSafeHttpsUri(_optionalString(raw['question_url']));
    if (authority != 'official' ||
        [
          'post_id',
          'author',
          'posted_at',
          'question_url',
        ].any((key) => raw[key] != null)) {
      if (post == null ||
          _requiredString(raw['author']) == null ||
          !_date(raw['posted_at']) ||
          question?.host != permalink.host ||
          !permalink.toString().split(RegExp(r'[^\w-]')).contains(post)) {
        return null;
      }
    }
    return StructuredFaqSource(
      role: raw['author_role'],
      author: raw['author'],
      postId: post,
      postedAt: raw['posted_at'],
      questionUrl: question,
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
    required this.images,
    required this.processing,
    required this.disputed,
    required this.role,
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
  final List<FaqPicture> images;
  final String processing, role;
  final bool disputed;
  List<String> badges(bool zh) => [
    if (processing != 'faithful')
      switch (processing) {
        'ai_summary' => zh ? 'AI 摘要' : 'AI summary',
        'ai_synthesis' => zh ? 'AI 综合' : 'AI synthesis',
        _ => zh ? 'AI 编辑' : 'AI edited',
      },
    if (disputed) zh ? '存在争议' : 'Disputed',
  ];
  final String? sectionPath;
  final String question;
  final String bodyMarkdown;
  final String authority;
  final String contentOrigin;
  final List<String> rulesetIds;
  final List<String> rulesetLabels;
  final List<StructuredFaqSource> sources;

  String authorityLabel({required bool zh}) => _authorityLabel(
    authority == 'designer_ruling' && role == 'publisher'
        ? 'publisher'
        : authority,
    zh: zh,
  );

  String provenanceLabel({required bool zh}) {
    final List<String> parts = <String>[
      authorityLabel(zh: zh),
      ...badges(zh),
      ...rulesetLabels.where((String label) => label.trim().isNotEmpty),
    ];
    return parts.join(' · ');
  }

  static String _authorityLabel(String code, {required bool zh}) =>
      switch (code.trim().toLowerCase()) {
        'official' => zh ? '官方 FAQ' : 'Official FAQ',
        'publisher' => zh ? '发行方答复' : 'Publisher reply',
        'designer_ruling' => zh ? '设计师答疑' : 'Designer ruling',
        'community' => zh ? '社区答复' : 'Community notes',
        _ => zh ? '规则 FAQ' : 'Rule FAQ',
      };

  static StructuredFaqItem? tryFromMap(
    Object? raw,
    String game, {
    String? expansionId,
  }) {
    if (raw is! Map) return null;
    if (!_fields(
          raw,
          'id order question body_markdown authority author_role content_origin content_processing disputed ruleset_ids ruleset_labels sources images expansion_id requires_expansion_ids',
        ) ||
        !_id(raw['id']) ||
        raw['disputed'] is! bool ||
        raw['images'] is! List ||
        !const [
          'faithful',
          'ai_edited',
          'ai_summary',
          'ai_synthesis',
        ].contains(raw['content_processing'])) {
      return null;
    }
    final requiredIds = raw['requires_expansion_ids'];
    if (raw['expansion_id'] != expansionId ||
        (expansionId == null
            ? requiredIds != null
            : requiredIds is! List ||
                  !requiredIds.every(_id) ||
                  !requiredIds.contains(expansionId) ||
                  requiredIds.toSet().length != requiredIds.length)) {
      return null;
    }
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
    if (!const [
          'original',
          'local_summary',
          'local_translation',
        ].contains(contentOrigin) ||
        (contentOrigin == 'local_summary' &&
            raw['content_processing'] == 'faithful')) {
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
      if (parsed == null) return null;
      final String key = parsed.permalink.toString();
      if (seenPermalinks.add(key)) {
        sources.add(parsed);
      }
    }
    if (sources.isEmpty || sources.length != rawSources.length) return null;
    final weakest = sources.reduce(
      (a, b) =>
          _roles.keys.toList().indexOf(a.authority) >=
              _roles.keys.toList().indexOf(b.authority)
          ? a
          : b,
    );
    if (weakest.authority != authority ||
        weakest.role != raw['author_role'] ||
        rulesetIds.toSet().length != rulesetIds.length ||
        (rulesetIds.contains('unknown') && rulesetIds.length != 1)) {
      return null;
    }
    for (int i = 0; i < rulesetIds.length; i++) {
      if ((rulesetIds[i] == 'unknown') != (rulesetLabels[i] == '未标印次')) {
        return null;
      }
    }
    final images = <FaqPicture>[];
    for (final row in raw['images']) {
      final pic = FaqPicture.parse(row, game);
      if (pic == null) return null;
      images.add(pic);
    }
    final seen = <String>{};
    final pattern = RegExp(
      r'^!\[([^\[\]]+)\]\(faq-image:([a-z0-9][a-z0-9.-]*)\)$',
    );
    final forbidden = RegExp(
      r'://|www\.|mailto:|javascript:|data:image|raw/|<[^>]+>|!\[|faq-image:|\]\s*[\(\[]|^\s*\[[^\]]+\]:|^\s*~{3}|^\s*\x60{3}',
      caseSensitive: false,
      multiLine: true,
    );
    if (forbidden.hasMatch(question)) return null;
    final lines = bodyMarkdown.split('\n');
    var hasText = false;
    for (var i = 0; i < lines.length; i++) {
      final m = pattern.firstMatch(lines[i]);
      if (m == null) {
        if (forbidden.hasMatch(lines[i])) return null;
        hasText = hasText || lines[i].trim().isNotEmpty;
        continue;
      }
      if ((i > 0 && lines[i - 1].trim().isNotEmpty) ||
          (i + 1 < lines.length && lines[i + 1].trim().isNotEmpty)) {
        return null;
      }
      if (seen.add(m[2]!) &&
          images.elementAtOrNull(seen.length - 1)?.id != m[2]) {
        return null;
      }
      if (!images.any((pic) => pic.id == m[2] && pic.alt == m[1])) return null;
    }
    if (seen.length != images.length || !hasText) return null;
    return StructuredFaqItem(
      images: List.unmodifiable(images),
      processing: raw['content_processing'],
      disputed: raw['disputed'],
      role: weakest.role,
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

  const StructuredFaqMatchResult.none() : this._(StructuredFaqMatchStatus.none);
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

  static const int supportedSchemaVersion = 2;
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
    final String suffix = zh ? '常见问题' : 'FAQ';
    final String? sub = gameSubtitle?.trim();
    if (sub != null && sub.isNotEmpty) {
      return '${sub.toUpperCase()} · $suffix';
    }
    return suffix;
  }

  String headlineText({required bool zh}) =>
      zh ? '《$gameTitle》常见问题' : '$gameTitle · Rules FAQ';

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
    if (decoded is! Map ||
        !_fields(
          decoded,
          'schema_version game_id game_slug game_title language item_count items expansion_id expansion_title',
        ) ||
        !_id(decoded['game_id']) ||
        decoded['language'] != 'zh-Hans') {
      return null;
    }
    final expansion = decoded['expansion_id'];
    final expansionTitle = _requiredString(decoded['expansion_title']);
    if (expansion != null
        ? !_id(expansion) || expansionTitle == null
        : decoded.containsKey('expansion_title')) {
      return null;
    }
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
    final pictures = <String, FaqPicture>{};
    for (final Object? entry in itemsRaw) {
      final StructuredFaqItem? parsed = StructuredFaqItem.tryFromMap(
        entry,
        gameId,
        expansionId: expansion as String?,
      );
      if (parsed == null ||
          parsed.order != items.length + 1 ||
          !seenIds.add(parsed.id)) {
        return null;
      }
      for (final pic in parsed.images) {
        final previous = pictures.putIfAbsent(pic.id, () => pic);
        if (previous.digest != pic.digest ||
            previous.width != pic.width ||
            previous.height != pic.height) {
          return null;
        }
      }
      items.add(parsed);
    }
    return StructuredFaqDocument(
      schemaVersion: schemaRaw,
      gameId: gameId,
      gameSlug: gameSlug,
      gameTitle: expansionTitle ?? gameTitle,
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
    return decoded.containsKey('schema_version') &&
        decoded.containsKey('items');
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
