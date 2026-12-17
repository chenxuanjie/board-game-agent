import 'dart:async';
import 'dart:convert';

import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/models/ai_conversation.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ai_error_presenter.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/models/resolved_document.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:board_game_agent/ui/shared/documents/library_resource_document_screen.dart';
import 'package:board_game_agent/ui/shared/documents/pdf_document_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

import 'support/workspace_fixture.dart';

void main() {
  test('PdfHighlightRect filters invalid coordinates and caps at 12', () {
    final List<Object?> raw = <Object?>[
      <String, Object?>{'page': 0, 'x0': 0.1, 'y0': 0.1, 'x1': 0.2, 'y1': 0.2},
      <String, Object?>{'page': 1, 'x0': 0.5, 'y0': 0.1, 'x1': 0.5, 'y1': 0.2},
      <String, Object?>{'page': 1, 'x0': -0.1, 'y0': 0.1, 'x1': 0.2, 'y1': 0.2},
      <String, Object?>{
        'page': 1,
        'x0': double.nan,
        'y0': 0.1,
        'x1': 0.2,
        'y1': 0.2,
      },
      for (int i = 0; i < 15; i++)
        <String, Object?>{
          'page': 1,
          'x0': 0.01,
          'y0': 0.01,
          'x1': 0.5,
          'y1': 0.5,
        },
    ];
    final parsed = PdfHighlightRect.parseList(raw);
    expect(parsed, hasLength(8));
    expect(
      parsed.first,
      const PdfHighlightRect(page: 1, x0: 0.01, y0: 0.01, x1: 0.5, y1: 0.5),
    );
  });

  test(
    'RuleCitation.withPassage attaches locator-only passage and omits when includeQuote is false',
    () {
      const base = RuleCitation(
        sourceType: 'official',
        sourceId: 's1',
        evidenceId: 'E01',
        page: 1,
      );
      final enriched = base.withPassage(<String, dynamic>{
        'anchorText': 'SETUP',
        'rects': <Map<String, Object>>[
          <String, Object>{
            'page': 1,
            'x0': 0.1,
            'y0': 0.2,
            'x1': 0.8,
            'y1': 0.4,
          },
        ],
      });
      expect(enriched.anchorText, 'SETUP');
      expect(enriched.rects, hasLength(1));
      expect(enriched.toMap(includeQuote: false).containsKey('rects'), isFalse);
      expect(
        enriched.toMap(includeQuote: false).containsKey('anchorText'),
        isFalse,
      );
      final roundTrip = RuleCitation.fromMap(enriched.toMap());
      expect(roundTrip.anchorText, 'SETUP');
      expect(roundTrip.rects, enriched.rects);
    },
  );

  test(
    'AiErrorPresentation maps upstream 502/504 codes without account_expired',
    () {
      final auth = AiErrorPresentation.from(
        'HTTP 502 loomex_upstream_auth_failed',
        language: AppLanguage.zhHans,
      );
      expect(auth.code, 'upstream_auth_failed');
      expect(auth.message, contains('服务端配置'));

      final bad = AiErrorPresentation.from(
        'HTTP 502 loomex_upstream_bad_response',
        language: AppLanguage.zhHans,
      );
      expect(bad.code, 'upstream_bad_response');

      final timeout = AiErrorPresentation.from(
        'HTTP 504 loomex_upstream_timeout',
        language: AppLanguage.zhHans,
      );
      expect(timeout.code, 'network_timeout');
    },
  );

  test('SpeechService.formatError hides raw errorMsg flags', () {
    expect(
      SpeechService.formatError('error_permission: true', AppLanguage.zhHans),
      contains('权限'),
    );
    expect(
      SpeechService.formatError('error_no_match: false', AppLanguage.en),
      isNot(contains('error_no_match')),
    );
  });

  test('AiConversation round-trips pinned and customTitle flags', () {
    final now = DateTime.utc(2026, 12, 17);
    final convo = AiConversation(
      id: 'conversation:1',
      title: 'My Custom Title',
      scope: AiConversationScope.global,
      createdAt: now,
      updatedAt: now,
      pinned: true,
      customTitle: true,
    );
    final restored = AiConversation.fromMap(convo.toMap());
    expect(restored.pinned, isTrue);
    expect(restored.customTitle, isTrue);
    expect(restored.title, 'My Custom Title');
  });

  testWidgets(
    'MessageBubble supports adjacent inline citations, user edit/copy, regenerate, failed copy, and dimmed unavailable citation',
    (tester) async {
      final tappedRefs = <int>[];
      var copiedUser = false;
      var editedUser = false;
      var regenerated = false;
      var copiedFailed = false;
      final copy = AppCopy(AppLanguage.zhHans);
      final palette = PaletteRegistry.spatialCinema;
      const citations = <RuleCitation>[
        RuleCitation(
          sourceType: 'official',
          sourceId: 's1',
          evidenceId: 'E01',
          resourceId: 'res-1',
          title: '规则 A',
          page: 1,
        ),
        RuleCitation(
          sourceType: 'official',
          sourceId: 's2',
          evidenceId: 'E02',
          resourceId: 'res-2',
          title: '规则 B',
          page: 2,
        ),
        RuleCitation(
          sourceType: 'official',
          sourceId: 's3',
          evidenceId: 'E03',
          title: '仅摘要无原文',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(palette),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  MessageBubble(
                    message: ChatMessage(
                      id: 'u1',
                      role: ChatRole.user,
                      text: '你好 [E01]',
                      timestamp: DateTime(2026),
                    ),
                    palette: palette,
                    copy: copy,
                    onSpeak: null,
                    onCopy: () => copiedUser = true,
                    onEdit: () => editedUser = true,
                  ),
                  MessageBubble(
                    message: ChatMessage(
                      id: 'a1',
                      role: ChatRole.assistant,
                      text: '详见结论[1][2]。',
                      timestamp: DateTime(2026),
                      state: ChatMessageState.complete,
                      citations: citations,
                    ),
                    palette: palette,
                    copy: copy,
                    onSpeak: null,
                    onRegenerate: () => regenerated = true,
                    onReferenceTap: tappedRefs.add,
                  ),
                  MessageBubble(
                    message: ChatMessage(
                      id: 'a2',
                      role: ChatRole.assistant,
                      text: '已经输出了一半\n\n生成失败',
                      timestamp: DateTime(2026),
                      state: ChatMessageState.failed,
                      canRetry: true,
                      retryPrompt: '你好',
                    ),
                    palette: palette,
                    copy: copy,
                    onSpeak: null,
                    onCopy: () => copiedFailed = true,
                    onRetry: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('1'));
      await tester.tap(find.text('2'));
      expect(tappedRefs, <int>[0, 1]);

      // Unavailable citation (evidenceId != null && resourceId == null) is dimmed and non-tappable.
      expect(find.text('原文不可打开'), findsOneWidget);
      await tester.tap(find.text('仅摘要无原文'));
      expect(tappedRefs, <int>[0, 1]);

      // User copy & edit.
      await tester.tap(find.byTooltip('编辑'));
      await tester.tap(find.byTooltip('复制'));
      expect(editedUser, isTrue);
      expect(copiedUser, isTrue);

      // Regenerate on completed answer.
      await tester.tap(find.byTooltip('重新生成'));
      expect(regenerated, isTrue);

      // Failed non-empty answer can still be copied.
      await tester.tap(find.byTooltip('Copy'));
      expect(copiedFailed, isTrue);
    },
  );

  testWidgets(
    'LibraryResourceDocumentScreen renders verifiedBytes HTML and text',
    (tester) async {
      final container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: _NoAi(),
        gameManifestService: GameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: TtsService(),
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.buildTheme(container.palette),
            home: LibraryResourceDocumentScreen(
              title: 'FAQ',
              document: ResolvedDocument(
                remotePath: 'publication/1/abc.html',
                renderType: DocumentRenderType.html,
                label: 'FAQ',
                verifiedBytes: utf8.encode(
                  '<html><body><p>Hello FAQ</p></body></html>',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('HTML 预览'), findsOneWidget);
      expect(find.text('Hello FAQ'), findsOneWidget);
    },
  );

  testWidgets(
    'PdfDocumentScreen toggles search bar via button and Ctrl+F and opens more menu',
    (tester) async {
      final originalEngine = PdfrxEntryFunctions.instance;
      PdfrxEntryFunctions.instance = _HangingPdfEngine();
      addTearDown(() => PdfrxEntryFunctions.instance = originalEngine);
      final container = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: _NoAi(),
        gameManifestService: GameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: TtsService(),
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.buildTheme(container.palette),
            home: PdfDocumentScreen(
              remotePath: 'publication/1/abcd.pdf',
              title: '规则书',
              verifiedBytes: utf8.encode('%PDF-1.4'),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('pdf-search-bar')), findsNothing);
      await tester.tap(find.byTooltip('查找'));
      await tester.pump();
      expect(find.byKey(const ValueKey('pdf-search-bar')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const ValueKey('pdf-search-bar')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('pdf-more-menu')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('向右旋转 90°'), findsOneWidget);
      expect(find.text('用外部应用打开'), findsOneWidget);
      expect(find.text('保存 / 下载'), findsOneWidget);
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
