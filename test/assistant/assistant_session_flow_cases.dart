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
    await controller.settings.setColorScheme(ColorSchemeOption.spatialCinema);
  }
  await controller.ai.saveAiApiConfig(
    controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
  );
  controller.browseSession.destination = 'assistant';
  controller.history.openGlobalAssistant();
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: controller.providers,
      child: MaterialApp(
        theme: AppTheme.buildTheme(controller.palette),
        home: spatial
            ? SpatialWorkspace(controller: controller, onOpenAbout: () {})
            : LayoutBuilder(
                builder: (_, box) =>
                    DesktopResponsive.supportsDesktopViewport(box.biggest)
                    ? DesktopWorkspace(
                        controller: controller,
                        onOpenAbout: () {},
                      )
                    : HomeScreen(controller: controller, onOpenAbout: () {}),
              ),
      ),
    ),
  );
  await _settleAssistant(tester);
  if (spatial) {
    await tester.tap(find.byKey(const ValueKey('spatial-menu-assistant')));
    await _settleAssistant(tester);
  }
}

class _AccountDraftStore extends MemoryConversationStore {
  @override
  ConversationStore forIdentityScope(
    String? userId, {
    BoardPersonalStore? store,
  }) => MemoryConversationStore(identityUserId: userId);
}

