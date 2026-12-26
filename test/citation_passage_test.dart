import 'dart:async';
import 'dart:convert';

import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/citation_passage.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const ref = {
    'sourceId': 'rules-en',
    'sourceType': 'rulebook',
    'evidenceId': 'E07',
    'sourceAuthority': 'official',
    'section': '万神殿 > 伊什塔尔',
    'expansionId': 'pantheon',
    'page': 11,
    'publicationRevision': 17,
    'rulesetId': 'en-2015',
  };
  final citation = RuleCitation.fromMap(ref);
  final live = {...ref, 'evidenceId': 'E01'};
  final response = {
    'revision': 17,
    'edition_id': 'duel',
    'citations': [live],
    'official_matches': [
      {
        'evidenceIds': ['E07'],
        'title': '无关段落',
        'content': '错误',
      },
      {
        'evidenceIds': ['E01'],
        'title': '伊什塔尔',
        'content': '提供科技符号。',
      },
    ],
  };
  test('legacy sources without IDs require the exact permalink', () {
    const url = 'https://example.test/guide#2';
    final legacy = RuleCitation.fromMap({
      ...ref,
      'sourceId': '',
      'permalink': url,
    });
    CitationPassage? lookup(String link) => matchCitationPassage(legacy, {
      ...response,
      'citations': [
        {...live, 'sourceId': '', 'permalink': link},
      ],
    });
    expect(lookup(url)?.content, '提供科技符号。');
    expect(lookup('https://example.test/guide#3'), isNull);
  });
  test('same page and different sections keep independent tap indices', () {
    final second = RuleCitation.fromMap({...ref, 'section': '万神殿 > 恩基'});
    final groups = groupAssistantReferenceEntries([
      (index: 0, citation: citation),
      (index: 2, citation: second),
    ]);
    expect(groups.map((g) => g.entryFor(null).index), [0, 2]);
  });
  test('rebind local evidence ID only for the exact published source', () {
    expect(matchCitationPassage(citation, response)?.content, '提供科技符号。');
    for (final field in [
      'page',
      'section',
      'rulesetId',
      'expansionId',
      'sourceId',
      'publicationRevision',
      'sourceAuthority',
    ]) {
      expect(
        matchCitationPassage(citation, {
          ...response,
          'citations': [
            {...live, field: 'wrong'},
          ],
        }),
        isNull,
        reason: field,
      );
    }
    expect(
      matchCitationPassage(citation, {
        ...response,
        'official_matches': [
          ...response['official_matches'] as List,
          {
            'evidenceIds': ['E01'],
            'title': '歧义',
            'content': '不同段落',
          },
        ],
      }),
      isNull,
    );
  });
  test(
    'joint expansion uses pinned TOC and exact sections without sending chat text',
    () async {
      final requests = <String>[];
      final remote = RemoteAssetService(
        browser: true,
        serviceOrigin: () => Uri.parse('https://example.org'),
        client: MockClient((r) async {
          requests.add(r.url.path);
          final body = jsonDecode(r.body) as Map;
          expect(r.method, 'POST');
          expect(body['edition_id'], 'duel');
          expect(body['publication_revision'], 17);
          expect(body['ruleset_id'], 'en-2015');
          expect(body.containsKey('query'), false);
          final scopes = body['enabled_expansion_ids'] as List;
          if (r.url.path.endsWith('/sections')) {
            expect(body['section_ids'], ['joint']);
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                ...response,
                'sections': [
                  if (scopes.contains('agora'))
                    {
                      'chunk_id': 'joint',
                      'section_path': ref['section'],
                      'expansion_id': 'pantheon',
                    },
                ],
              }),
            ),
            200,
          );
        }),
      );
      final passage = await resolveCitationPassage(
        remote: remote,
        editionId: 'duel',
        citation: citation,
        abort: Completer<void>(),
        companionExpansions: ['agora'],
      );
      expect(passage?.title, '伊什塔尔');
      expect(requests.map((s) => s.split('/').last), [
        'toc',
        'toc',
        'sections',
      ]);
      expect(requests.first, startsWith('/api/v1/apps/board_game_agent/'));
    },
  );
  test(
    'fail closed after a version change and skip cancelled clicks',
    () async {
      var calls = 0;
      final remote = RemoteAssetService(
        serviceOrigin: () => Uri.parse('https://example.org'),
        client: MockClient((r) async {
          calls++;
          return http.Response('{"edition_id":"duel","revision":18}', 200);
        }),
      );
      Future<CitationPassage?> load(Completer<void> abort) =>
          resolveCitationPassage(
            remote: remote,
            editionId: 'duel',
            citation: citation,
            abort: abort,
          );
      expect(await load(Completer<void>()..complete()), isNull);
      await expectLater(load(Completer<void>()), throwsFormatException);
      expect(calls, 1);
    },
  );
}
