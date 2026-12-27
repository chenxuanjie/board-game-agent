import 'assistant_reference.dart';
import '../../../core/localization/app_copy.dart';
import '../../../features/assistant/models/rule_citation.dart';

final RegExp _sectionSeparator = RegExp(r'\s*(?:/|>|›|»|·)\s*');
final RegExp _parentheticalPrintCode = RegExp(
  r'\s*[（(][^）()]*[A-Za-z0-9]{2,}[_-][A-Za-z0-9_-]+[^）()]*[）)]\s*$',
);
final RegExp _trailingPrintCode = RegExp(
  r'\s*[（(]\s*[A-Za-z0-9][A-Za-z0-9._-]{2,}\s*[）)]\s*$',
);
final RegExp _normalizePunct = RegExp(r'[\s·/|>›»（）()【】\[\]《》]+');
final RegExp _editionMiddleDot = RegExp(r'\s*·\s*');
final RegExp _editionNoise = RegExp(r'(?:年|规则书|规则|rulebook|rules)$');

/// Identifies citation indices whose shortened printing label collides with
/// another citation from a different printing/edition in the same answer, so
/// cards automatically display full distinguishing edition details.
Set<int> disambiguatedCitationIndices(List<RuleCitation> citations) {
  final Map<String, Set<String>> shortToFull = <String, Set<String>>{};
  final List<(int, String, String)> entries = <(int, String, String)>[];
  for (int i = 0; i < citations.length; i++) {
    final RuleCitation citation = citations[i];
    final String? rawEdition = (citation.rulesetLabel ?? citation.edition)
        ?.trim();
    if (rawEdition == null || rawEdition.isEmpty) continue;
    final String shortEdition = shortenRuleEditionLabel(rawEdition);
    final String identity = '${citation.rulesetId?.trim() ?? ''}|$rawEdition';
    shortToFull
        .putIfAbsent(shortEdition.toLowerCase(), () => <String>{})
        .add(identity.toLowerCase());
    entries.add((i, shortEdition.toLowerCase(), identity.toLowerCase()));
  }
  final Set<int> result = <int>{};
  for (final (int index, String shortKey, _) in entries) {
    if ((shortToFull[shortKey]?.length ?? 0) > 1) {
      result.add(index);
    }
  }
  return result;
}

/// Shortens a verbose printing label such as `2019 英文原版（EK-2023-24-r4）` or
/// `2019 年第二版英文 · CABO online rules 2-4-19` to its leading human label
/// for compact citation cards while keeping full details for disambiguation.
String shortenRuleEditionLabel(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return trimmed;
  final List<String> dotted = trimmed
      .split(_editionMiddleDot)
      .map((String part) => part.trim())
      .where((String part) => part.isNotEmpty)
      .toList();
  String shortened = dotted.isNotEmpty ? dotted.first : trimmed;
  shortened = shortened
      .replaceFirst(_parentheticalPrintCode, '')
      .replaceFirst(_trailingPrintCode, '')
      .trim();
  return shortened.isEmpty ? trimmed : shortened;
}

String _editionStem(String value) {
  String stem = _normalizeCompare(value).replaceAll('年', '');
  while (true) {
    final String next = stem.replaceFirst(_editionNoise, '');
    if (next == stem) break;
    stem = next;
  }
  return stem;
}

String _normalizeCompare(String value) =>
    value.trim().replaceAll(_normalizePunct, '').toLowerCase();

String? _cleanSectionPath(
  RuleCitation citation, {
  String? title,
  String? displayEdition,
  required bool compact,
}) {
  final String? raw = citation.section?.trim();
  if (raw == null || raw.isEmpty) return null;

  final Set<String> redundantKeys = <String>{
    for (final String? candidate in <String?>[
      title,
      citation.title,
      citation.rulesetLabel,
      citation.edition,
      citation.rulesetId,
      displayEdition,
      if (citation.rulesetLabel != null)
        shortenRuleEditionLabel(citation.rulesetLabel!),
      if (citation.edition != null) shortenRuleEditionLabel(citation.edition!),
    ])
      if (candidate != null && candidate.trim().isNotEmpty)
        _normalizeCompare(candidate),
  };

  final Set<String> editionStems = <String>{
    for (final String? candidate in <String?>[
      citation.rulesetLabel,
      citation.edition,
      displayEdition,
      if (citation.rulesetLabel != null)
        shortenRuleEditionLabel(citation.rulesetLabel!),
      if (citation.edition != null) shortenRuleEditionLabel(citation.edition!),
    ])
      if (candidate != null && candidate.trim().isNotEmpty) ...<String>[
        _editionStem(candidate),
      ],
  }..removeWhere((String stem) => stem.length < 4);

  final List<String> rawSegments = raw
      .split(_sectionSeparator)
      .map((String part) => part.trim())
      .where((String part) => part.isNotEmpty)
      .toList();

  if (rawSegments.isEmpty) return null;

  bool matchesEditionStem(String segment) {
    final String stem = _editionStem(segment);
    if (stem.length < 4) return false;
    for (final String ref in editionStems) {
      if (stem == ref || stem.contains(ref) || ref.contains(stem)) {
        return true;
      }
    }
    return false;
  }

  bool isRedundantSegment(String segment) {
    final String key = _normalizeCompare(segment);
    if (key.isEmpty) return true;
    if (redundantKeys.contains(key)) return true;
    final String shortSeg = _normalizeCompare(shortenRuleEditionLabel(segment));
    if (shortSeg.isNotEmpty && redundantKeys.contains(shortSeg)) return true;
    return matchesEditionStem(segment);
  }

  // Strip redundant leading document header prefixes (e.g. `Bézier Games ·
  // 2019 第二版英文规则`) while preserving distinct chapter/clause segments so
  // same-page sections remain distinguishable.
  int start = 0;
  for (int i = 0; i < rawSegments.length && i < 2; i++) {
    if (matchesEditionStem(rawSegments[i])) {
      start = i + 1;
    }
  }
  while (start < rawSegments.length && isRedundantSegment(rawSegments[start])) {
    start++;
  }
  List<String> kept = <String>[];
  for (int i = start; i < rawSegments.length; i++) {
    final String segment = rawSegments[i];
    if (isRedundantSegment(segment)) continue;
    if (kept.isNotEmpty &&
        _normalizeCompare(kept.last) == _normalizeCompare(segment)) {
      continue;
    }
    kept.add(segment);
  }
  if (kept.isEmpty) return null;
  if (compact && kept.length > 2) {
    kept = kept.sublist(kept.length - 2);
  }
  return kept.join(' / ');
}

