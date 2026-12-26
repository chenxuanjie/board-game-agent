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
    if (citation.evidenceId != null ||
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

  String? title(AppCopy copy) {
    if (!isMerged) return null;
    final citation = entries.first.citation;
    final sharedTitle = citation.title?.trim();
    if (sharedTitle != null &&
        sharedTitle.isNotEmpty &&
        entries.every((entry) => entry.citation.title?.trim() == sharedTitle)) {
      return sharedTitle;
    }
    if (citation.sourceType == 'faq') {
      return copy.localized('常见问题 FAQ', 'FAQ');
    }
    return switch (citation.sourceLanguage?.toLowerCase()) {
      'en' => copy.localized('英文规则书', 'English rulebook'),
      'zh' ||
      'zh-hans' ||
      'zh-hant' => copy.localized('中文规则书', 'Chinese rulebook'),
      _ => copy.localized('规则书', 'Rulebook'),
    };
  }

  List<String> get pageSpans {
    final spans = entries.where((entry) => (entry.citation.page ?? 0) > 0).map((
      entry,
    ) {
      final start = entry.citation.page!;
      final end = entry.citation.pageEnd ?? start;
      return (start, end < start ? start : end);
    }).toList()..sort((a, b) => a.$1.compareTo(b.$1));
    final result = <(int, int)>[];
    for (final span in spans) {
      if (result.isEmpty || span.$1 > result.last.$2 + 1) {
        result.add(span);
      } else if (span.$2 > result.last.$2) {
        result[result.length - 1] = (result.last.$1, span.$2);
      }
    }
    return [
      for (final (start, end) in result)
        if (start == end) '$start' else '$start–$end',
    ];
  }

  String? pageLabel(AppCopy copy) {
    if (!isMerged) return null;
    final spans = pageSpans;
    final pages = spans.join(copy.localized('、', ', '));
    return copy.localized('第 $pages 页', 'Pages $pages');
  }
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
        citation.publicationRevision == null &&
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
            (source.isEmpty || documentSection.isEmpty))) {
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
      resource.isEmpty && path.isEmpty ? documentSection : '',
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
