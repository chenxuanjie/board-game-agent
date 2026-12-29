import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:app_ai_assistant/model_access.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/state/assistant_domain.dart';
import 'package:board_game_agent/features/library/state/library_resources_provider.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantRecordingBanner;
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/assistant/models/evidence_chunk.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/models/cached_asset.dart';
import 'package:board_game_agent/features/library/models/desktop_library_resource.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:board_game_agent/ui/shared/documents/markdown_document_screen.dart';
import 'package:board_game_agent/ui/shared/documents/pdf_document_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    for (final font in {
      'Noto Sans SC': 'assets/fonts/NotoSansSC-Variable.ttf',
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  testWidgets('phone send releases draft focus and back dismisses IME first', (
    tester,
  ) async {
    final controller = _createWorkspace(_Speech());
    await controller.ai.saveAiApiConfig(
      controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
    );
    await _mount(tester, controller);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    final field = find.byKey(const ValueKey('assistant-draft'));
    await tester.enterText(field, '测试问题');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('assistant-composer-send')));
    await tester.pump();
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
    await tester.pumpAndSettle();
    expect(find.textContaining('已收到问题'), findsWidgets);
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => const AssistantChatScreen(useGlobalMode: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(field, '保留草稿');
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton).first);
    await tester.pumpAndSettle();
    expect(nav.canPop(), isTrue);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
    expect(tester.widget<TextField>(field).controller!.text, '保留草稿');
    await tester.showKeyboard(field);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(nav.canPop(), isTrue);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(nav.canPop(), isFalse);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('empty desktop focuses the draft and expands long input', (
    tester,
  ) async {
    final controller = _createWorkspace(_Speech());
    await _mount(tester, controller, desktop: true);
    final draft = find.byKey(const ValueKey('assistant-draft'));
    expect(tester.widget<TextField>(draft).focusNode!.hasFocus, isTrue);
    await tester.enterText(draft, List.filled(10, 'test').join('\n'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('assistant-expand-draft')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('assistant-draft-editor')),
      'edited',
    );
    await tester.tap(find.byKey(const ValueKey('assistant-draft-editor-done')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(draft).controller!.text, 'edited');
  });
  testWidgets(
    'dictation follows a layout replacement and ignores late results after exit',
    (tester) async {
      final speech = _Speech();
      final controller = _createWorkspace(speech);
      await _mount(tester, controller, desktop: true);
      final field = find.byKey(const ValueKey('assistant-draft'));
      final draft = tester.widget<TextField>(field).controller!;
      draft.value = const TextEditingValue(
        text: '前后',
        selection: TextSelection.collapsed(offset: 1),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('assistant-desktop-microphone')),
      );
      await tester.pumpAndSettle();
      final recognize = speech.results.single;
      recognize('第一段');
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            home: AssistantChatScreen(useGlobalMode: true),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.voice.isListening, isTrue);
      recognize('完整内容');
      await tester.pump();
      expect(controller.assistantSession.current.draft.text, '前完整内容后');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      recognize('过期结果');
      expect(controller.voice.isListening, isFalse);
      expect(controller.assistantSession.current.draft.text, '前完整内容后');
    },
  );

  for (final desktop in [false, true]) {
    testWidgets(
      'dictation preserves selection and rejects stale results desktop=$desktop',
      (tester) async {
        final speech = _Speech();
        final controller = _createWorkspace(speech);
        await _mount(tester, controller, desktop: desktop);
        final field = find.byKey(const ValueKey('assistant-draft'));
        await tester.enterText(field, '甲乙丙丁');
        final draft = tester.widget<TextField>(field).controller!;
        draft.selection = const TextSelection(baseOffset: 1, extentOffset: 3);
        await tester.pumpAndSettle();
        final send = find.byKey(
          ValueKey(
            desktop ? 'desktop-composer-send' : 'assistant-composer-send',
          ),
        );
        Future<void> startDictation() async {
          if (desktop) {
            expect(tester.widget<IconButton>(send).onLongPress, isNull);
            await tester.tap(
              find.byKey(const ValueKey('assistant-desktop-microphone')),
            );
          } else {
            await tester.longPress(send);
          }
        }

        await startDictation();
        await tester.pumpAndSettle();
        expect(controller.voice.isListening, isTrue);
        if (desktop) {
          expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
          expect(tester.widget<IconButton>(send).onPressed, isNull);
        }
        final firstResult = speech.results.last;
        firstResult('');
        expect(draft.text, '甲乙丙丁');
        firstResult('语音');
        await tester.pumpAndSettle();
        expect(draft.text, '甲语音丁');
        firstResult('语音补全');
        await tester.pumpAndSettle();
        expect(draft.text, '甲语音补全丁');
        final banner = find.byType(AssistantRecordingBanner);
        expect(
          tester.widget<AssistantRecordingBanner>(banner).desktop,
          desktop,
        );
        expect(
          find.descendant(of: banner, matching: find.text('甲语音补全丁')),
          findsOneWidget,
        );

        speech.stopped!();
        await tester.pumpAndSettle();
        expect(controller.voice.isListening, isFalse);
        firstResult('最终识别结果');
        await tester.pumpAndSettle();
        expect(draft.text, '甲最终识别结果丁');
        await startDictation();
        await tester.pumpAndSettle();
        expect(controller.voice.isListening, isTrue);
        expect(speech.results, hasLength(2));

        await tester.enterText(field, '手动编辑的草稿');
        await tester.pumpAndSettle();
        firstResult('迟到结果');
        expect(draft.text, '手动编辑的草稿');
        expect(controller.voice.isListening, isFalse);

        await startDictation();
        await tester.pumpAndSettle();
        final oldResult = speech.results.last;
        controller.history.openGameAssistant(controller.games.last.id);
        await tester.pumpAndSettle();
        oldResult('上一会话的结果');
        expect(draft.text, isEmpty);
        expect(controller.voice.isListening, isFalse);
        expect(speech.stops, greaterThanOrEqualTo(2));

        await tester.enterText(field, '新草稿');
        await tester.pumpAndSettle();
        await startDictation();
        await tester.pumpAndSettle();
        final disposedResult = speech.results.last;
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(() => disposedResult('页面退出后的结果'), returnsNormally);
        expect(controller.voice.isListening, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'stopping during native speech startup invalidates its callbacks',
    () async {
      final speech = _Speech()..startGate = Completer<bool>();
      final controller = _createWorkspace(speech);
      addTearDown(controller.dispose);
      var received = '';
      final start = controller.voice.startListening(
        onRecognizedText: (text) => received = text,
      );
      await speech.started.future;
      await controller.voice.stopListening();
      speech.startGate!.complete(true);
      await start;
      speech.results.last('迟到结果');
      expect(received, isEmpty);
      expect(controller.voice.isListening, isFalse);
      expect(speech.cancels, 1);
    },
  );

  for (final scale in [1.0, 1.5]) {
    testWidgets(
      'small phone keeps chat and model picker usable scale=$scale',
      (tester) async {
        tester.view.viewInsets = FakeViewPadding(
          bottom: 300 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        final controller = _createWorkspace(_Speech());
        controller.fixtureMessages = [
          ChatMessage(
            id: 'answer',
            role: ChatRole.assistant,
            text: '已有的回答仍应可以阅读。\n规则说明第一段。\n规则说明第二段。',
            timestamp: DateTime(2026),
          ),
        ];
        await controller.ai.saveAiApiConfig(
          controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
        );
        await _mount(
          tester,
          controller,
          size: const Size(320, 640),
          scale: scale,
        );
        final field = find.byKey(const ValueKey('assistant-draft'));
        final question = List.filled(12, '这是一段较长的规则问题').join('\n');
        await tester.enterText(field, question);
        await tester.pumpAndSettle();
        final editableFinder = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        final editable = tester.state<EditableTextState>(editableFinder);
        final inputRect = tester.getRect(
          find.byKey(const ValueKey('assistant-composer-box')),
        );
        expect(inputRect.height, lessThanOrEqualTo(140));
        expect(inputRect.top, greaterThan(180));
        expect(editable.widget.controller.text, question);
        final fieldScroll = editable.widget.scrollController;
        // TextField owns its scroll controller; inspect the editable's Scrollable.
        final scrolling = tester.state<ScrollableState>(
          find.descendant(of: field, matching: find.byType(Scrollable)).first,
        );
        expect(scrolling.position.maxScrollExtent, greaterThan(0));
        expect(fieldScroll?.hasClients ?? true, isTrue);
        await _capture(tester, 'phone-keyboard-text-$scale');
        await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
        await tester.pumpAndSettle();
        final panel = tester.getRect(
          find.byKey(const ValueKey('desktop-model-picker-panel')),
        );
        expect(panel.height, greaterThan(200));
        expect(panel.bottom, lessThanOrEqualTo(340));
        await _capture(tester, 'phone-model-picker-$scale');
        expect(tester.state<EditableTextState>(editableFinder), same(editable));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('assistant-expand-draft')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('assistant-draft-editor')),
          '展开后编辑的问题',
        );
        await tester.tap(
          find.byKey(const ValueKey('assistant-draft-editor-done')),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, '展开后编辑的问题');
        expect(tester.state<EditableTextState>(editableFinder), same(editable));
        await tester.enterText(field, question);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('assistant-expand-draft')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('assistant-draft-editor')),
          '放弃的修改',
        );
        await tester.tap(find.byTooltip('取消'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('assistant-draft-editor-discard')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('assistant-draft-editor-discard')),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, question);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'desktop exposes all game documents, web links and loading for evidence',
    (tester) async {
      final controller = _createWorkspace(_Speech());
      controller.fixtureMessages = [
        ChatMessage(
          id: 'source',
          role: ChatRole.assistant,
          text: '资料',
          timestamp: DateTime(2026),
          citations: const [
            RuleCitation(
              sourceType: 'web',
              sourceId: 'link',
              title: '参考网页',
              url: 'https://example.org/rules',
            ),
          ],
          evidence: const [
            EvidenceChunk(sourcePath: 'docs/notes.md', content: '说明'),
          ],
        ),
      ];
      await _mount(tester, controller, desktop: true);
      final game = controller.games.first;
      controller.references = [
        for (var i = 1; i <= 4; i++)
          DesktopLibraryResource(
            id: 'r$i',
            gameSlug: game.slug,
            gameTitle: game.title,
            remotePath: 'r$i.pdf',
            title: '规则 $i',
            language: 'zh',
            type: DesktopLibraryResourceType.rulebook,
            format: DesktopLibraryResourceFormat.pdf,
            isRemote: false,
          ),
        _resource(
          'notes',
          'docs/notes.md',
          DesktopLibraryResourceFormat.markdown,
        ),
      ];
      controller.history.openGameAssistant(game.id);
      controller.history
          .editableMessages(useGlobalMode: false)
          .addAll(controller.fixtureMessages!);
      controller.history.publish();
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('desktop-assistant-inspector'));
      expect(panel, findsOneWidget);
      expect(find.text('规则 4'), findsNothing);
      await tester.tap(find.text('共 4 项资料'));
      await tester.pumpAndSettle();
      expect(find.text('规则 4'), findsOneWidget);
      await tester.tap(find.text('收起资料'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: panel, matching: find.text('example.org')),
        findsOneWidget,
      );
      final openLink = find.descendant(of: panel, matching: find.text('打开原帖'));
      expect(
        find.ancestor(of: openLink, matching: find.byType(TextButton)),
        findsOneWidget,
      );
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final copy = find.descendant(of: panel, matching: find.byTooltip('复制链接'));
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pump();
      expect(copied, 'https://example.org/rules');
      final open = find.descendant(of: panel, matching: find.text('打开原文'));
      await tester.ensureVisible(open);

      await tester.tap(open);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('assistant-rule-document-preview')),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );

      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('全屏打开'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MarkdownDocumentScreen>(find.byType(MarkdownDocumentScreen))
            .remotePath,
        'docs/notes.md',
      );
    },
  );
  testWidgets('game mode appears in phone header', (tester) async {
    final controller = _createWorkspace(_Speech());
    await _mount(tester, controller);
    controller.history.openGameAssistant(controller.games.first.id);
    await tester.pump();
    final label = controller.history.allowSmartSupplement(useGlobalMode: false)
        ? controller.copy.smartSupplementLabel
        : controller.copy.knowledgeOnlyLabel;
    expect(find.text(label), findsWidgets);
  });

  testWidgets(
    'wide Markdown citation keeps the composer mounted and clears on session change',
    (tester) async {
      final controller = _createWorkspace(_Speech());
      const path = 'docs/rulebook_cn.md';
      controller.references = [
        _resource(
          'rulebook_cn.md',
          path,
          DesktopLibraryResourceFormat.markdown,
        ),
      ];
      controller.fixtureMessages = [
        ChatMessage(
          id: 'inline-reference',
          role: ChatRole.assistant,
          text: '有依据的回答',
          timestamp: DateTime(2026),
          citations: const [
            RuleCitation(
              sourceType: 'file',
              sourceId: 'rulebook_cn.md',
              path: path,
              title: 'rulebook_cn.md',
              lineStart: 2,
              lineEnd: 2,
            ),
          ],
          evidence: const [
            EvidenceChunk(
              sourcePath: path,
              content: '规则说明',
              lineStart: 2,
              lineEnd: 2,
            ),
          ],
        ),
      ];
      await _mount(tester, controller, desktop: true);
      final composer = find.byKey(const ValueKey('assistant-draft'));
      final original = tester.element(composer);
      final citation = find.descendant(
        of: find.byType(MessageBubble),
        matching: find.text('中文规则书'),
      );
      expect(citation, findsOneWidget);
      expect(find.text('rulebook_cn.md'), findsNothing);
      await tester.tap(citation);
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('desktop-rule-source-0'));
      expect(card, findsOneWidget);
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsNothing,
      );
      await tester.tap(find.descendant(of: card, matching: find.text('打开原文')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('markdown-highlight-1')),
        findsOneWidget,
      );
      expect(find.byType(MarkdownDocumentScreen), findsNothing);
      expect(tester.element(composer), same(original));
      await tester.enterText(composer, '阅读时也能继续追问');
      await tester.pump();
      expect(find.text('全部依据'), findsNothing);
      expect(find.byTooltip('返回'), findsOneWidget);
      await tester.tap(find.byTooltip('全屏打开'));
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownDocumentScreen), findsOneWidget);
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      // Collapsing full screen returns to the inline side preview.
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownDocumentScreen), findsNothing);
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsOneWidget,
      );
      // Navigating back from full screen returns to the citation list.
      await tester.tap(find.byTooltip('全屏打开'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('desktop-assistant-inspector')),
        findsOneWidget,
      );
      // Re-open inline preview and verify session change clears it.
      await tester.tap(find.descendant(of: card, matching: find.text('打开原文')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsOneWidget,
      );
      expect(
        controller.history.openGameAssistant(controller.games.first.id),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'desktop docks reference loading banner in inspector panel instead of chat column and supports cancel',
    (tester) async {
      final gate = Completer<List<int>>();
      final controller = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: _Ai(),
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: _PendingPublishedAssets(gate),
        providerOverrides: [
          libraryResourcesProvider.overrideWith(_References.new),
        ],
        speechService: _Speech(),
        ttsService: NoopStopTts(),
        conversationStore: _Store(),
      );
      final digest = 'a' * 64;
      controller.fixtureMessages = [
        ChatMessage(
          id: 'pub-cited',
          role: ChatRole.assistant,
          text: '已发布规则回答',
          timestamp: DateTime(2026),
          citations: [
            RuleCitation(
              sourceType: 'rulebook',
              sourceId: 'cabo:source:en',
              resourceId: 'cabo:source:en',
              publicationRevision: 2,
              fileSha256: digest,
              title: '公开拍卖 (Open Auction)',
              page: 3,
            ),
          ],
        ),
      ];
      await _mount(tester, controller, desktop: true);
      final panel = find.byKey(const ValueKey('desktop-assistant-inspector'));
      final open = find.descendant(of: panel, matching: find.text('打开原文'));
      await tester.tap(open);
      await tester.pump();

      expect(
        find.descendant(of: panel, matching: find.text('正在打开规则资料')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: panel,
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );
      // Only the inspector banner is shown — no duplicate banner in chat column.
      expect(find.text('正在打开规则资料'), findsOneWidget);

      await tester.tap(find.descendant(of: panel, matching: find.text('取消')));
      await tester.pumpAndSettle();
      expect(find.text('正在打开规则资料'), findsNothing);
      expect(
        find.byKey(const ValueKey('assistant-rule-document-preview')),
        findsNothing,
      );
      gate.complete(const <int>[]);
    },
  );

  testWidgets(
    'Default AI service loads once, auto-selects first model, and retries when its model menu opens',
    (tester) async {
      final ai = _ModelDiscoveryAi();
      final controller = _createWorkspace(_Speech(), ai: ai);
      controller.ai.configureAccountAi('user-a');
      expect(ai.requests, hasLength(1));
      await _mount(tester, controller, desktop: true);
      expect(ai.requests, hasLength(1));
      ai.requests.single.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(controller.ai.availableAiModels, isEmpty);
      await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(ai.requests, hasLength(2));
      ai.requests.last.complete(const [
        AiModel(id: 'gpt-5.6'),
        AiModel(id: 'gpt-6.1-sol'),
      ]);
      await tester.pumpAndSettle();
      expect(controller.ai.hasLoadedAiModelCatalog, isTrue);
      expect(controller.ai.aiApiConfig.model, 'gpt-5.6');
      expect(
        find.byKey(const ValueKey('desktop-model-option-gpt-5.6')),
        findsOneWidget,
      );
    },
  );

  testWidgets('web citation opens the validated external URL', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? opened;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') {
        opened = (call.arguments as Map)['url'] as String?;
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final controller = _createWorkspace(_Speech());
    controller.fixtureMessages = [
      ChatMessage(
        id: 'web-citation',
        role: ChatRole.assistant,
        text: '来自网页的回答',
        timestamp: DateTime(2026),
        citations: const [
          RuleCitation(
            sourceType: 'web',
            sourceId: 'external-guide',
            title: '官方游戏指南',
            url: 'https://example.test/rules',
          ),
        ],
      ),
    ];
    await _mount(tester, controller);
    await tester.tap(find.text('官方example.test'));
    await tester.pumpAndSettle();
    final webCard = find.byKey(const ValueKey('sheet-rule-source-0'));
    expect(webCard, findsOneWidget);
    await tester.tap(find.descendant(of: webCard, matching: find.text('打开原帖')));
    await tester.pumpAndSettle();
    expect(opened, 'https://example.test/rules');
    expect(find.text('无法打开规则资料，请重试。'), findsNothing);
  });

  testWidgets(
    'knowledge-only mode binds the current game and switching it off restores smart mode',
    (tester) async {
      final controller = _createWorkspace(_Speech());
      await _mount(tester, controller);
      expect(controller.history.assistantKnowledgeAvailable, isTrue);
      await controller.history.setAllowSmartSupplement(
        false,
        useGlobalMode: true,
      );
      expect(controller.history.globalUseCurrentGameKnowledge, isTrue);
      expect(
        await PreferencesService().loadGlobalUseCurrentGameKnowledge(),
        isTrue,
      );
      await controller.history.setGlobalUseCurrentGameKnowledge(false);
      expect(controller.history.globalUseCurrentGameKnowledge, isFalse);
      expect(
        controller.history.allowSmartSupplement(useGlobalMode: true),
        isTrue,
      );
    },
  );

  for (final narrowDesktop in [false, true]) {
    testWidgets(
      'indexed citation opens saved passage when offline desktop=$narrowDesktop',
      (tester) async {
        final controller = _createWorkspace(_Speech());
        controller.fixtureMessages = [
          ChatMessage(
            id: 'indexed',
            role: ChatRole.assistant,
            text: '科技符号',
            timestamp: DateTime(2026),
            citations: const [
              RuleCitation(
                sourceType: 'rulebook',
                sourceId: 'rules-en',
                title: '伊什塔尔 Ishtar',
                section: '万神殿 > 伊什塔尔 Ishtar',
                page: 11,
                publicationRevision: 17,
                evidenceId: 'E01',
                excerptBefore: '提供一个科技符号。',
              ),
            ],
          ),
        ];
        await _mount(
          tester,
          controller,
          desktop: narrowDesktop,
          size: narrowDesktop ? const Size(700, 800) : null,
        );
        await tester.tap(find.text('伊什塔尔 Ishtar'));
        await tester.pumpAndSettle();
        final card = find.byKey(const ValueKey('sheet-rule-source-0'));
        await tester.tap(
          find.descendant(of: card, matching: find.text('查看对应规则')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byWidgetPredicate(
              (w) => w is SelectableText && w.data == '提供一个科技符号。',
            ),
          ),
          findsOneWidget,
        );
      },
    );
    testWidgets(
      'citations open PDF page and evidence opens Markdown desktop=$narrowDesktop',
      (tester) async {
        final controller = _createWorkspace(_Speech());
        controller.references = [
          _resource(
            'rules',
            'docs/rules.pdf',
            DesktopLibraryResourceFormat.pdf,
          ),
          _resource(
            'notes',
            'docs/notes.md',
            DesktopLibraryResourceFormat.markdown,
          ),
        ];
        controller.fixtureMessages = [
          ChatMessage(
            id: 'cited',
            role: ChatRole.assistant,
            text: '回答及规则依据',
            timestamp: DateTime(2026),
            citations: const [
              RuleCitation(
                sourceType: 'file',
                sourceId: 'rules',
                title: '规则原文',
                page: 7,
              ),
              RuleCitation(
                sourceType: 'file',
                sourceId: 'missing',
                title: '不可用资料',
              ),
            ],
            evidence: const [
              EvidenceChunk(
                sourcePath: r'\docs\notes.md',
                content: '说明',
                lineStart: 1,
              ),
            ],
          ),
        ];
        await _mount(
          tester,
          controller,
          desktop: narrowDesktop,
          size: narrowDesktop ? const Size(700, 800) : null,
        );
        await tester.tap(find.text('规则原文'));
        await tester.pumpAndSettle();
        final pdfCard = find.byKey(const ValueKey('sheet-rule-source-0'));
        expect(pdfCard, findsOneWidget);
        await tester.tap(
          find.descendant(of: pdfCard, matching: find.text('打开原文')),
        );
        await tester.pumpAndSettle();
        final pdf = tester.widget<PdfDocumentScreen>(
          find.byType(PdfDocumentScreen),
        );
        expect(pdf.remotePath, 'docs/rules.pdf');
        expect(pdf.initialPage, 7);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.text('notes'));
        await tester.pumpAndSettle();
        final mdCard = find.byKey(const ValueKey('sheet-rule-source-2'));
        await tester.ensureVisible(mdCard);
        final mdOpen = find.descendant(of: mdCard, matching: find.text('打开原文'));
        await tester.ensureVisible(mdOpen);
        await tester.tap(mdOpen);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<MarkdownDocumentScreen>(
                find.byType(MarkdownDocumentScreen),
              )
              .remotePath,
          'docs/notes.md',
        );
        await tester.tap(find.text(controller.copy.retry));
        await tester.pumpAndSettle();
        expect(find.byType(Table), findsOneWidget);
        expect(
          find.byKey(const ValueKey('markdown-highlight-1')),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is SelectableText && w.textSpan?.toPlainText() == '抽取 2 张牌。',
          ),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.text('不可用资料'));
        await tester.pumpAndSettle();
        final missingCard = find.byKey(const ValueKey('sheet-rule-source-1'));
        final missingOpen = find.descendant(
          of: missingCard,
          matching: find.text('打开原文'),
        );
        await tester.ensureVisible(missingOpen);
        await tester.tap(missingOpen);
        await tester.pumpAndSettle();
        expect(find.text('无法打开规则资料，请重试。'), findsOneWidget);
        expect(find.byType(PdfDocumentScreen), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<void> _mount(
  WidgetTester tester,
  ProviderContainer controller, {
  bool desktop = false,
  Size? size,
  double scale = 1,
}) async {
  addTearDown(controller.dispose);
  await tester.runAsync(controller.catalog.reloadGames);
  controller.history.openGlobalAssistant();
  controller.read(assistantServicesProvider).speechAvailable = true;
  controller.history
      .editableMessages(useGlobalMode: true)
      .addAll(controller.fixtureMessages ?? []);
  controller.history.publish();
  await tester.binding.setSurfaceSize(
    size ?? (desktop ? const Size(1280, 800) : const Size(390, 844)),
  );
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: controller,
      child: MaterialApp(
        theme: AppTheme.buildTheme(controller.palette),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: RepaintBoundary(
            key: const ValueKey('assistant-interaction-capture'),
            child: child!,
          ),
        ),
        home: desktop
            ? Scaffold(body: DesktopAssistantPane())
            : AssistantChatScreen(useGlobalMode: true),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  final path = Platform.environment['ASSISTANT_INTERACTION_CAPTURE_DIR'];
  if (path == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('assistant-interaction-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ImageByteFormat.png);
      await Directory(path).create(recursive: true);
      await File('$path/$name.png').writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

DesktopLibraryResource _resource(
  String id,
  String path,
  DesktopLibraryResourceFormat format,
) => DesktopLibraryResource(
  id: id,
  gameSlug: 'reference',
  gameTitle: '规则',
  remotePath: path,
  title: id,
  language: 'zh',
  type: DesktopLibraryResourceType.reference,
  format: format,
  isRemote: false,
);

ProviderContainer _createWorkspace(_Speech speech, {AiService? ai}) =>
    createTestWorkspace(
      preferencesService: PreferencesService(),
      aiService: ai ?? _Ai(),
      gameManifestService: FixtureGameManifestService(),
      remoteAssetService: _Assets(),
      providerOverrides: [
        libraryResourcesProvider.overrideWith(_References.new),
      ],
      speechService: speech,
      ttsService: NoopStopTts(),
      conversationStore: _Store(),
    );

extension _ControllerFixture on ProviderContainer {
  List<ChatMessage>? get fixtureMessages =>
      (resources as _References).fixtureMessages;
  set fixtureMessages(List<ChatMessage>? messages) =>
      (resources as _References).fixtureMessages = messages;
  set references(List<DesktopLibraryResource> items) =>
      (resources as _References).references = items;
}

class _References extends LibraryResources {
  List<ChatMessage>? fixtureMessages;
  List<DesktopLibraryResource>? references;
  @override
  List<DesktopLibraryResource> get libraryResources =>
      references ?? super.libraryResources;
}

class _Speech extends SpeechService {
  final results = <ValueChanged<String>>[];
  final started = Completer<void>();
  Completer<bool>? startGate;
  int stops = 0;
  int cancels = 0;
  VoidCallback? stopped;
  @override
  Future<bool> reinitialize({VoidCallback? onListeningStopped}) async => true;
  @override
  Future<bool> startListening({
    required AppLanguage language,
    required ValueChanged<String> onResult,
    required VoidCallback onListeningStopped,
    ValueChanged<double>? onSoundLevel,
  }) async {
    results.add(onResult);
    stopped = onListeningStopped;
    if (!started.isCompleted) started.complete();
    return startGate == null ? true : await startGate!.future;
  }

  @override
  Future<void> stopListening() async {
    stops++;
  }

  @override
  Future<void> cancelListening() async {
    cancels++;
  }
}

class _Store extends ConversationStore {
  @override
  Future<String?> load() async => null;
  @override
  Future<void> save(String payload) async {}
}

class _Ai extends Fake implements AiService {
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) async* {
    yield BoardGameAiStreamEvent(
      isDone: true,
      answer: BoardGameAiAnswer(
        text: '已收到问题',
        source: AnswerSource.generalAdvice,
      ),
    );
  }

  @override
  void dispose() {}
}

class _Assets extends RemoteAssetService {
  int _notesAttempts = 0;

  @override
  bool get accessAllowed => true;
  @override
  Future<CachedAsset?> ensureCached({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
    bool allowCachedFallback = true,
  }) async => null;
  @override
  Future<String?> loadText({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
  }) async {
    if (remotePath != 'docs/notes.md') return '# 原文\n规则说明';
    if (++_notesAttempts == 1) return null;
    return '## 原文\n\n抽取 **2 张牌**。\n\n人数 | 手牌\n---|---\n2 | 3';
  }
}

class _PendingPublishedAssets extends _Assets {
  _PendingPublishedAssets(this.gate);
  final Completer<List<int>> gate;

  @override
  Future<List<int>> publishedBytes(
    String resourceId,
    int revision,
    String digest, {
    Completer<void>? abort,
    void Function(int received, int? total)? onProgress,
  }) async {
    final result = await Future.any<List<int>>([
      gate.future,
      if (abort != null)
        abort.future.then((_) => throw StateError('Cancelled')),
    ]);
    return result;
  }
}

class _ModelDiscoveryAi extends _Ai {
  final requests = <Completer<List<AiModel>>>[];
  @override
  Future<List<AiModel>> listModels(AiApiConfig config) {
    final response = Completer<List<AiModel>>();
    requests.add(response);
    return response.future;
  }
}