/// Formats citation metadata for either compact chat cards (`compact: true`) or
/// full reference detail inspection (`compact: false`).
///
/// - Never repeats [title] or edition prefixes inside the section path.
/// - Always preserves `未标印次` / `Printing unspecified` when
///   `editionScope == 'unknown'`.
/// - Shows full printing codes in detail view or when [disambiguateEdition] is
///   true because multiple printings collide.
String? formatRuleSourceLocation(
  RuleCitation citation,
  AppCopy copy, {
  String? title,
  bool compact = false,
  bool disambiguateEdition = false,
  bool includePage = true,
  bool includePassageLocation = true,
}) {
  final int? page = citation.page;
  final short = shortSourceTitle(citation, copy);
  if (compact && short != null) {
    final parts = [
      if (short != title &&
          citation.sourceType != 'web' &&
          citation.sourceType != 'web_search')
        short,
      if (citation.editionScope == 'unknown')
        copy.localized('未标印次', 'Printing unspecified'),
      if (disambiguateEdition) ?(citation.rulesetLabel ?? citation.edition),
      if (includePage && page != null)
        copy.localized('第 $page 页', 'Page $page'),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
  final int? first = citation.lineStart;
  final int? last = citation.lineEnd;
  final int? end = citation.pageEnd;
  final String pages = page != null && end != null && end > page
      ? '$page–$end'
      : '$page';

  final String? rawEdition = (citation.rulesetLabel ?? citation.edition)
      ?.trim();
  String? editionPart;
  if (rawEdition != null && rawEdition.isNotEmpty) {
    final String candidate = compact && !disambiguateEdition
        ? shortenRuleEditionLabel(rawEdition)
        : rawEdition;
    final String normalizedTitle = title == null
        ? ''
        : _normalizeCompare(title);
    final String normalizedCandidate = _normalizeCompare(candidate);
    final bool titleAlreadyContainsEdition =
        normalizedTitle.isNotEmpty &&
        normalizedCandidate.isNotEmpty &&
        normalizedTitle.contains(normalizedCandidate);
    if (!titleAlreadyContainsEdition || disambiguateEdition || !compact) {
      editionPart = candidate;
    }
  }

  final String? cleanedSection = _cleanSectionPath(
    citation,
    title: title,
    displayEdition: editionPart,
    compact: compact,
  );

  final List<String> parts = <String>[
    if (citation.sourceType == 'web_search')
      copy.localized('联网补充', 'Web supplement')
    else if (citation.sourceAuthority == 'official')
      citation.sourceType == 'faq'
          ? copy.localized('常见问题', 'FAQ')
          : citation.contentOrigin == 'local_translation'
          ? copy.localized('官方规则（中文整理）', 'Official rules (Chinese summary)')
          : copy.localized('官方原件', 'Official source')
    else if (citation.sourceAuthority == 'designer_ruling' ||
        citation.sourceAuthority == 'designer')
      copy.localized('设计师裁定', 'Designer ruling')
    else if (citation.sourceAuthority != null)
      copy.localized('社区', 'Community'),
    if (citation.editionScope == 'unknown')
      copy.localized('未标印次', 'Printing unspecified'),
    if (citation.expansionId != null)
      copy.localized(
        '扩展规则 · ${citation.expansionLabel ?? citation.expansionId}',
        'Expansion · ${citation.expansionLabel ?? citation.expansionId}',
      ),
    ?editionPart,
    ?citation.author,
    if (citation.postedAt ?? citation.retrievedAt case final String date?)
      date.split('T').first,
    if (includePage && page != null)
      copy.localized('第 $pages 页', 'Page $pages'),
    if (includePassageLocation && first != null)
      last == null || last == first
          ? copy.localized('第 $first 行', 'Line $first')
          : copy.localized('第 $first–$last 行', 'Lines $first–$last'),
    if (includePassageLocation &&
        cleanedSection != null &&
        cleanedSection.isNotEmpty)
      cleanedSection,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}
