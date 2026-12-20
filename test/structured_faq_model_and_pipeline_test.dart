import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/game_catalog_manifest.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/models/desktop_library_resource.dart';
import 'package:board_game_agent/features/library/models/game_resource.dart';
import 'package:board_game_agent/features/library/models/resolved_document.dart';
import 'package:board_game_agent/features/library/models/structured_faq.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/library/state/structured_faq_provider.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_workspace.dart';
import 'package:board_game_agent/ui/shared/assistant/citation_reference_card.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';
import 'support/workspace_fixture.dart';

String _readFixture(String name) =>
    File('test/fixtures/faq/$name').readAsStringSync();

List<int> _readFixtureBytes(String name) =>
    File('test/fixtures/faq/$name').readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StructuredFaqDocument v2 contract parsing', () {
    test('decodes the canonical P2 reader from the same local publication', () {
      final bytes = _readFixtureBytes('p2-reader.json');
      expect(
        sha256.convert(bytes).toString(),
        'd4a69302ee373c4caacb0c8075f3708b29d2a0464792c149a8be634d2c4c65f3',
      );
      final reader = StructuredFaqDocument.tryParseBytes(bytes)!;
      expect(reader.items.single.id, 'faq.defuse-attack');
      expect(reader.items.single.badges(true), isEmpty);
      expect(reader.items.single.contentOrigin, 'local_translation');
    });
    test('expansion FAQ validates scope and PDF source pages', () {
      final data = jsonDecode(_readFixture('p2-reader.json')) as Map;
      data['expansion_id'] = 'addon';
      data['expansion_title'] = '扩展';
      final item = data['items'][0] as Map;
      item['expansion_id'] = 'addon';
      item['requires_expansion_ids'] = ['addon'];
      final source = item['sources'][0] as Map;
      source['permalink'] = 'https://example.org/rules.pdf#page=16';
      source['page_start'] = source['page_end'] = 16;
      StructuredFaqDocument? parse() =>
          StructuredFaqDocument.tryParseJson(jsonEncode(data));
      expect(parse()?.gameTitle, '扩展');
      source['page_end'] = 15;
      expect(parse(), isNull);
      source['page_end'] = 16;
      item['expansion_id'] = 'other';
      expect(parse(), isNull);
    });
    test('parses exploding-kittens v2 fixture accurately', () {
      final StructuredFaqDocument? doc = StructuredFaqDocument.tryParseJson(
        _readFixture('exploding-kittens.v2.json'),
      );
      expect(doc, isNotNull);
      expect(doc!.schemaVersion, 2);
      expect(doc.gameId, 'exploding-kittens');
      expect(doc.gameSlug, 'exploding_kittens');
      expect(doc.gameTitle, '炸弹猫咪');
      expect(doc.gameSubtitle, isNull);
      expect(doc.language, 'zh-Hans');
      expect(doc.itemCount, 2);
      expect(doc.items, hasLength(2));

      final StructuredFaqItem first = doc.items.first;
      expect(first.id, 'faq.defuse-attack');
      expect(first.order, 1);
      expect(first.contentOrigin, 'local_translation');
      expect(first.provenanceLabel(zh: true), '官方 FAQ · 未标印次');
      expect(first.sources, hasLength(1));
      expect(first.sources.single.sourceId, 'faq-defuse-attack');
      expect(
        first.sources.single.permalink.toString(),
        'https://exploding-kittens.gorgias.help/en-US/defuse-cardattack-turns-9456353',
      );
      expect(doc.items[1].id, 'faq.defuse-draw');
    });

    test('parses mixed-paragraphs fixture without losing trailing caveats', () {
      final StructuredFaqDocument? doc = StructuredFaqDocument.tryParseJson(
        _readFixture('mixed-paragraphs.v2.json'),
      );
      expect(doc, isNotNull);
      expect(doc!.items, hasLength(2));
      expect(doc.items[0].bodyMarkdown, contains('特殊印次的规则可能存在差异'));
      expect(
        doc.items[0].provenanceLabel(zh: true),
        '官方 FAQ · 2025 英文原始版 · 2019 台湾繁中原始版',
      );
      expect(doc.items[1].sources, hasLength(1));
    });

    test(
      'parses 60-item large fixture and resolves faq.item-50 accurately',
      () {
        final StructuredFaqDocument? doc = StructuredFaqDocument.tryParseJson(
          _readFixture('large-list-60.v2.json'),
        );
        expect(doc, isNotNull);
        expect(doc!.items, hasLength(60));
        final StructuredFaqMatchResult hit = doc.findMatch(
          faqItemId: 'faq.item-50',
        );
        expect(hit.status, StructuredFaqMatchStatus.matched);
        expect(hit.index, 49);
      },
    );

    test(
      'rejects empty, invalid-schema, duplicate-id, evidence fence, and oversized payloads',
      () {
        expect(
          StructuredFaqDocument.tryParseJson(_readFixture('empty.json')),
          isNull,
        );
        expect(
          StructuredFaqDocument.tryParseJson(
            _readFixture('invalid-schema.json'),
          ),
          isNull,
        );
        expect(
          StructuredFaqDocument.tryParseJson(_readFixture('duplicate-id.json')),
          isNull,
        );
        expect(StructuredFaqDocument.tryParseJson('{not json'), isNull);

        final Map<String, dynamic> withEvidence =
            jsonDecode(_readFixture('exploding-kittens.v2.json'))
                as Map<String, dynamic>;
        ((withEvidence['items'] as List).first as Map)['body_markdown'] =
            '回答\n```evidence\n- {"quote":"secret"}\n```';
        expect(
          StructuredFaqDocument.tryParseJson(jsonEncode(withEvidence)),
          isNull,
        );

        final List<int> oversized = List<int>.filled(
          StructuredFaqDocument.maxPayloadBytes + 1,
          0x20,
        );
        expect(StructuredFaqDocument.tryParseBytes(oversized), isNull);
      },
    );

    test('shared v2 positive and negative cases', () {
      expect(
        StructuredFaqDocument.tryParseJson(
          _readFixture('exploding-kittens.v1.json'),
        ),
        isNull,
      );
      final cases =
          jsonDecode(
                File(
                  'docs/board-game-collection/p0/cases.json',
                ).readAsStringSync(),
              )
              as List;
      for (final row in cases) {
        final raw = jsonDecode(
          File('docs/board-game-collection/p0/fixture.json').readAsStringSync(),
        );
        dynamic obj = raw;
        final parts = (row[0] as String).split('/');
        for (final part in parts.take(parts.length - 1)) {
          obj = obj[int.tryParse(part) ?? part];
        }
        obj[parts.last] = row[1];
        expect(
          StructuredFaqDocument.tryParseJson(jsonEncode(raw)) != null,
          row[2] == 'ok',
          reason: row.toString(),
        );
      }
    });
    test('rejects unsafe source URLs', () {
      expect(
        StructuredFaqDocument.tryParseJson(_readFixture('invalid-url.json')),
        isNull,
      );
      expect(parseSafeHttpsUri('http://example.com'), isNull);
      expect(parseSafeHttpsUri('javascript:alert(1)'), isNull);
      expect(parseSafeHttpsUri('https://user:pass@example.com/a'), isNull);
      expect(parseSafeHttpsUri('https://example.com/a\nb'), isNull);
      expect(parseSafeHttpsUri('https://example.com/ok'), isNotNull);
    });

    test(
      'findMatch enforces explicit ID strictness and rejects ambiguous text',
      () {
        final StructuredFaqDocument doc = StructuredFaqDocument.tryParseJson(
          _readFixture('exploding-kittens.v2.json'),
        )!;
        // Missing explicit ID must return notFound rather than falling back.
        expect(
          doc
              .findMatch(
                faqItemId: 'faq.missing',
                section: '未标印次的官方 FAQ > 拆除后不再抽牌',
              )
              .status,
          StructuredFaqMatchStatus.notFound,
        );
        // Ambiguous section matching both items must not auto-expand.
        expect(
          doc.findMatch(section: '拆除').status,
          StructuredFaqMatchStatus.ambiguous,
        );
        // Unique legacy section match succeeds.
        final StructuredFaqMatchResult legacy = doc.findMatch(section: '再抽一张牌');
        expect(legacy.status, StructuredFaqMatchStatus.matched);
        expect(legacy.index, 1);
      },
    );
  });

  group('Resource pipeline, deduplication, and AI citation contract', () {
    test(
      'GameResource detects structured FAQ and suppresses derivedFrom legacy docs',
      () {
        final String digest = sha256
            .convert(_readFixtureBytes('exploding-kittens.v2.json'))
            .toString();
        final GameResource structured = GameResource(
          id: 'exploding-kittens:derived:faq',
          path: 'generated/faq.json',
          documentType: 'faq',
          sourceClass: 'official',
          origin: 'compiled',
          language: 'zh-Hans',
          edition: 'original-edition',
          status: 'available',
          enabled: true,
          aiEnabled: false,
          priority: 100,
          derivedFrom: const <String>[
            'exploding-kittens:rule:official-faq-unknown',
          ],
          sourceUrl: null,
          reviewStatus: 'reviewed',
          notes: null,
          sha256: digest,
        );
        final GameResource legacy = const GameResource(
          id: 'exploding-kittens:rule:official-faq-unknown',
          path: 'rules/faq_unknown.md',
          documentType: 'faq',
          sourceClass: 'official',
          origin: 'local_summary',
          language: 'zh-Hans',
          edition: 'original-edition',
          status: 'available',
          enabled: true,
          aiEnabled: true,
          priority: 100,
          derivedFrom: <String>[],
          sourceUrl: null,
          reviewStatus: 'reviewed',
          notes: null,
        );
        expect(structured.isStructuredFaq, isTrue);
        expect(structured.isRenderableDocument, isTrue);
        expect(
          GameResource.suppressedLegacyFaqIds(<GameResource>[
            structured,
            legacy,
          ]),
          <String>{'exploding-kittens:rule:official-faq-unknown'},
        );

        final manifest = GameManifest.fromCatalog(
          catalogEditionFixture(
            <String, dynamic>{
              'id': 'exploding-kittens',
              'slug': 'exploding_kittens',
              'score': '8.2',
              'supportedPlayers': <int>[2, 5],
              'recommendedPlayer': 4,
              'locales': <String, dynamic>{
                'zhHans': <String, dynamic>{'title': '炸弹猫咪'},
              },
            },
            resourceManifest: <String, dynamic>{
              'resources': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': legacy.id,
                  'path': legacy.path,
                  'documentType': 'faq',
                  'sourceClass': 'official',
                  'origin': 'local_summary',
                  'language': 'zh-Hans',
                  'enabled': true,
                  'aiEnabled': true,
                  'priority': 10,
                  'status': 'available',
                },
                <String, dynamic>{
                  'id': structured.id,
                  'path': structured.path,
                  'documentType': 'faq',
                  'sourceClass': 'official',
                  'origin': 'compiled',
                  'language': 'zh-Hans',
                  'enabled': true,
                  'aiEnabled': false,
                  'priority': 500,
                  'derivedFrom': structured.derivedFrom,
                  'status': 'available',
                },
              ],
            },
          ),
        );
        final info = manifest.toGameInfo(AppLanguage.zhHans);
        expect(
          info.faqAssetPath,
          'assets/games/exploding_kittens/generated/faq.json',
        );

        const DesktopLibraryResource desktopFaq = DesktopLibraryResource(
          id: 'exploding-kittens:derived:faq',
          gameSlug: 'exploding_kittens',
          gameTitle: '炸弹猫咪',
          remotePath: 'assets/games/exploding_kittens/generated/faq.json',
          title: 'FAQ',
          language: '简体中文',
          type: DesktopLibraryResourceType.faq,
          format: DesktopLibraryResourceFormat.json,
          isRemote: true,
        );
        expect(desktopFaq.isStructuredFaq, isTrue);
        expect(desktopFaq.canOpen, isTrue);
        expect(desktopFaq.formatLabel, 'FAQ');
      },
    );

    test(
      'RuleCitation structured FAQ fields round-trip and override web-only routing',
      () {
        final RuleCitation citation = RuleCitation.fromMap(<String, dynamic>{
          'sourceType': 'faq',
          'documentType': 'faq',
          'sourceAuthority': 'official',
          'contentOrigin': 'local_summary',
          'sourceId': 'faq-defuse-attack',
          'resourceId': 'exploding-kittens:derived:faq',
          'fileSha256': 'b' * 64,
          'publicationRevision': 12,
          'faqItemId': 'faq.defuse-attack',
          'title': 'Defuse Card/Attack turns',
          'permalink':
              'https://exploding-kittens.gorgias.help/en-US/defuse-cardattack-turns-9456353',
        });
        expect(citation.isStructuredFaqCitation, isTrue);
        expect(isWebRuleCitation(citation), isFalse);
        final Map<String, dynamic> wire = citation.toMap();
        expect(wire['documentType'], 'faq');
        expect(wire['faqItemId'], 'faq.defuse-attack');
        expect(
          citation.withPassage(<String, dynamic>{'match': 'excerpt'}).faqItemId,
          'faq.defuse-attack',
        );

        final AppCopy copy = AppCopy(AppLanguage.zhHans);
        expect(
          resolveRuleCitationTitle(citation, copy),
          'Defuse Card/Attack turns',
        );
      },
    );

    test(
      'sniffPublishedDocumentType identifies structured FAQ JSON and avoids markdown fallback',
      () {
        final List<int> faqBytes = _readFixtureBytes(
          'exploding-kittens.v2.json',
        );
        final detected = sniffPublishedDocumentType(faqBytes);
        expect(detected.type, DocumentRenderType.faqJson);
        expect(detected.ext, 'json');

        final mdDetected = sniffPublishedDocumentType(
          utf8.encode('# Rulebook'),
        );
        expect(mdDetected.type, DocumentRenderType.markdown);
      },
    );

    test(
      'StructuredFaqRepository deduplicates concurrent requests and caches parsed result',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final Directory tempDir = await Directory.systemTemp.createTemp(
          'faq-repo-test-',
        );
        final List<int> faqBytes = _readFixtureBytes(
          'exploding-kittens.v2.json',
        );
        final String faqDigest = sha256.convert(faqBytes).toString();
        int faqFetches = 0;
        final Completer<void> gate = Completer<void>();

        final Map<String, dynamic> edition = catalogEditionFixture(
          <String, dynamic>{
            'id': 'exploding-kittens',
            'slug': 'exploding_kittens',
            'score': '8.2',
            'supportedPlayers': <int>[2, 5],
            'recommendedPlayer': 4,
            'locales': <String, dynamic>{
              'zhHans': <String, dynamic>{'title': '炸弹猫咪'},
            },
          },
          resourceManifest: <String, dynamic>{
            'resources': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'exploding-kittens:derived:faq',
                'path': 'generated/faq.json',
                'documentType': 'faq',
                'sourceClass': 'official',
                'origin': 'compiled',
                'language': 'zh-Hans',
                'enabled': true,
                'aiEnabled': false,
                'status': 'available',
              },
            ],
          },
        );
        final Map<String, dynamic> faqResource =
            (edition['resources'] as List).single as Map<String, dynamic>;
        faqResource['file_sha256'] = faqDigest;
        faqResource['content_url'] =
            '/v1/apps/board_game_agent/catalog/resources/exploding-kittens:derived:faq/content?version=$faqDigest';

        final MockClient client = MockClient((http.Request request) async {
          final String path = request.url.path;
          if (path.endsWith('/revision')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode(<String, dynamic>{'protocol': 1, 'revision': 1}),
              ),
              200,
              headers: const <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }
          if (path.endsWith('/catalog')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode(<String, dynamic>{
                  'protocol': 1,
                  'revision': 1,
                  'items': <Map<String, dynamic>>[
                    <String, dynamic>{'id': 'exploding-kittens'},
                  ],
                }),
              ),
              200,
              headers: const <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }
          if (path.endsWith('/editions/exploding-kittens')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode(<String, dynamic>{
                  'protocol': 1,
                  'revision': 1,
                  'edition': edition,
                }),
              ),
              200,
              headers: const <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }
          if (path.contains(
            '/resources/exploding-kittens:derived:faq/content',
          )) {
            faqFetches++;
            await gate.future;
            return http.Response.bytes(faqBytes, 200);
          }
          return http.Response('not found', 404);
        });

        final container = createTestWorkspace(
          preferencesService: PreferencesService(),
          aiService: _FakeAiService(),
          gameManifestService: GameManifestService(),
          remoteAssetService: RemoteAssetService(
            client: client,
            cacheDirectory: tempDir,
            serviceOrigin: () => Uri.parse('https://api.test'),
          ),
          speechService: SpeechService(),
          ttsService: TtsService(),
        );
        addTearDown(() async {
          container.dispose();
          await tempDir.delete(recursive: true);
        });

        await container.catalog.reloadGames();
        final StructuredFaqRepository repo = container.read(
          structuredFaqRepositoryProvider,
        );
        final StructuredFaqCacheKey key = (
          remotePath: 'assets/games/exploding_kittens/generated/faq.json',
          sha256: faqDigest,
        );

        final Future<StructuredFaqDocument> f1 = repo.load(key);
        final Future<StructuredFaqDocument> f2 = repo.load(key);
        gate.complete();
        final List<StructuredFaqDocument> results = await Future.wait([f1, f2]);

        expect(identical(results[0], results[1]), isTrue);
        expect(faqFetches, 1);

        // Subsequent read hits parsed memory cache without fetching again.
        final StructuredFaqDocument cached = await repo.load(key);
        expect(identical(cached, results[0]), isTrue);
        expect(faqFetches, 1);
      },
    );
  });
}

class _FakeAiService extends Fake implements AiService {}
