import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ag_ui_conversation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/shared/assistant/citation_reference_card.dart';
import 'package:board_game_agent/ui/shared/assistant/rule_source_location.dart';
import 'package:board_game_agent/ui/shared/documents/document_highlight_target.dart';
import 'package:board_game_agent/ui/shared/documents/pdf_document_screen.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pdfrx/pdfrx.dart';

import 'support/workspace_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'formatRuleSourceLocation simplifies CABO subtitle and respects flags',
    () {
      final copy = AppCopy(AppLanguage.zhHans);
      const citation = RuleCitation(
        sourceType: 'rulebook',
        sourceId: 'cabo:source:en-2019-2e-bgg',
        title: '喊 CABO 与最后回合 (Call CABO and round end)',
        sourceAuthority: 'official',
        contentOrigin: 'local_translation',
        editionScope: 'verified',
        rulesetLabel: '2019 年第二版英文 · CABO online rules 2-4-19',
        page: 1,
        pageEnd: 1,
        section: 'Bézier Games / 2019 第二版英文规则',
      );

      expect(
        formatRuleSourceLocation(
          citation,
          copy,
          title: citation.title,
          compact: true,
        ),
        '官方原件 · Bézier Games 说明书（英文） · 第 1 页',
      );
      expect(
        formatRuleSourceLocation(
          citation,
          copy,
          title: citation.title,
          compact: true,
          includePage: false,
        ),
        '官方原件 · Bézier Games 说明书（英文）',
      );
      expect(
        resolveRuleCitationTitle(citation, copy, resourceTitle: '规则书'),
        '喊 CABO 与最后回合 (Call CABO and round end)',
      );
      expect(isWebRuleCitation(citation), isFalse);
      expect(
        isWebRuleCitation(
          const RuleCitation(
            sourceType: 'community',
            sourceId: 'bgg-1',
            permalink: 'https://boardgamegeek.com/thread/1',
          ),
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'CitationReferenceCard keeps clean monochrome layout, highlights excerpt, toggles full text, and hides internal URLs',
    (tester) async {
      final copy = AppCopy(AppLanguage.zhHans);
      const internalPath =
          '/v1/apps/board_game_agent/catalog/resources/cabo/content?version=7498722991cfe97c11';
      const fullText = '通常将牌面相加。喊 CABO 者若最低则记 0 分。其余玩家正常计分。另见神风规则。';
      const citation = RuleCitation(
        sourceType: 'rulebook',
        sourceId: 'cabo:source:en-2019-2e-bgg',
        resourceId: 'cabo:source:en-2019-2e-bgg',
        publicationRevision: 2,
        title: '喊 CABO 与最后回合 (Call CABO and round end)',
        sourceAuthority: 'official',
        contentOrigin: 'local_translation',
        rulesetLabel: '2019 年第二版英文 · CABO online rules 2-4-19',
        url: internalPath,
        page: 1,
        section: 'Bézier Games / 2019 第二版英文规则',
        excerptBefore: '通常将牌面相加。',
        excerptMatch: '喊 CABO 者若最低则记 0 分。',
        excerptAfter: '其余玩家正常计分。…',
        excerptFull: fullText,
      );

      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CitationReferenceCard(
                citation: citation,
                title: citation.title!,
                palette: PaletteRegistry.warmwoodStudy,
                copy: copy,
                onOpenDocument: () => opened = true,
              ),
            ),
          ),
        ),
      );

      expect(
        find.text('喊 CABO 与最后回合 (Call CABO and round end)'),
        findsOneWidget,
      );
      expect(find.text('官方原件 · Bézier Games 说明书（英文） · 第 1 页'), findsOneWidget);
      // No numbered pill or standalone colored page badge.
      expect(find.text('1'), findsNothing);
      expect(find.text('第 1 页'), findsNothing);
      expect(find.textContaining('/v1/apps/'), findsNothing);
      expect(find.textContaining('7498722991cfe97c11'), findsNothing);
      expect(find.textContaining('CABO online rules'), findsNothing);
      expect(find.textContaining('印次信息'), findsNothing);
      expect(find.textContaining('针对'), findsNothing);
      expect(find.textContaining('神风规则'), findsNothing);

      final excerpt = tester.widget<SelectableText>(
        find.byWidgetPredicate(
          (w) => w is SelectableText && w.textSpan != null,
        ),
      );
      final highlighted = excerpt.textSpan!.children!
          .whereType<TextSpan>()
          .where((span) => span.style?.backgroundColor != null)
          .toList();
      expect(highlighted, hasLength(1));
      expect(highlighted.single.text, '喊 CABO 者若最低则记 0 分。');

      await tester.tap(find.text('展开完整条款'));
      await tester.pump();
      expect(find.textContaining('神风规则'), findsOneWidget);
      expect(find.text('收起'), findsOneWidget);

      await tester.tap(find.text('收起'));
      await tester.pump();
      expect(find.textContaining('神风规则'), findsNothing);

      await tester.tap(find.text('打开原文'));
      expect(opened, isTrue);
    },
  );

  testWidgets(
    'CitationReferenceCard shows clean host and open action for web links',
    (tester) async {
      final copy = AppCopy(AppLanguage.zhHans);
      Uri? openedUri;
      const citation = RuleCitation(
        sourceType: 'community',
        sourceId: 'bgg-1',
        title: 'BGG 裁定',
        sourceAuthority: 'designer_ruling',
        permalink: 'https://boardgamegeek.com/thread/42#p1',
        author: 'Designer',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CitationReferenceCard(
              citation: citation,
              title: 'BGG 裁定',
              palette: PaletteRegistry.warmwoodStudy,
              copy: copy,
              onOpenUrl: (uri) => openedUri = uri,
            ),
          ),
        ),
      );

      expect(find.text('BGG'), findsNothing);
      expect(find.text('boardgamegeek.com'), findsOneWidget);
      await tester.tap(find.text('打开原帖'));
      expect(openedUri, Uri.parse('https://boardgamegeek.com/thread/42#p1'));
    },
  );

  testWidgets(
    'CitationReferenceCard pulses glow ring on pulseRequest and respects disableAnimations',
    (tester) async {
      final copy = AppCopy(AppLanguage.zhHans);
      const citation = RuleCitation(
        sourceType: 'rulebook',
        sourceId: 'c1',
        title: '本轮分数',
        page: 1,
      );
      Widget build(int pulseRequest, {bool disableAnimations = false}) {
        return MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: MaterialApp(
            home: Scaffold(
              body: CitationReferenceCard(
                cardKey: const ValueKey('pulse-card'),
                citation: citation,
                title: '本轮分数',
                palette: PaletteRegistry.warmwoodStudy,
                copy: copy,
                selected: true,
                pulseRequest: pulseRequest,
              ),
            ),
          ),
        );
      }

      BoxDecoration cardDecoration() {
        final container = tester.widget<Container>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('pulse-card')),
                matching: find.byType(Container),
              )
              .first,
        );
        return container.decoration! as BoxDecoration;
      }

      await tester.pumpWidget(build(0));
      expect(cardDecoration().boxShadow, isNull);

      await tester.pumpWidget(build(1));
      await tester.pump(const Duration(milliseconds: 325));
      expect(cardDecoration().boxShadow, isNotNull);
      expect(cardDecoration().boxShadow!.single.spreadRadius, greaterThan(3.0));

      await tester.pumpAndSettle();
      expect(cardDecoration().boxShadow, isNull);

      // Reduced motion disables the glow pulse.
      await tester.pumpWidget(build(2, disableAnimations: true));
      await tester.pump(const Duration(milliseconds: 325));
      expect(cardDecoration().boxShadow, isNull);
    },
  );

  test(
    'AgUiConversation merges sibling passages while keeping strict citation equality',
    () async {
      final candidate = <String, Object>{
        'evidenceId': 'E1',
        'sourceId': 'source-1',
        'sourceType': 'rulebook',
        'publicationRevision': 5,
        'page': 1,
      };
      List<Map<String, Object?>> tool(String name, String code, Map data) => [
        {'type': 'TOOL_CALL_START', 'toolCallId': name, 'toolCallName': name},
        {'type': 'TOOL_CALL_END', 'toolCallId': name},
        {
          'type': 'TOOL_CALL_RESULT',
          'toolCallId': name,
          'content': jsonEncode({
            'status': 'succeeded',
            'code': code,
            'data': data,
          }),
        },
      ];
      http.Response sse(Map input, List<Map<String, Object?>> frames) {
        final ids = {'threadId': input['threadId'], 'runId': input['runId']};
        return http.Response(
          [
            {'type': 'RUN_STARTED', ...ids},
            ...frames,
            {'type': 'RUN_FINISHED', ...ids},
          ].map((f) => 'data: ${jsonEncode(f)}\r\n\r\n').join(),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }

      final agent = AgUiConversation(
        MockClient(
          (request) async => sse(jsonDecode(request.body) as Map, [
            ...tool('search_game_rules', 'rule_evidence', {
              'citations': [candidate],
            }),
            ...tool('finalize_rule_evidence', 'rule_evidence_finalized', {
              'answerStatus': 'answered',
              'publicationRevision': 5,
              'usedEvidenceIds': ['E1'],
              'citations': [candidate],
              'passages': {
                'E1': {
                  'before': '前文。',
                  'match': '命中句。',
                  'after': '后文。',
                  'full': '前文。命中句。后文。更多。',
                },
              },
            }),
            {'type': 'TEXT_MESSAGE_CONTENT', 'delta': '答案'},
          ]),
        ),
        openRankings: (_) async => RankingOpenResult.unavailable,
      );
      addTearDown(agent.close);

      final events = await agent
          .stream(
            conversation: 'alice:cabo',
            messageId: 'm1',
            prompt: '怎么算分',
            language: AppLanguage.zhHans,
            abortTrigger: null,
          )
          .toList();
      final cited = events.last.answer!.citations.single;
      expect(cited.excerptBefore, '前文。');
      expect(cited.excerptMatch, '命中句。');
      expect(cited.excerptAfter, '后文。');
      expect(cited.excerptFull, '前文。命中句。后文。更多。');
      expect(cited.quote, '命中句。');
      expect(cited.toMap()['excerptMatch'], '命中句。');
      expect(RuleCitation.fromMap(cited.toMap()).excerptMatch, '命中句。');

      // Tampering directly inside citations still fails mapEquals.
      final tamperedAgent = AgUiConversation(
        MockClient(
          (request) async => sse(jsonDecode(request.body) as Map, [
            ...tool('search_game_rules', 'rule_evidence', {
              'citations': [candidate],
            }),
            ...tool('finalize_rule_evidence', 'rule_evidence_finalized', {
              'answerStatus': 'answered',
              'publicationRevision': 5,
              'usedEvidenceIds': ['E1'],
              'citations': [
                {...candidate, 'page': 99},
              ],
            }),
            {'type': 'TEXT_MESSAGE_CONTENT', 'delta': '答案'},
          ]),
        ),
        openRankings: (_) async => RankingOpenResult.unavailable,
      );
      addTearDown(tamperedAgent.close);
      final rejected = await tamperedAgent
          .stream(
            conversation: 'alice:cabo',
            messageId: 'm2',
            prompt: '怎么算分',
            language: AppLanguage.zhHans,
            abortTrigger: null,
          )
          .toList();
      expect(rejected.last.answer!.citations, isEmpty);
    },
  );

  test(
    'RemoteAssetService.publishedBytes caches verified bytes with 304 revalidation, progress, and abort',
    () async {
      final cacheDir = await Directory.systemTemp.createTemp(
        'published-cache-',
      );
      addTearDown(() async {
        if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
      });
      final bytes = utf8.encode('%PDF-1.7-hello-world');
      final digest = sha256.convert(bytes).toString();
      final seenIfNoneMatch = <String?>[];
      var mode = 'ok';
      final gate = Completer<void>();

      final service = RemoteAssetService(
        serviceOrigin: () => Uri.parse('https://example.test'),
        cacheDirectory: cacheDir,
        client: MockClient.streaming((request, bodyStream) async {
          seenIfNoneMatch.add(request.headers['If-None-Match']);
          if (mode == 'ok') {
            return http.StreamedResponse(
              Stream<List<int>>.fromIterable([
                bytes.sublist(0, 6),
                bytes.sublist(6),
              ]),
              200,
              contentLength: bytes.length,
              headers: {'etag': '"$digest"'},
            );
          }
          if (mode == '304') {
            return http.StreamedResponse(const Stream.empty(), 304);
          }
          if (mode == '404') {
            return http.StreamedResponse(const Stream.empty(), 404);
          }
          await gate.future;
          return http.StreamedResponse(const Stream.empty(), 200);
        }),
      );
      addTearDown(service.dispose);

      final progress = <(int, int?)>[];
      final first = await service.publishedBytes(
        'cabo:source:en',
        2,
        digest,
        onProgress: (received, total) => progress.add((received, total)),
      );
      expect(first, bytes);
      expect(seenIfNoneMatch, [null]);
      expect(progress, isNotEmpty);
      expect(progress.last, (bytes.length, bytes.length));

      mode = '304';
      final second = await service.publishedBytes('cabo:source:en', 2, digest);
      expect(second, bytes);
      expect(seenIfNoneMatch, [null, '"$digest"']);

      // Revoked publication must not serve cached bytes.
      mode = '404';
      await expectLater(
        service.publishedBytes('cabo:source:en', 2, digest),
        throwsStateError,
      );

      // Explicit abort cancels pending request cleanly.
      mode = 'hang';
      final abort = Completer<void>();
      final pending = service.publishedBytes(
        'cabo:source:en',
        2,
        digest,
        abort: abort,
      );
      abort.complete();
      await expectLater(pending, throwsStateError);
      gate.complete();
    },
  );

  testWidgets(
    'PdfDocumentBody omits normal jump banner, keeps ref for same publication, and warns on out-of-range page',
    (tester) async {
      final originalEngine = PdfrxEntryFunctions.instance;
      PdfrxEntryFunctions.instance = _HangingPdfEngine();
      addTearDown(() => PdfrxEntryFunctions.instance = originalEngine);

      final controller = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: _NoAi(),
        gameManifestService: GameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: TtsService(),
      );
      addTearDown(controller.dispose);

      final sampleBytes = utf8.encode('%PDF-1.4');
      Widget build(List<int> bytes, DocumentHighlightTarget target, int page) {
        return UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: Scaffold(
              body: PdfDocumentBody(
                remotePath: 'publication/2/abcd.pdf',
                title: '规则书',
                initialPage: page,
                verifiedBytes: bytes,
                target: target,
                inline: true,
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(
        build(
          List<int>.of(sampleBytes),
          const DocumentHighlightTarget(
            page: 1,
            section: 'Bézier Games / 喊 CABO 与最后回合',
          ),
          1,
        ),
      );
      // Normal jumps stay clean with no extra jump banner or duplicate inline zoom row.
      expect(find.byKey(const ValueKey('pdf-locator-banner')), findsNothing);
      expect(find.text('回到引用页'), findsNothing);
      expect(find.byTooltip('缩小'), findsNothing);
      expect(find.byTooltip('放大'), findsNothing);

      final firstRef = tester
          .widget<PdfViewer>(find.byType(PdfViewer))
          .documentRef;

      // Switching to another citation in the same content-addressed publication
      // keeps the existing PdfDocumentRef without reloading.
      await tester.pumpWidget(
        build(
          List<int>.of(sampleBytes),
          const DocumentHighlightTarget(page: 5, section: '本轮分数'),
          5,
        ),
      );
      final secondViewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
      expect(identical(firstRef, secondViewer.documentRef), isTrue);

      // Out-of-range page still shows a dismissible warning banner.
      secondViewer.params.onViewerReady?.call(
        _FakePdfDocument(2),
        secondViewer.controller!,
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('pdf-locator-banner')), findsOneWidget);
      expect(
        find.textContaining('引用页码（第 5 页）超出总页数（2 页），已定位到第 2 页'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pump();
      expect(find.byKey(const ValueKey('pdf-locator-banner')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'PdfDocumentScreen exposes exit-fullscreen icon only when onCollapse is provided',
    (tester) async {
      final originalEngine = PdfrxEntryFunctions.instance;
      PdfrxEntryFunctions.instance = _HangingPdfEngine();
      addTearDown(() => PdfrxEntryFunctions.instance = originalEngine);

      final controller = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: _NoAi(),
        gameManifestService: GameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: TtsService(),
      );
      addTearDown(controller.dispose);

      var collapsed = false;
      final bytes = utf8.encode('%PDF-1.4');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: PdfDocumentScreen(
              remotePath: 'publication/2/abcd.pdf',
              title: '规则书',
              verifiedBytes: bytes,
            ),
          ),
        ),
      );
      expect(find.byTooltip('退出全屏'), findsNothing);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: PdfDocumentScreen(
              remotePath: 'publication/2/abcd.pdf',
              title: '规则书',
              verifiedBytes: bytes,
              onCollapse: () => collapsed = true,
            ),
          ),
        ),
      );
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      await tester.tap(find.byTooltip('退出全屏'));
      expect(collapsed, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _NoAi extends Fake implements AiService {}

class _HangingPdfEngine extends Fake implements PdfrxEntryFunctions {
  @override
  Future<void> init() async {}

  @override
  Future<PdfDocument> openData(
    Uint8List data, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
    String? sourceName,
    bool allowDataOwnershipTransfer = false,
    void Function()? onDispose,
  }) => Completer<PdfDocument>().future;
}

class _FakePdfPage extends Fake implements PdfPage {}

class _FakePdfDocument extends Fake implements PdfDocument {
  _FakePdfDocument(int count)
    : pages = List<PdfPage>.generate(count, (_) => _FakePdfPage());

  @override
  final List<PdfPage> pages;
}
