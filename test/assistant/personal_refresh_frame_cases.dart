part of '../conversation_drawer_test.dart';

void _personalRefreshFrameTests() {
  for (final desktop in [false, true]) {
    _uiTest(
      'personal reload keeps history and composer mounted desktop=$desktop',
      (tester) async {
        final store = _RefreshHistoryStore()
          ..value = _usedConversationStore().value;
        final controller = (await tester.runAsync(() async {
          final controller = _buildController(store);
          await controller.initialize();
          await controller.workspaceTransition.switchIdentityScope(
            'frame-test',
          );
          return controller;
        }))!;
        addTearDown(controller.dispose);
        await tester.binding.setSurfaceSize(
          desktop ? const Size(1280, 800) : const Size(390, 844),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              theme: desktop
                  ? buildDesktopTheme()
                  : AppTheme.buildTheme(controller.palette),
              home: desktop
                  ? Scaffold(body: DesktopAssistantPane())
                  : AssistantChatScreen(useGlobalMode: true),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(controller.isSwitchingIdentityScope, isFalse);
        expect(controller.history.selectedConversationId, 'global');

        final draftField = find.byKey(const ValueKey('assistant-draft'));
        final composer = find.descendant(
          of: draftField,
          matching: find.byType(EditableText),
        );
        await tester.enterText(draftField, '未发送的草稿');
        await tester.pump();
        expect(controller.assistantSession.current.id, 'global');
        final editor = tester.state<EditableTextState>(composer);
        const selection = TextSelection(baseOffset: 1, extentOffset: 3);
        editor.widget.controller.selection = selection;
        final message = find.text('原有问题');
        final messageElement = tester.element(message);

        expect(controller.personalDataIdle, isTrue);
        late Future<bool> reload;
        late Future<bool> search;
        var finished = false;
        await tester.runAsync(() async {
          store.holdRead();
          reload = controller.reloadServicePersonalState();
          await store.entered!.future.timeout(const Duration(seconds: 2));
          search = controller.searches.recordSearch('回读期间的搜索').whenComplete(() {
            finished = true;
          });
        });

        void expectStableFrame() {
          expect(controller.isSwitchingIdentityScope, isFalse);
          expect(controller.history.selectedConversationId, 'global');
          expect(controller.rankings.favoriteRankingSourceReady, isTrue);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          expect(find.bySemanticsLabel('正在切换账号会话'), findsNothing);
          expect(find.bySemanticsLabel('正在打开助手'), findsNothing);
          expect(tester.element(message), same(messageElement));
          expect(tester.state<EditableTextState>(composer), same(editor));
          expect(editor.widget.controller.text, '未发送的草稿');
          expect(editor.widget.controller.selection, selection);
        }

        for (var frame = 0; frame < 6; frame++) {
          // Force the actual workbench to build while its storage read is pending.
          controller.history.publish();
          await tester.pump(const Duration(milliseconds: 16));
          expectStableFrame();
        }
        final refreshed = await tester.runAsync(() async {
          expect(finished, isFalse);
          store.release!.complete();
          final ok = await reload;
          expect(await search, isTrue);
          expect(controller.searches.items.first.query, '回读期间的搜索');
          return ok;
        });
        expect(refreshed, isTrue);
        await tester.pump(const Duration(milliseconds: 16));
        expectStableFrame();
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  test(
    'send and create wait outside the conversation queue during personal reload',
    () async {
      final store = _RefreshHistoryStore()
        ..value = _usedConversationStore().value;
      final controller = _buildController(store);
      await controller.initialize();
      await controller.workspaceTransition.switchIdentityScope('frame-test');
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await controller.history.retryConversationSave();
      expect(controller.personalDataIdle, isTrue);
      store.holdRead();
      final firstReload = controller.reloadServicePersonalState();
      await store.entered!.future.timeout(const Duration(seconds: 2));
      var sent = false;
      final sending = controller.runs
          .sendPrompt('刷新期间发送', useGlobalMode: true)
          .then((accepted) {
            sent = true;
            return accepted;
          });
      await Future<void>.delayed(Duration.zero);
      expect(sent, isFalse);
      store.release!.complete();
      expect(await firstReload, isTrue);
      expect(await sending, isTrue);
      expect(
        controller.history.selectedConversation?.messages.last.text,
        '已完成的回答',
      );

      await controller.history.retryConversationSave();
      expect(controller.personalDataIdle, isTrue);
      store.holdRead();
      final secondReload = controller.reloadServicePersonalState();
      await store.entered!.future.timeout(const Duration(seconds: 2));
      var created = false;
      final creating = controller.history
          .createConversation(useGlobalMode: true)
          .then((id) {
            created = true;
            return id;
          });
      await Future<void>.delayed(Duration.zero);
      expect(created, isFalse);
      store.release!.complete();
      expect(await secondReload, isTrue);
      final id = await creating;
      expect(controller.history.selectedConversationId, id);
      controller.dispose();
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );
}

class _RefreshHistoryStore extends MemoryConversationStore {
  _RefreshHistoryStore() : super(identityUserId: 'frame-test');
  Completer<void>? entered;
  Completer<void>? release;

  void holdRead() {
    entered = Completer<void>();
    release = Completer<void>();
  }

  @override
  ConversationStore forIdentityScope(
    String? userId, {
    BoardPersonalStore? store,
  }) => userId == identityUserId
      ? this
      : MemoryConversationStore(identityUserId: userId);

  @override
  Future<String?> load() async {
    final gate = release;
    if (gate != null && !gate.isCompleted) {
      entered!.complete();
      await gate.future;
    }
    return super.load();
  }
}
