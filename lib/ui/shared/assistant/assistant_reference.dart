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
