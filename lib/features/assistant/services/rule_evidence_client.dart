import 'dart:convert';

import '../models/ai_answer_mode.dart';
import '../models/evidence_chunk.dart';
import '../models/rule_citation.dart';
import '../../library/services/remote_asset_service.dart';

const explodingKittensEvidenceGameId = 'exploding-kittens';

bool usesIndexedRuleEvidence({
  required String gameId,
  required AiAnswerMode answerMode,
  required bool useGlobalMode,
  required bool useCurrentGameKnowledge,
}) =>
    gameId == explodingKittensEvidenceGameId &&
    (!useGlobalMode ||
        (answerMode == AiAnswerMode.knowledgeOnly && useCurrentGameKnowledge));

class RuleEvidenceMatch {
  const RuleEvidenceMatch(this.chunk, this.citations);

  final EvidenceChunk chunk;
  final List<RuleCitation> citations;
}

class RuleEvidenceRevisionUnavailable implements Exception {
  const RuleEvidenceRevisionUnavailable();
}

/// The published evidence contract, independent of the selected AI provider.
Future<Map<String, RuleEvidenceMatch>> searchRuleEvidence({
  required RemoteAssetService transport,
  required String query,
  Future<void>? abortTrigger,
}) async {
  final httpResponse = await transport.searchRuleEvidence({
    'game_id': explodingKittensEvidenceGameId,
    'query': query,
  }, abortTrigger: abortTrigger);
  if (httpResponse.statusCode != 200 && httpResponse.statusCode != 422) {
    throw StateError('Rule evidence service unavailable');
  }
  final response = jsonDecode(utf8.decode(httpResponse.bodyBytes));
  if (httpResponse.statusCode == 422 &&
      response is Map<String, dynamic> &&
      response['detail'] == 'ruleset_unavailable') {
    throw const RuleEvidenceRevisionUnavailable();
  }
  if (response is! Map<String, dynamic> ||
      httpResponse.statusCode != 200 ||
      response['protocol'] != 1 ||
      response['game_id'] != explodingKittensEvidenceGameId ||
      response['matches'] is! List ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(_text(response, 'release_id'))) {
    throw const FormatException('Invalid rule evidence response');
  }

  final releaseId = _text(response, 'release_id');
  final matches = response['matches'] as List<dynamic>;
  if (matches.length > 8) {
    throw const FormatException('Too many rule evidence matches');
  }
  final result = <String, RuleEvidenceMatch>{};
  for (final value in matches) {
    final match = _record(value);
    final id = _text(match, 'id');
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}$').hasMatch(id) ||
        result.containsKey(id)) {
      throw const FormatException('Invalid rule chunk ID');
    }
    final revision = _list(
      match,
      'revisions',
    ).map((value) => _text(_record(value), 'label')).join(' / ');
    final content = _text(match, 'content');
    result[id] = RuleEvidenceMatch(
      EvidenceChunk(
        sourcePath: id,
        title: revision,
        content: '[$revision] $content',
      ),
      [
        for (final value in _list(match, 'sources'))
          _citation(_record(value), revision, releaseId),
      ],
    );
  }
  return result;
}

RuleCitation _citation(
  Map<String, dynamic> source,
  String revision,
  String releaseId,
) {
  final url = Uri.tryParse(_text(source, 'url'));
  final page = source['page'];
  final sha = _text(source, 'file_sha256');
  if (url == null ||
      url.scheme != 'https' ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      page is! int ||
      page < 1 ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha)) {
    throw const FormatException('Invalid rule citation');
  }
  return RuleCitation(
    sourceType: 'rulebook',
    sourceId: _text(source, 'source_id'),
    title: _text(source, 'title'),
    url: url.replace(fragment: 'page=$page').toString(),
    language: _text(source, 'language'),
    page: page,
    fileSha256: sha,
    edition: revision,
    knowledgeReleaseId: releaseId,
  );
}

Map<String, dynamic> _record(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('Invalid rule evidence record');
}

String _text(Map<String, dynamic> record, String key) {
  final value = record[key];
  if (value is String && value.trim().isNotEmpty) return value;
  throw const FormatException('Missing rule evidence field');
}

List<dynamic> _list(Map<String, dynamic> record, String key) {
  final value = record[key];
  if (value is List<dynamic> && value.isNotEmpty) return value;
  throw const FormatException('Missing rule evidence list');
}
