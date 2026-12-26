import 'dart:async';

import '../../library/services/remote_asset_service.dart';
import '../models/rule_citation.dart';

typedef CitationPassage = ({String title, String content});

/// Resolve a pinned citation without guessing a PDF URL or using a fuzzy match.
/// Evidence IDs are local to a single response, so join them only within it.
Future<CitationPassage?> resolveCitationPassage({
  required RemoteAssetService remote,
  required String editionId,
  required RuleCitation citation,
  required Completer<void> abort,
  Iterable<String> companionExpansions = const [],
}) async {
  final origin = remote.serviceOrigin;
  final revision = citation.publicationRevision;
  if (origin == null ||
      revision == null ||
      revision < 1 ||
      editionId.isEmpty ||
      !citation.isIndexedPassage ||
      abort.isCompleted) {
    return null;
  }
  final expansion = citation.expansionId;
  final ruleset = citation.rulesetId ?? citation.group?.split('/').first;
  final catalog = remote.catalog?.editions[editionId];
  final extras = <String>{
    ...companionExpansions,
    for (final row in _rows(catalog?['expansions']))
      if (row['status'] == 'complete' && row['expansion_id'] is String)
        row['expansion_id'] as String,
  }..remove(expansion);
  final scopes = [
    <String>[?expansion],
  ];
  final elapsed = Stopwatch()..start();
  for (var i = 0; i < scopes.length; i++) {
    if (elapsed.elapsed >= remote.requestTimeout) return null;
    final enabled = scopes[i];
    final scope = <String, Object>{
      'edition_id': editionId,
      'publication_revision': revision,
      if (ruleset != null && ruleset != 'unknown') 'ruleset_id': ruleset,
      'enabled_expansion_ids': enabled,
      'answer_mode': citation.sourceAuthority == 'official'
          ? 'official_only'
          : 'library_all',
    };
    final toc = await remote.readRuleIndex(
      origin: origin,
      scope: scope,
      abort: abort,
    );
    final note = citation.section == null;
    final ids = <String>[
      for (final row in _rows(toc['sections']))
        if (row['expansion_id'] == expansion &&
            row['chunk_id'] is String &&
            (note || row['section_path'] == citation.section))
          row['chunk_id'] as String,
    ];
    // Override notes are attached to their parent chunks rather than the TOC.
    for (var start = 0; start < ids.length; start += 24) {
      if (elapsed.elapsed >= remote.requestTimeout) return null;
      final batch = ids.skip(start).take(24).toList();
      final result = await remote.readRuleIndex(
        origin: origin,
        scope: scope,
        ids: batch,
        abort: abort,
      );
      final match = matchCitationPassage(citation, result);
      if (match != null) return match;
    }
    // The citation can name only the owning expansion of a joint rule.
    // Read companion IDs only after a miss. Never change the conversation.
    if (i == 0 && expansion != null) {
      if (catalog == null && extras.isEmpty) {
        extras.addAll(
          await remote.expansionIdsForCitation(origin, editionId, abort),
        );
        extras.remove(expansion);
      }
      for (final other in extras.take(8)) {
        scopes.add([expansion, other]);
      }
    }
  }
  return null;
}

Iterable<Map<String, dynamic>> _rows(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>() : const [];

CitationPassage? matchCitationPassage(
  RuleCitation citation,
  Map<String, dynamic> result,
) {
  final refs = <String>{
    for (final ref in _rows(result['citations']))
      if (ref['evidenceId'] is String &&
          (citation.sourceId.isNotEmpty
              ? ref['sourceId'] == citation.sourceId
              : citation.permalink?.isNotEmpty == true &&
                    ref['permalink'] == citation.permalink) &&
          ref['publicationRevision'] == citation.publicationRevision &&
          ref['expansionId'] == citation.expansionId &&
          ref['section'] == citation.section &&
          (citation.section != null || ref['title'] == citation.title) &&
          ref['page'] == citation.page &&
          (citation.pageEnd == null || ref['pageEnd'] == citation.pageEnd) &&
          (citation.rulesetId == null ||
              ref['rulesetId'] == citation.rulesetId) &&
          (citation.sourceAuthority == null ||
              ref['sourceAuthority'] == citation.sourceAuthority) &&
          (citation.permalink == null ||
              ref['permalink'] == citation.permalink))
        ref['evidenceId'] as String,
  };
  final matches = <CitationPassage>{};
  for (final key in [
    'official_matches',
    'community_matches',
    'related_notes',
  ]) {
    final note = key == 'related_notes';
    for (final row in _rows(result[key])) {
      final ids = row['evidenceIds'];
      final content = row[note ? 'detail' : 'content'];
      final title = row[note ? 'summary' : 'title'];
      if (ids is List &&
          ids.any(refs.contains) &&
          title is String &&
          content is String &&
          content.trim().isNotEmpty) {
        matches.add((title: title, content: content.trim()));
      }
    }
  }
  return matches.length == 1 ? matches.single : null;
}
