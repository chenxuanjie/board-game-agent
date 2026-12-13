part of '../conversation_drawer_test.dart';

Future<void> _settleAssistant(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
}

Future<void> _mountResponsiveAssistant(
  WidgetTester tester,
  AppController controller, {
  required bool spatial,
}) async {
  addTearDown(() => tester.binding.setSurfaceSize(null));
  if (spatial) {
    await controller.setColorScheme(ColorSchemeOption.spatialCinema);
  }
  await controller.saveAiApiConfig(
    controller.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
  );
  controller.browseSession.destination = 'assistant';
  controller.openGlobalAssistant();
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.buildTheme(controller.palette),
      home: spatial
          ? SpatialWorkspace(controller: controller, onOpenAbout: () {})
          : LayoutBuilder(
              builder: (_, box) =>
                  DesktopResponsive.supportsDesktopViewport(box.biggest)
                  ? DesktopWorkspace(controller: controller, onOpenAbout: () {})
                  : HomeScreen(controller: controller, onOpenAbout: () {}),
            ),
    ),
  );
  await _settleAssistant(tester);
  if (spatial) {
    await tester.tap(find.byKey(const ValueKey('spatial-menu-assistant')));
    await _settleAssistant(tester);
  }
}

void _assistantSessionFlowTests() {
  for (final spatial in [false, true]) {
    _uiTest(
      'stream across breakpoints and switch via drawer and sidebar spatial=$spatial',
      (tester) async {
        final ai = _SessionStreams();
        final controller = await _controller(MemoryConversationStore(), ai: ai);
        addTearDown(controller.dispose);
        await _mountResponsiveAssistant(tester, controller, spatial: spatial);

        final field = find.byKey(const ValueKey('assistant-draft'));
        TextEditingController editor() =>
            tester.widget<TextField>(field).controller!;
        Future<void> resize(Size size) async {
          await tester.binding.setSurfaceSize(size);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: '$size');
        }

        Future<void> ask(String text) async {
          await tester.enterText(field, text);
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('desktop-composer-send')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(editor().text, isEmpty);
          expect(ai.requests.last.prompt, text);
        }

        const narrow = Size(390, 844);
        const wide = Size(1440, 900);
        await ask('通用问题');
        final first = ai.requests.single.events;
        first.add(
          BoardGameAiStreamEvent(
            answer: BoardGameAiAnswer(
              text: '通用回答',
              source: AnswerSource.generalAdvice,
            ),
            isDone: true,
          ),
        );
        await first.close();
        await _settleAssistant(tester);
        const globalDraft = TextEditingValue(
          text: '下一条通用问题',
          selection: TextSelection.collapsed(offset: 2),
        );
        editor().value = globalDraft;
        expect(controller.openGameAssistant('puerto-rico'), isTrue);
        await _settleAssistant(tester);
        final gameId = controller.selectedConversationId!;
        await ask('游戏问题');
        final game = ai.requests.last.events;
        const gameDraft = TextEditingValue(
          text: '下一条游戏问题',
          selection: TextSelection(baseOffset: 5, extentOffset: 1),
        );
        editor().value = gameDraft;
        game.add(const BoardGameAiStreamEvent(delta: '开头'));
        await resize(narrow);
        expect(find.byType(AssistantChatScreen), findsOneWidget);
        expect(editor().value, gameDraft);
        expect(controller.isSendingForContext(useGlobalMode: false), isTrue);
        await tester.tap(
          find.byKey(const ValueKey('assistant-conversations-trigger')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        game.add(const BoardGameAiStreamEvent(delta: '未刷新的末尾'));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('assistant-conversation-global')),
        );
        await tester.pump();
        expect(controller.selectedConversationId, 'global');
        await _settleAssistant(tester);
        expect(editor().value, globalDraft);
        expect(controller.selectedConversation!.messages.last.text, '通用回答');
        game.add(const BoardGameAiStreamEvent(delta: '已取消的迟到内容'));
        unawaited(game.close());
        await resize(wide);
        expect(find.byType(DesktopAssistantPane), findsOneWidget);
        await tester.tap(
          find.byKey(ValueKey('assistant-conversation-$gameId')),
        );
        await _settleAssistant(tester);
        expect(editor().value, gameDraft);
        final partial = controller.selectedConversation!.messages.last;
        expect(partial.text, '开头未刷新的末尾');
        expect(partial.canRetry, isTrue);
        expect(partial.isStreaming, isFalse);
        expect(
          controller.selectedConversation!.lastRun!.status.name,
          'cancelled',
        );
        expect(find.byTooltip(controller.copy.retry), findsOneWidget);
        await tester.tap(find.byTooltip(controller.copy.retry));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(ai.requests.map((r) => r.prompt), ['通用问题', '游戏问题', '游戏问题']);
        final retry = ai.requests.last.events;
        retry.add(const BoardGameAiStreamEvent(delta: '重试中'));
        await resize(narrow);
        expect(editor().value, gameDraft);
        await tester.tap(find.byKey(const ValueKey('assistant-composer-send')));
        await _settleAssistant(tester);
        expect(controller.isSendingForContext(useGlobalMode: false), isFalse);
        unawaited(retry.close());
        await resize(wide);
        expect(controller.selectedConversation!.messages, hasLength(2));
        expect(controller.selectedConversation!.messages.last.text, '重试中');
        expect(editor().value, gameDraft);
        expect(ai.requests, hasLength(3));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

class _SessionStreams extends _UnusedAi {
  final requests =
      <({String prompt, StreamController<BoardGameAiStreamEvent> events})>[];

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
  }) {
    final events = StreamController<BoardGameAiStreamEvent>();
    requests.add((prompt: prompt, events: events));
    return events.stream;
  }

  @override
  void dispose() {
    for (final run in requests) {
      unawaited(run.events.close());
    }
  }
}