void _assistantSessionFlowTests() {
  _uiTest('global knowledge follows browsing on the next turn only', (
    tester,
  ) async {
    final ai = _SessionStreams();
    final controller = await _controller(MemoryConversationStore(), ai: ai);
    addTearDown(controller.dispose);
    await controller.ai.saveAiApiConfig(
      controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
    );
    controller.history.ensureAssistantSession();
    final id = controller.history.selectedConversationId;
    await controller.history.setGlobalUseCurrentGameKnowledge(true);
    final original = controller.selectedGame.id;
    final other = controller.games.firstWhere((g) => g.id != original);
    for (final game in [original, other.id]) {
      final run = controller.runs.sendPrompt(
        'about $game',
        useGlobalMode: true,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(ai.gameIds.last, game);
      expect(ai.usesGameKnowledge.last, isTrue);
      controller.selectGame(other.id);
      controller.history.ensureAssistantSession();
      expect(controller.history.selectedConversationId, id);
      expect(controller.runs.isSendingForContext(useGlobalMode: true), isTrue);
      final stream = ai.requests.last.events;
      stream.add(
        BoardGameAiStreamEvent(
          answer: BoardGameAiAnswer(
            text: game,
            source: AnswerSource.generalAdvice,
          ),
          isDone: true,
        ),
      );
      await stream.close();
      await tester.pump(const Duration(milliseconds: 300));
      await run;
    }
    expect(ai.gameIds, [original, other.id]);
  });

  _uiTest(
    'restored desktop assistant creates a draft again after account change',
    (tester) async {
      final store = _AccountDraftStore();
      final controller = await _controller(store);
      addTearDown(controller.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      controller.browseSession.destination = 'assistant';
      expect(controller.history.selectedConversation, isNull);
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          home: DesktopWorkspace(controller: controller, onOpenAbout: () {}),
        ),
      );
      await _settleAssistant(tester);
      final field = find.byKey(const ValueKey('assistant-draft'));
      expect(field, findsOneWidget);
      expect(controller.history.selectedConversation?.isDraft, isTrue);
      expect(controller.history.selectedConversationIsGlobal, isTrue);
      expect(store.writes, 0);
      await tester.enterText(field, 'private draft');
      final change = controller.workspaceTransition.switchIdentityScope('next');
      controller.history.ensureAssistantSession();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(controller.isSwitchingIdentityScope, isFalse);
      await change;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(controller.identityUserId, 'next');
      expect(controller.history.selectedConversation?.isDraft, isTrue);
      expect(controller.history.selectedConversationIsGlobal, isTrue);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final spatial in [false, true]) {
    _uiTest('home and game browsing preserve streaming chat spatial=$spatial', (
      tester,
    ) async {
      final ai = _SessionStreams();
      final controller = await _controller(MemoryConversationStore(), ai: ai);
      addTearDown(controller.dispose);
      await _mountResponsiveAssistant(tester, controller, spatial: spatial);
      if (!spatial) {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        await _settleAssistant(tester);
      }
      controller.history.openGameAssistant('puerto-rico');
      await _settleAssistant(tester);
      final id = controller.history.selectedConversationId;
      final field = find.byKey(const ValueKey('assistant-draft'));
      final run = controller.runs.sendPrompt('question');
      await tester.pump(const Duration(milliseconds: 250));
      final stream = ai.requests.single.events;
      stream.add(const BoardGameAiStreamEvent(delta: 'first'));
      await tester.pump(const Duration(milliseconds: 100));
      tester.widget<TextField>(field).controller!.text = 'draft';
      Future<void> navigate(String target) async {
        final button = find.byKey(
          ValueKey(spatial ? 'spatial-menu-$target' : 'mobile-tab-$target'),
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await navigate('home');
      expect(field, findsNothing);
      final other = controller.games.firstWhere((g) => g.id != 'puerto-rico');
      controller.selectGame(other.id);
      expect(controller.selectedGame.id, other.id);
      expect(controller.history.selectedConversationId, id);
      expect(controller.runs.isSendingForContext(useGlobalMode: false), isTrue);
      stream.add(const BoardGameAiStreamEvent(delta: ' second'));
      await navigate(spatial ? 'assistant' : 'ai');
      expect(controller.history.selectedConversationId, id);
      expect(controller.runs.isSendingForContext(useGlobalMode: false), isTrue);
      expect(tester.widget<TextField>(field).controller!.text, 'draft');
      expect(
        controller.history.messagesForContext(useGlobalMode: false).last.text,
        'first second',
      );
      BoardGameAiStreamEvent finish(String text) => BoardGameAiStreamEvent(
        answer: BoardGameAiAnswer(
          text: text,
          source: AnswerSource.generalAdvice,
        ),
        isDone: true,
      );
      stream.add(finish('first second'));
      await stream.close();
      await tester.pump(const Duration(milliseconds: 300));
      await run;
      expect(
        controller.history.messagesForContext(useGlobalMode: false).last.text,
        'first second',
      );
      final next = controller.runs.sendPrompt('next');
      await tester.pump(const Duration(milliseconds: 250));
      expect(ai.gameIds.last, 'puerto-rico');
      expect(ai.requests, hasLength(2));
      ai.requests.last.events.add(finish('done'));
      await ai.requests.last.events.close();
      await tester.pump(const Duration(milliseconds: 300));
      await next;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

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
        expect(controller.history.openGameAssistant('puerto-rico'), isTrue);
        await _settleAssistant(tester);
        final gameId = controller.history.selectedConversationId!;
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
        expect(
          controller.runs.isSendingForContext(useGlobalMode: false),
          isTrue,
        );
        await tester.tap(
          find.byKey(const ValueKey('assistant-conversations-trigger')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.textContaining('生成中'), findsWidgets);
        game.add(const BoardGameAiStreamEvent(delta: '未刷新的末尾'));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('assistant-conversation-global')),
        );
        await tester.pump();
        expect(controller.history.selectedConversationId, 'global');
        await _settleAssistant(tester);
        expect(editor().value, globalDraft);
        expect(
          controller.history.selectedConversation!.messages.last.text,
          '通用回答',
        );
        expect(controller.runs.isConversationRunning(gameId), isTrue);
        game.add(const BoardGameAiStreamEvent(delta: '后台继续'));
        await resize(wide);
        expect(find.byType(DesktopAssistantPane), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(ValueKey('desktop-chat-row-$gameId')),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(ValueKey('assistant-conversation-$gameId')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(editor().value, gameDraft);
        final live = controller.history.selectedConversation!.messages.last;
        expect(live.text, '开头未刷新的末尾后台继续');
        expect(live.isStreaming, isTrue);
        await tester.tap(find.byKey(const ValueKey('desktop-composer-send')));
        await _settleAssistant(tester);
        unawaited(game.close());
        final partial = controller.history.selectedConversation!.messages.last;
        expect(partial.text, live.text);
        expect(partial.canRetry, isTrue);
        expect(partial.isStreaming, isFalse);
        expect(
          controller.history.selectedConversation!.lastRun!.status.name,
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
        expect(
          controller.runs.isSendingForContext(useGlobalMode: false),
          isFalse,
        );
        unawaited(retry.close());
        await resize(wide);
        expect(controller.history.selectedConversation!.messages, hasLength(2));
        expect(
          controller.history.selectedConversation!.messages.last.text,
          '重试中',
        );
        expect(editor().value, gameDraft);
        expect(ai.requests, hasLength(3));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

class _SessionStreams extends _UnusedAi {
  final gameIds = <String>[];
  final usesGameKnowledge = <bool>[];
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
    gameIds.add(game.id);
    usesGameKnowledge.add(useCurrentGameKnowledge);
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
