import '../../../core/localization/app_copy.dart';
import '../../../features/assistant/models/evidence_chunk.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../features/library/models/desktop_library_resource.dart';

DesktopLibraryResource? findAssistantReferenceResource(
  Iterable<DesktopLibraryResource> resources, {
  String? path,
  String? sourceId,
}) {
  final normalizedPath = _normalizePath(path);
  final normalizedId = _normalizePath(sourceId);
  return resources.where((resource) {
    if (!resource.enabled || !resource.canOpen) return false;
    final remote = _normalizePath(resource.remotePath);
    return (normalizedPath.isNotEmpty && remote == normalizedPath) ||
        (normalizedId.isNotEmpty &&
            (remote == normalizedId || resource.id == sourceId));
  }).firstOrNull;
}

String _normalizePath(String? value) =>
    (value ?? '').trim().replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');

/// Preserve the message's original reference indices for document navigation.
List<({int index, RuleCitation citation})> assistantReferenceEntries(
  List<RuleCitation> citations,
  List<EvidenceChunk> evidence,
) {
  final entries = <({int index, RuleCitation citation})>[];
  bool sameSource(RuleCitation a, RuleCitation b) {
    final left = _normalizePath(a.path ?? a.url ?? a.sourceId);
    final right = _normalizePath(b.path ?? b.url ?? b.sourceId);
    return left == right || (a.sourceId.isNotEmpty && a.sourceId == b.sourceId);
  }

  bool sameLocation(RuleCitation a, RuleCitation b) =>
      a.page == b.page &&
      a.lineStart == b.lineStart &&
      a.section?.trim().toLowerCase() == b.section?.trim().toLowerCase();
  for (final (index, citation) in citations.indexed) {
    if (citation.page != null ||
        citation.evidenceId != null ||
        !entries.any(
          (entry) =>
              sameSource(entry.citation, citation) &&
              sameLocation(entry.citation, citation),
        )) {
      entries.add((index: index, citation: citation));
    }
  }
  for (final (index, chunk) in evidence.indexed) {
    final citation = RuleCitation(
      sourceType: 'rulebook',
      sourceId: chunk.sourcePath,
      path: chunk.sourcePath,
      title: chunk.title,
      section: chunk.section,
      lineStart: chunk.lineStart,
      lineEnd: chunk.lineEnd,
      quote: chunk.excerpt,
    );
    if (citations.isNotEmpty &&
        !chunk.sourcePath.contains('/') &&
        !RegExp(
          r'\.(md|pdf|markdown)$',
          caseSensitive: false,
        ).hasMatch(chunk.sourcePath)) {
      continue; // Indexed evidence IDs accompany their resolved citations.
    }
    if (!entries.any(
      (entry) =>
          sameSource(entry.citation, citation) &&
          (sameLocation(entry.citation, citation) ||
              (citation.section == null && citation.lineStart == null)),
    )) {
      entries.add((index: citations.length + index, citation: citation));
    }
  }
  return entries;
}

typedef AssistantReferenceEntry = ({int index, RuleCitation citation});

/// A display-only group. Keep original indices for precise open and highlight
/// actions instead of converting page lists into fabricated evidence ranges.
class AssistantReferenceGroup {
  AssistantReferenceGroup(Iterable<AssistantReferenceEntry> entries)
    : entries = List.unmodifiable(entries);

  final List<AssistantReferenceEntry> entries;

  bool get isMerged => entries.length > 1;

  AssistantReferenceEntry entryFor(int? index) =>
      entries.where((entry) => entry.index == index).firstOrNull ??
      entries.first;

  bool containsIndex(int? index) =>
      index != null && entries.any((entry) => entry.index == index);

  String? title(AppCopy copy) => shortSourceTitle(entries.first.citation, copy);

  String? pageLabel(AppCopy copy) {
    final page = entries.first.citation.page;
    return page == null || page < 1
        ? null
        : copy.localized('第 $page 页', 'Page $page');
  }

  // Preserve every original index, even when several markers quote one passage.
  Iterable<AssistantReferenceGroup> get passages {
    final grouped = <Object, List<AssistantReferenceEntry>>{};
    for (final entry in entries) {
      final c = entry.citation;
      final quote = [c.excerptMatch, c.quote, c.excerptFull]
          .whereType<String>()
          .map((s) => s.trim().replaceAll(RegExp(r'\s+'), ' '))
          .where((s) => s.isNotEmpty)
          .firstOrNull;
      final key =
          quote ??
          (c.section, c.lineStart, c.lineEnd, c.evidenceId ?? entry.index);
      grouped.putIfAbsent(key, () => []).add(entry);
    }
    return grouped.values.map(AssistantReferenceGroup.new);
  }
}

