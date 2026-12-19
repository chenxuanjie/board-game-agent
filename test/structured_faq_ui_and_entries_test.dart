import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/games/state/catalog_provider.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/models/resolved_document.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/library/state/library_resources_provider.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/desktop_responsive.dart';
import 'package:board_game_agent/ui/desktop/game_detail_pane.dart';
import 'package:board_game_agent/ui/desktop/theme.dart';
import 'package:board_game_agent/ui/mobile/rule_materials_screen.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_workspace.dart';
import 'package:board_game_agent/ui/shared/documents/document_failure_view.dart';
import 'package:board_game_agent/ui/shared/documents/faq_markdown_body.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:board_game_agent/ui/shared/documents/document_viewer_launcher.dart';
import 'package:board_game_agent/ui/shared/documents/structured_faq_screen.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';
import 'support/workspace_fixture.dart';

List<int> _fixtureBytes(String name) =>
    File('test/fixtures/faq/$name').readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrapFaqApp({
    required Widget home,
    ColorSchemeOption scheme = ColorSchemeOption.warmwoodStudy,
    bool disableAnimations = false,
    FaqPictureLoader? load,
    double scale = 1,
  }) {
    final palette = scheme == ColorSchemeOption.warmwoodStudy
        ? PaletteRegistry.warmwoodStudy
        : PaletteRegistry.spatialCinema;
    return ProviderScope(
      overrides: [
        if (load != null) faqPictureLoaderProvider.overrideWithValue(load),
      ],
      child: MaterialApp(
        theme: scheme == ColorSchemeOption.warmwoodStudy
            ? buildDesktopTheme(activePalette: palette)
            : AppTheme.buildTheme(palette),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: home,
      ),
    );
  }

  testWidgets(
    'historical FAQ reserves two image slots, retries and cancels stale loads',
    (tester) async {
      tester.view.physicalSize = const Size(380, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final payload = jsonDecode(
        File('docs/board-game-collection/p0/fixture.json').readAsStringSync(),
      );
      final row = payload['items'][0];
      row['body_markdown'] += '\n\n![图二](faq-image:second)';
      row['images'].add({
        ...row['images'][0] as Map,
        'id': 'second',
        'alt': '图二',
        'resource_id': 'exploding-kittens:media:second',
      });
      final tasks = <Completer<List<int>>>[];
      final aborts = <Completer<void>>[];
      final revisions = <int>[];
      await tester.pumpWidget(
        wrapFaqApp(
          disableAnimations: true,
          scale: 1.4,
          load: (pic, revision, abort) {
            revisions.add(revision);
            aborts.add(abort);
            final task = Completer<List<int>>();
            tasks.add(task);
            return task.future;
          },
          home: StructuredFaqScreen(
            remotePath: 'publication/73/test.json',
            title: 'FAQ',
            verifiedBytes: utf8.encode(jsonEncode(payload)),
            target: const DocumentHighlightTarget(faqItemId: 'faq.defuse-draw'),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(revisions, [73, 73]);
      expect(
        tester.widget<MarkdownBody>(find.byType(MarkdownBody)).onTapLink,
        isNull,
      );
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      tasks[0].complete(png);
      tasks[1].completeError(StateError('unavailable'));
      await tester.pumpAndSettle();
      expect(find.textContaining('回答不完整'), findsOneWidget);
      final image = find.byType(Image).first;
      await tester.ensureVisible(image);
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(image);
      await tester.tap(image);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(tester.getTopLeft(image), before);
      final retry = find.textContaining('回答不完整');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pump();
      expect(tasks.length, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(aborts.every((x) => x.isCompleted), isTrue);
      tasks.last.complete(png);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switching FAQ cancels the image and preserves distinct reply choices',
    (tester) async {
      tester.view.physicalSize = const Size(380, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final payload = jsonDecode(
        File('docs/board-game-collection/p0/fixture.json').readAsStringSync(),
      );
      final row = payload['items'][1];
      row['sources'].add({
        ...row['sources'][0] as Map,
        'author': 'Example',
        'post_id': '57999',
        'permalink': 'https://boardgames.stackexchange.com/a/57999',
      });
      row['disputed'] = true;
      final task = Completer<List<int>>();
      late Completer<void> abort;
      await tester.pumpWidget(
        wrapFaqApp(
          disableAnimations: true,
          scheme: ColorSchemeOption.spatialCinema,
          scale: 1.6,
          load: (pic, revision, cancel) {
            abort = cancel;
            return task.future;
          },
          home: StructuredFaqScreen(
            remotePath: 'publication/9/test.json',
            title: 'FAQ',
            verifiedBytes: utf8.encode(jsonEncode(payload)),
            target: const DocumentHighlightTarget(faqItemId: 'faq.defuse-draw'),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final next = find.byKey(
        const ValueKey('structured-faq-toggle-faq.community-57639'),
      );
      await tester.ensureVisible(next);
      await tester.pump();
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(abort.isCompleted, isTrue);
      task.completeError(StateError('late failure'));
      await tester.pump();
      expect(find.text('AI 摘要'), findsOneWidget);
      expect(find.text('存在争议'), findsOneWidget);
      expect(find.text('查看原网页'), findsOneWidget);
      await tester.ensureVisible(find.text('查看原网页'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看原网页'));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialogOption), findsNWidgets(2));
      expect(find.textContaining('zovits'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  group('StructuredFaqScreen UI and accordion behavior (F2)', () {
    testWidgets(
      'starts fully collapsed, enforces single-open accordion, renders provenance footer, and switches wide/narrow cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapFaqApp(
            home: StructuredFaqScreen(
              remotePath: 'assets/games/exploding_kittens/generated/faq.json',
              title: '炸弹猫咪 · FAQ',
              verifiedBytes: _fixtureBytes('exploding-kittens.v2.json'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('structured-faq-back')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('structured-faq-list-wide')),
          findsOneWidget,
        );
        expect(find.text('《炸弹猫咪》常见问题'), findsOneWidget);

        // Default all collapsed: neither answer body is visible.
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-attack')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-draw')),
          findsNothing,
        );

        // Open item 1.
        await tester.tap(
          find.byKey(const ValueKey('structured-faq-toggle-faq.defuse-attack')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-attack')),
          findsOneWidget,
        );
        expect(find.text('官方 FAQ'), findsOneWidget);
        expect(find.text('未标印次'), findsOneWidget);
        expect(find.textContaining('中文整理', findRichText: true), findsNothing);
        expect(find.text('查看原网页'), findsOneWidget);

        // Open item 2 -> item 1 automatically collapses (single-open).
        await tester.tap(
          find.byKey(const ValueKey('structured-faq-toggle-faq.defuse-draw')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-attack')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-draw')),
          findsOneWidget,
        );

        // Keyboard Escape collapses the open item.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-draw')),
          findsNothing,
        );

        // Narrow viewport switches cleanly without overflow.
        tester.view.physicalSize = const Size(400, 820);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('structured-faq-list-narrow')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'optically centers short wide FAQ stage and handles pointer hover and collapse cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapFaqApp(
            home: StructuredFaqScreen(
              remotePath: 'assets/games/exploding_kittens/generated/faq.json',
              title: '炸弹猫咪 · FAQ',
              verifiedBytes: _fixtureBytes('exploding-kittens.v2.json'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Offset firstCardTopLeft = tester.getTopLeft(
          find.byKey(const ValueKey('structured-faq-item-faq.defuse-attack')),
        );
        expect(firstCardTopLeft.dy, greaterThan(200));

        final TestGesture mouse = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);

        final Rect cardRect = tester.getRect(
          find.byKey(const ValueKey('structured-faq-item-faq.defuse-attack')),
        );
        await mouse.moveTo(cardRect.center);
        await tester.pump(const Duration(milliseconds: 120));
        await mouse.moveTo(Offset(cardRect.right - 36, cardRect.center.dy));
        await tester.pump(const Duration(milliseconds: 120));
        await mouse.moveTo(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Expand then collapse smoothly; collapsed body unmounts after settle.
        await tester.tap(
          find.byKey(const ValueKey('structured-faq-toggle-faq.defuse-attack')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-attack')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('structured-faq-toggle-faq.defuse-attack')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-attack')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders lossless multi-paragraph, bullets, ordered list, and trailing caveats in Spatial Cinema dark theme with disableAnimations',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1100, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapFaqApp(
            scheme: ColorSchemeOption.spatialCinema,
            disableAnimations: true,
            home: StructuredFaqScreen(
              remotePath: 'assets/games/splendor/generated/faq.json',
              title: '璀璨宝石 · FAQ',
              verifiedBytes: _fixtureBytes('mixed-paragraphs.v2.json'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(
            const ValueKey('structured-faq-toggle-faq.skip-attack-conditions'),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('必须轮到自己执行回合', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('先结算本回合跳过效果', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('如果还有剩余的额外回合，仍然需要继续执行', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('特殊印次的规则可能存在差异', findRichText: true),
          findsOneWidget,
        );
        expect(find.text('官方 FAQ'), findsOneWidget);
        expect(find.text('2025 英文原始版'), findsOneWidget);
        expect(find.text('2019 台湾繁中原始版'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'locates and expands item 50 inside a 60-item lazy list when targeted by faqItemId',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1200, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapFaqApp(
            disableAnimations: true,
            home: StructuredFaqScreen(
              remotePath: 'assets/games/long_faq_game/generated/faq.json',
              title: '长列表规则测试 · FAQ',
              verifiedBytes: _fixtureBytes('large-list-60.v2.json'),
              target: const DocumentHighlightTarget(faqItemId: 'faq.item-50'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.item-50')),
          findsOneWidget,
        );
        expect(
          find.textContaining('成功滚动并精准展开第 50 条官方答疑', findRichText: true),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'shows unavailable banner when explicit faqItemId is missing and shows failure view on invalid JSON',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          wrapFaqApp(
            home: StructuredFaqScreen(
              remotePath: 'assets/games/exploding_kittens/generated/faq.json',
              title: '炸弹猫咪 · FAQ',
              verifiedBytes: _fixtureBytes('exploding-kittens.v2.json'),
              target: const DocumentHighlightTarget(faqItemId: 'faq.deleted'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('structured-faq-anchor-missing')),
          findsOneWidget,
        );
        expect(find.text('该条目已不可用'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-attack')),
          findsNothing,
        );

        await tester.pumpWidget(
          wrapFaqApp(
            home: StructuredFaqScreen(
              remotePath: 'assets/games/exploding_kittens/generated/faq.json',
              title: '坏数据 · FAQ',
              verifiedBytes: utf8.encode('{"schema_version":2,"items":[]}'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(DocumentFailureView), findsOneWidget);
        expect(
          find.textContaining('schema_version', findRichText: true),
          findsNothing,
        );
      },
    );

    testWidgets(
      'sanitizes unsafe source and inline markdown URLs in invalid-url fixture',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          wrapFaqApp(
            home: StructuredFaqScreen(
              remotePath: 'assets/games/url_guard_game/generated/faq.json',
              title: '链接安全测试 · FAQ',
              verifiedBytes: _fixtureBytes('invalid-url.json'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('查看原网页'), findsNothing);
      },
    );
  });

  group('F4 AI citation structured FAQ dispatch & historical revision', () {
    testWidgets(
      'openReference prioritizes historical structured FAQ over permalink, opens target item, and rejects corrupt bytes',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final List<int> faqBytes = _fixtureBytes('exploding-kittens.v2.json');
        final String faqDigest = sha256.convert(faqBytes).toString();
        final List<int> corruptBytes = utf8.encode('not valid faq json');
        final String corruptDigest = sha256.convert(corruptBytes).toString();
        final List<({String resourceId, int revision, String digest})>
        publishedCalls = <({String resourceId, int revision, String digest})>[];

        final _StubPublishedFaqAssets stubAssets = _StubPublishedFaqAssets(
          onPublishedBytes: (String resourceId, int revision, String digest) {
            publishedCalls.add((
              resourceId: resourceId,
              revision: revision,
              digest: digest,
            ));
            if (digest == faqDigest) return faqBytes;
            if (digest == corruptDigest) return corruptBytes;
            throw StateError('not found');
          },
        );

        final container = createTestWorkspace(
          preferencesService: PreferencesService(),
          aiService: _NoAi(),
          gameManifestService: GameManifestService(),
          remoteAssetService: stubAssets,
          speechService: SpeechService(),
          ttsService: TtsService(),
        );
        addTearDown(container.dispose);

        final ChatMessage message = ChatMessage(
          id: 'assistant-msg-1',
          role: ChatRole.assistant,
          text: '拆除后本回合无须再抽牌。',
          timestamp: DateTime(2026, 12, 18),
          citations: <RuleCitation>[
            RuleCitation(
              sourceType: 'faq',
              documentType: 'faq',
              sourceAuthority: 'official',
              contentOrigin: 'local_summary',
              sourceId: 'faq-defuse-draw',
              resourceId: 'exploding-kittens:derived:faq',
              fileSha256: faqDigest,
              publicationRevision: 7,
              faqItemId: 'faq.defuse-draw',
              title: 'Draw after defuse?',
              permalink:
                  'https://exploding-kittens.gorgias.help/en-US/draw-after-defuse-9456371',
            ),
            RuleCitation(
              sourceType: 'faq',
              documentType: 'faq',
              sourceAuthority: 'official',
              sourceId: 'faq-corrupt',
              resourceId: 'exploding-kittens:derived:faq',
              fileSha256: corruptDigest,
              publicationRevision: 6,
              faqItemId: 'faq.defuse-draw',
              title: 'Corrupt FAQ',
              permalink: 'https://example.com/corrupt',
            ),
          ],
        );

        final List<AssistantDocumentReference> presented =
            <AssistantDocumentReference>[];
        final GlobalKey<_CitationWorkspaceHarnessState> harnessKey =
            GlobalKey<_CitationWorkspaceHarnessState>();

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildDesktopTheme(
                activePalette: PaletteRegistry.warmwoodStudy,
              ),
              home: _CitationWorkspaceHarness(
                key: harnessKey,
                onPresent: presented.add,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Valid structured FAQ citation fetches pinned historical revision 7.
        final Future<void> openFuture = harnessKey.currentState!
            .openAssistantReference(message, 0);
        await tester.pumpAndSettle();

        expect(presented, hasLength(1));
        expect(
          presented.single.document.renderType,
          DocumentRenderType.faqJson,
        );
        expect(presented.single.target.faqItemId, 'faq.defuse-draw');
        expect(publishedCalls, hasLength(1));
        expect(
          publishedCalls.single.resourceId,
          'exploding-kittens:derived:faq',
        );
        expect(publishedCalls.single.revision, 7);
        expect(publishedCalls.single.digest, faqDigest);
        expect(
          find.byKey(const ValueKey('structured-faq-body-faq.defuse-draw')),
          findsOneWidget,
        );

        // Close viewer before checking corrupt citation rejection.
        await tester.tap(find.byKey(const ValueKey('structured-faq-back')));
        await tester.pumpAndSettle();
        await openFuture;

        // 2. Corrupt structured FAQ bytes must fail cleanly, never opening Markdown.
        await harnessKey.currentState!.openAssistantReference(message, 1);
        await tester.pumpAndSettle();
        expect(presented, hasLength(1));
        expect(find.byType(SnackBar), findsOneWidget);
      },
    );
  });

  group(
    'Scheme 4 desktop detail entry, library dedup, and mobile rule materials (F3)',
    () {
      testWidgets(
        'DesktopGameDetailPane renders Scheme 4 dual-column FAQ card, deduplicates legacy md, and keeps no-FAQ games single column',
        (WidgetTester tester) async {
          SharedPreferences.setMockInitialValues(<String, Object>{});
          tester.view.physicalSize = const Size(1280, 960);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final Directory tempDir = Directory.systemTemp.createTempSync(
            'faq-entry-test-',
          );
          final List<int> faqBytes = _fixtureBytes('exploding-kittens.v2.json');
          final String faqDigest = sha256.convert(faqBytes).toString();
          final String legacyDigest = sha256
              .convert(utf8.encode('# legacy faq'))
              .toString();
          final String pdfDigest = sha256
              .convert(utf8.encode('%PDF-1.7'))
              .toString();

          final Map<String, dynamic> ekEdition = catalogEditionFixture(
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
                  'id': 'exploding-kittens:source:en-2025',
                  'path': 'raw/original-en-2025.pdf',
                  'documentType': 'rulebook',
                  'sourceClass': 'official',
                  'language': 'en',
                  'enabled': true,
                  'status': 'available',
                },
                <String, dynamic>{
                  'id': 'exploding-kittens:rule:official-faq-unknown',
                  'path': 'rules/faq_unknown.md',
                  'documentType': 'faq',
                  'sourceClass': 'official',
                  'origin': 'local_summary',
                  'language': 'zh-Hans',
                  'enabled': true,
                  'status': 'available',
                },
                <String, dynamic>{
                  'id': 'exploding-kittens:derived:faq',
                  'path': 'generated/faq.json',
                  'documentType': 'faq',
                  'sourceClass': 'official',
                  'origin': 'compiled',
                  'language': 'zh-Hans',
                  'derivedFrom': <String>[
                    'exploding-kittens:rule:official-faq-unknown',
                  ],
                  'enabled': true,
                  'aiEnabled': false,
                  'status': 'available',
                },
              ],
            },
          );
          for (final Map<String, dynamic> res
              in (ekEdition['resources'] as List)
                  .cast<Map<String, dynamic>>()) {
            final String rid = res['id'] as String;
            final String digest = switch (rid) {
              'exploding-kittens:derived:faq' => faqDigest,
              'exploding-kittens:rule:official-faq-unknown' => legacyDigest,
              _ => pdfDigest,
            };
            res['file_sha256'] = digest;
            res['content_url'] =
                '/v1/apps/board_game_agent/catalog/resources/$rid/content?version=$digest';
          }

          final Map<String, dynamic> plainEdition = catalogEditionFixture(
            <String, dynamic>{
              'id': 'cabo',
              'slug': 'cabo',
              'score': '7.6',
              'supportedPlayers': <int>[2, 4],
              'recommendedPlayer': 4,
              'locales': <String, dynamic>{
                'zhHans': <String, dynamic>{'title': '卡波'},
              },
            },
            resourceManifest: <String, dynamic>{
              'resources': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'cabo:source:rulebook',
                  'path': 'raw/cabo.pdf',
                  'documentType': 'rulebook',
                  'sourceClass': 'official',
                  'language': 'en',
                  'enabled': true,
                  'status': 'available',
                },
              ],
            },
          );
          final Map<String, dynamic> caboRes =
              (plainEdition['resources'] as List).single
                  as Map<String, dynamic>;
          caboRes['file_sha256'] = pdfDigest;
          caboRes['content_url'] =
              '/v1/apps/board_game_agent/catalog/resources/cabo:source:rulebook/content?version=$pdfDigest';

          final MockClient client = MockClient((http.Request request) async {
            final String path = Uri.decodeComponent(request.url.path);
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
                      <String, dynamic>{'id': 'cabo'},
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
                    'edition': ekEdition,
                  }),
                ),
                200,
                headers: const <String, String>{
                  'content-type': 'application/json; charset=utf-8',
                },
              );
            }
            if (path.endsWith('/editions/cabo')) {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'protocol': 1,
                    'revision': 1,
                    'edition': plainEdition,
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
              return http.Response.bytes(faqBytes, 200);
            }
            return http.Response('not found', 404);
          });

          final container = createTestWorkspace(
            preferencesService: PreferencesService(),
            aiService: _NoAi(),
            gameManifestService: GameManifestService(),
            remoteAssetService: _InMemoryFaqRemoteAssetService(
              client: client,
              cacheDirectory: tempDir,
              serviceOrigin: () => Uri.parse('https://api.test'),
              bytesByPath: <String, List<int>>{
                'assets/games/exploding_kittens/generated/faq.json': faqBytes,
              },
            ),
            speechService: SpeechService(),
            ttsService: TtsService(),
          );
          addTearDown(() {
            container.dispose();
            if (tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          });

          await tester.runAsync(() => container.catalog.reloadGames());
          final List<GameInfo> games = container.read(catalogSnapshotProvider);
          final GameInfo ek = games.firstWhere(
            (g) => g.id == 'exploding-kittens',
          );
          final GameInfo cabo = games.firstWhere((g) => g.id == 'cabo');

          // Verify desktop library hides absorbed legacy FAQ md.
          final libIds = container
              .read(libraryResourcesProvider)
              .items
              .map((r) => r.id)
              .toSet();
          expect(libIds, contains('exploding-kittens:derived:faq'));
          expect(
            libIds,
            isNot(contains('exploding-kittens:rule:official-faq-unknown')),
          );

          final palette = PaletteRegistry.warmwoodStudy;
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                theme: buildDesktopTheme(activePalette: palette),
                home: Scaffold(
                  body: DesktopMetricsScope(
                    metrics: DesktopResponsive.metricsFor(
                      const Size(1280, 960),
                    ),
                    child: SingleChildScrollView(
                      child: DesktopGameDetailPane(
                        game: ek,
                        backTooltip: '返回',
                        onBack: () {},
                        onOpenRules: () {},
                        onAskAi: () {},
                        onToggleFavorite: (_) {},
                        onOpenGame: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          // Switch to 规则摘要 tab (index 1).
          await tester.tap(find.byKey(const ValueKey('detail-tab-1')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          // Scheme 4 FAQ card appears with real item count and previews.
          expect(
            find.byKey(const ValueKey('desktop-detail-faq-entry')),
            findsOneWidget,
          );
          expect(find.text('2 条'), findsOneWidget);
          expect(
            find.textContaining('被攻击后我需要连续进行 2 个回合', findRichText: true),
            findsOneWidget,
          );
          // Left column lists only the PDF rulebook (not faq.json or absorbed md).
          expect(find.text('original-en-2025.pdf'), findsOneWidget);
          expect(find.text('faq.json'), findsNothing);
          expect(find.text('faq_unknown.md'), findsNothing);

          // Tapping Scheme 4 card opens the pure StructuredFaqScreen.
          await tester.ensureVisible(
            find.byKey(const ValueKey('desktop-detail-faq-entry')),
          );
          await tester.tap(
            find.byKey(const ValueKey('desktop-detail-faq-entry')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            find.byKey(const ValueKey('structured-faq-screen')),
            findsOneWidget,
          );
          expect(find.text('《炸弹猫咪》常见问题'), findsOneWidget);

          // Pop back and verify game without FAQ stays single-column with no FAQ card.
          await tester.tap(find.byKey(const ValueKey('structured-faq-back')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                theme: buildDesktopTheme(activePalette: palette),
                home: Scaffold(
                  body: DesktopMetricsScope(
                    metrics: DesktopResponsive.metricsFor(
                      const Size(1280, 960),
                    ),
                    child: SingleChildScrollView(
                      child: DesktopGameDetailPane(
                        game: cabo,
                        backTooltip: '返回',
                        onBack: () {},
                        onOpenRules: () {},
                        onAskAi: () {},
                        onToggleFavorite: (_) {},
                        onOpenGame: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.tap(find.byKey(const ValueKey('detail-tab-1')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            find.byKey(const ValueKey('desktop-detail-faq-entry')),
            findsNothing,
          );

          // Verify mobile Rule Materials screen deduplicates legacy md and opens StructuredFaqScreen.
          tester.view.physicalSize = const Size(420, 860);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                theme: AppTheme.buildTheme(palette),
                home: const MobileRuleMaterialsScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const ValueKey('mobile-rule-game-exploding-kittens')),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(
              const ValueKey(
                'mobile-rule-document-assets/games/exploding_kittens/generated/faq.json',
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(
              const ValueKey(
                'mobile-rule-document-assets/games/exploding_kittens/rules/faq_unknown.md',
              ),
            ),
            findsNothing,
          );

          await tester.tap(
            find.byKey(
              const ValueKey(
                'mobile-rule-document-assets/games/exploding_kittens/generated/faq.json',
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('structured-faq-screen')),
            findsOneWidget,
          );
        },
      );
    },
  );
}

class _NoAi extends Fake implements AiService {}

class _InMemoryFaqRemoteAssetService extends RemoteAssetService {
  _InMemoryFaqRemoteAssetService({
    required super.client,
    required super.cacheDirectory,
    required super.serviceOrigin,
    required this.bytesByPath,
  });

  final Map<String, List<int>> bytesByPath;

  @override
  Future<List<int>?> loadBytes({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    int maxBytes = 64 * 1024 * 1024,
    Duration? timeout,
    Future<void>? abortTrigger,
  }) async => bytesByPath[remotePath];
}

class _StubPublishedFaqAssets extends RemoteAssetService {
  _StubPublishedFaqAssets({required this.onPublishedBytes}) : super();

  final List<int> Function(String resourceId, int revision, String digest)
  onPublishedBytes;

  @override
  Future<List<int>> publishedBytes(
    String resourceId,
    int revision,
    String digest, {
    Completer<void>? abort,
    void Function(int received, int? total)? onProgress,
  }) async {
    return onPublishedBytes(resourceId, revision, digest);
  }
}

class _CitationWorkspaceHarness extends ConsumerStatefulWidget {
  const _CitationWorkspaceHarness({super.key, required this.onPresent});

  final ValueChanged<AssistantDocumentReference> onPresent;

  @override
  ConsumerState<_CitationWorkspaceHarness> createState() =>
      _CitationWorkspaceHarnessState();
}

class _CitationWorkspaceHarnessState
    extends ConsumerState<_CitationWorkspaceHarness>
    with AssistantWorkspace<_CitationWorkspaceHarness> {
  @override
  bool get useGlobalMode => false;

  @override
  Future<void> presentDocument(AssistantDocumentReference reference) async {
    widget.onPresent(reference);
    await DocumentViewerLauncher.open(
      context,
      document: reference.document,
      title: reference.title,
      target: reference.target,
    );
  }

  @override
  Widget build(BuildContext context) {
    watchAssistantState();
    return const Scaffold(body: SizedBox.shrink());
  }
}