String? shortSourceTitle(RuleCitation c, AppCopy copy) {
  final text = [
    c.title,
    c.section?.split(' > ').first,
    c.sourceId,
  ].whereType<String>().join(' ');
  final official =
      c.sourceAuthority == 'official' ||
      (c.sourceAuthority == null &&
          ((c.title ?? '').startsWith('官方') || text.contains('设计师官方裁定')));
  final prefix = official ? copy.localized('官方', 'Official ') : '';
  final host =
      Uri.tryParse(
        c.permalink ?? c.url ?? '',
      )?.host.replaceFirst(RegExp(r'^www\.'), '') ??
      '';
  if (c.sourceType == 'web_search' || c.sourceType == 'web') {
    return host.isEmpty ? null : '$prefix$host';
  }
  if (const {'designer', 'designer_ruling'}.contains(c.sourceAuthority) ||
      text.contains('设计师官方裁定')) {
    return prefix + copy.localized('设计师裁定', 'Designer ruling');
  }
  if (c.sourceType == 'community' || c.sourceAuthority == 'community') {
    if (host == 'boardgamegeek.com' ||
        host.endsWith('.boardgamegeek.com') ||
        text.contains('BGG')) {
      return copy.localized('BGG 社区讨论', 'BGG discussion');
    }
    return null;
  }
  if (c.sourceType == 'faq' ||
      c.documentType == 'faq' ||
      text.contains('官方常见问题')) {
    return official ? copy.localized('官方 FAQ', 'Official FAQ') : null;
  }
  final expansion =
      c.expansionLabel?.trim() ??
      RegExp(
        r'^(?:官方)?(.+?扩展)(?:英文|中文)?(?:规则书|说明书)',
      ).firstMatch(c.title ?? '')?.group(1);
  if (expansion != null && expansion.isNotEmpty) {
    return prefix + expansion.replaceFirst(RegExp(r'^官方'), '');
  }
  if (c.sourceType != 'rulebook') return null;
  if (!official && text.contains('中文规则整理稿')) {
    return copy.localized('中文规则整理稿', 'Chinese rules summary');
  }
  final language =
      (c.sourceLanguage ?? (text.contains('英文') ? 'en' : c.language) ?? '')
          .toLowerCase();
  if (language.startsWith('en') ||
      (!language.startsWith('zh') && text.contains('英文'))) {
    return prefix + copy.localized('英文规则书', 'English rulebook');
  }
  if (language.startsWith('zh') || text.contains('中文')) {
    return prefix + copy.localized('中文规则书', 'Chinese rulebook');
  }
  return official ? copy.localized('官方规则书', 'Official rulebook') : null;
}

List<AssistantReferenceGroup> groupAssistantReferenceEntries(
  List<AssistantReferenceEntry> references,
) {
  final groups = <List<AssistantReferenceEntry>>[];
  final byDocument = <Object, List<AssistantReferenceEntry>>{};
  for (final entry in references) {
    final citation = entry.citation;
    // Different FAQ items and external web posts have separate open actions.
    final canMerge =
        citation.page != null &&
        citation.page! > 0 &&
        (citation.sourceType == 'rulebook' || citation.sourceType == 'faq') &&
        !citation.isStructuredFaqCitation &&
        citation.faqItemId == null &&
        citation.permalink == null;
    final resource = _normalizePath(citation.resourceId);
    final path = _normalizePath(citation.path);
    final source = _normalizePath(citation.sourceId);
    final section = citation.section?.split(' > ');
    final documentSection = section != null && section.length > 1
        ? section.first.trim()
        : '';
    if (!canMerge ||
        (resource.isEmpty &&
            path.isEmpty &&
            (source.isEmpty ||
                (documentSection.isEmpty &&
                    citation.publicationRevision == null)))) {
      groups.add([entry]);
      continue;
    }
    // An archive source ID like "rules-en" is edition-local and can collide
    // across games. Its labelled document section is needed as a namespace.
    final key = (
      resource.isNotEmpty
          ? resource
          : path.isNotEmpty
          ? path
          : source,
      resource.isEmpty && path.isEmpty && citation.publicationRevision == null
          ? documentSection
          : '',
      citation.page,
      citation.knowledgeReleaseId,
      citation.sourceType,
      citation.rulesetId,
      citation.edition,
      citation.editionScope,
      citation.expansionId,
      citation.publicationRevision,
      citation.fileSha256,
      citation.sourceLanguage,
      citation.sourceAuthority,
      citation.contentOrigin,
    );
    byDocument
        .putIfAbsent(key, () {
          final group = <AssistantReferenceEntry>[];
          groups.add(group);
          return group;
        })
        .add(entry);
  }
  return groups.map(AssistantReferenceGroup.new).toList(growable: false);
}
