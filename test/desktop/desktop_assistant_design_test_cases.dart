part of '../desktop_workspace_test.dart';

void _registerAssistantDesignTests(_DesktopWorkspaceTestContext context) {
  for (final mobile in [true, false]) {
    _assistantDesignTest(
      'long history is lazy and reaches both ends (mobile=$mobile)',
      (tester) async {
        final store = MemoryConversationStore()
          ..value = jsonEncode({
            'version': 4,
            'selectedConversationId': 'global',
            'conversations': {
              'global': {
                'id': 'global',
                'title': 'History',
                'scope': 'global',
                'opened': true,
                'createdAt': '2026-01-01T00:00:00Z',
                'updatedAt': '2026-01-01T01:00:00Z',
                'messages': [
                  for (var i = 0; i < 100; i++)
                    ChatMessage(
                      id: 'history-$i',
                      role: i.isEven ? ChatRole.user : ChatRole.assistant,
                      text:
                          'Message $i\n${List.filled(i % 5 + 1, 'Content line').join('\n')}',
                      timestamp: DateTime.utc(2026).add(Duration(seconds: i)),
                    ).toMap(),
                ],
              },
            },
          });
        final controller = (await tester.runAsync(() async {
          final controller = await _createController(
            conversationStore: store,
            ttsService: UnavailableTts(),
          );
          await controller.initialize();
          return controller;
        }))!;
        addTearDown(controller.dispose);
        await tester.binding.setSurfaceSize(
          mobile ? const Size(390, 844) : const Size(1280, 800),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              theme: AppTheme.buildTheme(controller.palette),
              home: mobile
                  ? AssistantChatScreen(useGlobalMode: true)
                  : Scaffold(body: DesktopAssistantPane()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        List<MessageBubble> bubbles() => tester
            .widgetList<MessageBubble>(find.byType(MessageBubble))
            .toList();
        expect(bubbles().length, lessThan(30));
        expect(
          bubbles().any((bubble) => bubble.message.id == 'history-99'),
          isTrue,
        );
        final scrollable = find.descendant(
          of: find.byKey(
            ValueKey(
              'assistant-message-list-${controller.history.selectedConversationId}',
            ),
          ),
          matching: find.byType(Scrollable),
        );
        tester.state<ScrollableState>(scrollable.first).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(
          bubbles().any((bubble) => bubble.message.id == 'history-0'),
          isTrue,
        );
        final session = controller.assistantSession;
        session.selectConversation('global', messageId: 'history-70');
        final first = session.highlight!;
        session.revealMessage('history-71');
        session.finishReveal(first.serial, found: false);
        expect(session.highlight?.id, 'history-71');
        for (var frame = 0; frame < 120; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(
          bubbles().any((bubble) => bubble.message.id == 'history-71'),
          isTrue,
        );
        await tester.pump(const Duration(seconds: 4));
        expect(session.highlight, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
  _assistantDesignTest(
    'stream updates stay local and cancellation retains batched text',
    (tester) async {
      final ai = _NextSendAi();
      final controller = await tester.runAsync(
        () => _createController(
          aiService: ai,
          preferencesService: _InMemoryPreferencesService(),
          ttsService: UnavailableTts(),
        ),
      );
      addTearDown(controller!.dispose);
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(
          apiKey: 'test-only',
          model: 'gpt-6-sol',
          baseUrl: 'https://test.example/v1',
        ),
      );
      controller.history.openGlobalAssistant();
      await _mount(tester, controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      final sending = controller.runs.sendPrompt(
        'stream test',
        useGlobalMode: true,
      );
      await pumpUntilLocalCommit(tester, () => ai.streams.isNotEmpty);
      await tester.pump(const Duration(milliseconds: 100));
      var globalChanges = 0, contentChanges = 0;
      controller.listen(conversationListProvider, (_, _) => globalChanges++);
      controller.listen(
        streamingReplyProvider(controller.history.selectedConversationId!),
        (_, _) => contentChanges++,
      );
      ai.streams.single.add(
        BoardGameAiStreamEvent(
          runEvent: AiRunEvent(
            runId: 'perf-run',
            sequence: 0,
            type: AiRunEventType.runStarted,
            timestamp: DateTime.utc(2026),
          ),
        ),
      );
      await tester.pump();
      for (var batch = 0; batch < 8; batch++) {
        for (var i = 0; i < 20; i++) {
          ai.streams.single.add(
            BoardGameAiStreamEvent(
              delta: 'word ',
              runEvent: AiRunEvent(
                runId: 'perf-run',
                sequence: batch * 20 + i + 1,
                type: AiRunEventType.textDelta,
                timestamp: DateTime.utc(2026),
                delta: 'word ',
              ),
            ),
          );
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(globalChanges, 0);
      expect(contentChanges, inInclusiveRange(8, 10));
      expect(
        controller.history.selectedConversation!.messages.last.text,
        List.filled(160, 'word ').join(),
      );
      expect(
        controller.runs
            .aiRunEventsForContext(useGlobalMode: true)
            .any((event) => event.type == AiRunEventType.textDelta),
        isFalse,
      );
      ai.streams.single.add(const BoardGameAiStreamEvent(delta: 'tail'));
      await tester.pump(); // Still buffered; stopping must flush it.
      await controller.runs.stopGenerating(useGlobalMode: true);
      await tester.pump();
      await sending;
      expect(
        controller.history.selectedConversation!.messages.last.text,
        endsWith('tail'),
      );
      expect(controller.runs.isSendingForContext(useGlobalMode: true), isFalse);
      expect(globalChanges, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    for (final selected in ['', 'gpt-6-sol']) {
      _assistantDesignTest(
        'model discovery failure has one status and one refresh at $size with "$selected"',
        (tester) async {
          final ai = _RetryModelDiscoveryAi();
          final controller = await tester.runAsync(
            () => _createController(
              aiService: ai,
              preferencesService: _InMemoryPreferencesService(),
            ),
          );
          addTearDown(controller!.dispose);
          await controller.ai.saveAiApiConfig(
            AiApiConfig.defaultOpenAi.copyWith(
              apiKey: 'test-only',
              baseUrl: 'https://models.example.test/v1',
              model: selected,
            ),
          );
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          var configureCalls = 0;
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: controller,
              child: MaterialApp(
                theme: AppTheme.buildTheme(controller.palette),
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: AssistantModelSelector(
                      enabled: true,
                      onConfigureAi: () => configureCalls++,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(
            find.byKey(const ValueKey('desktop-model-selector')),
          );
          await tester.pumpAndSettle();
          expect(ai.requests, 1);
          expect(
            find.textContaining(controller.copy.aiApiModelsFailed),
            findsOneWidget,
          );
          expect(find.text('模型获取失败，请重试。'), findsNothing);
          expect(find.text('重新获取'), findsNothing);
          expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
          expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
          expect(
            find.byKey(const ValueKey('desktop-model-picker-retry')),
            findsNothing,
          );
          if (selected.isNotEmpty) {
            expect(
              find.byKey(ValueKey('desktop-model-option-$selected')),
              findsOneWidget,
            );
          }
          ai.fail = false;
          await tester.tap(
            find.byKey(const ValueKey('assistant-model-refresh')),
          );
          await tester.pumpAndSettle();
          expect(ai.requests, 2);
          expect(find.text(controller.copy.aiApiModelsFailed), findsNothing);
          expect(
            find.byKey(const ValueKey('desktop-model-option-gpt-5.6-sol')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const ValueKey('assistant-configure-ai')),
          );
          await tester.pumpAndSettle();
          expect(configureCalls, 1);
          expect(
            find.byKey(const ValueKey('desktop-model-picker-panel')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  _assistantDesignTest(
    'service switch preserves a configured built-in provider and can switch back',
    (tester) async {
      final controller = await tester.runAsync(
        () => _createController(
          preferencesService: _InMemoryPreferencesService(),
        ),
      );
      addTearDown(controller!.dispose);
      await controller.ai.saveAiApiConfig(
        AiApiConfig.defaultCustom.copyWith(
          name: 'Personal service',
          baseUrl: 'https://example.test/v1',
          apiKey: 'custom-key',
          model: 'gpt-6-sol',
        ),
      );
      await controller.ai.saveAiApiConfig(
        AiApiConfig.defaultOpenAi.copyWith(
          apiKey: 'builtin-key',
          model: 'gpt-6-astra',
        ),
      );
      await _mount(tester, controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      await tester.tap(find.byKey(const ValueKey('assistant-draft')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('assistant-service-selector')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal service · gpt-6-sol'));
      await tester.pumpAndSettle();
      expect(controller.ai.aiApiConfig.name, 'Personal service');
      expect(
        controller.ai.customAiPresets.any(
          (p) => p.name == 'OpenAI' && p.apiKey == 'builtin-key',
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
  _assistantDesignTest(
    'running reply keeps its model and mode while next-send choices change',
    (tester) async {
      final ai = _NextSendAi();
      final controller = await tester.runAsync(
        () => _createController(
          aiService: ai,
          preferencesService: _InMemoryPreferencesService(),
          ttsService: UnavailableTts(),
        ),
      );
      addTearDown(controller!.dispose);
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(
          model: 'gpt-6-astra',
          apiKey: 'test-only',
          baseUrl: 'https://test.example/v1',
        ),
      );
      await controller.history.setAllowSmartSupplement(
        true,
        useGlobalMode: true,
      );
      controller.history.openGlobalAssistant();
      await controller.ai.refreshAiModels();
      await _mount(tester, controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      final sending = controller.runs.sendPrompt('第一个问题', useGlobalMode: true);
      await pumpUntilLocalCommit(tester, () => ai.configs.isNotEmpty);
      await tester.pump();
      expect(ai.configs.single.model, 'gpt-6-astra');
      expect(ai.modes.single, AiAnswerMode.smartSupplement);
      await tester.tap(find.byKey(const ValueKey('assistant-context-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(
        find.byKey(const ValueKey('assistant-context-knowledge')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        controller.history.allowSmartSupplement(useGlobalMode: true),
        isFalse,
      );
      Navigator.of(
        tester.element(
          find.byKey(const ValueKey('assistant-context-knowledge')),
        ),
      ).pop();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('assistant-draft')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.byKey(const ValueKey('desktop-model-option-gpt-5.6-sol')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.ai.aiApiConfig.model, 'gpt-5.6-sol');
      final changingEffort = controller.ai.setAiReasoningEffort(
        AiReasoningEffort.high,
      );
      // Drain fake-zone completion callbacks before awaiting the queued write.
      await tester.pump();
      await changingEffort;
      final changingSpeed = controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(responseSpeed: AiResponseSpeed.fast),
        forNextRun: true,
      );
      await tester.pump();
      await changingSpeed;
      expect(controller.runs.isSendingForContext(useGlobalMode: true), isTrue);
      expect(ai.aborts, 0);
      ai.streams.first.add(const BoardGameAiStreamEvent(delta: '原请求继续完成'));
      ai.streams.first.add(
        BoardGameAiStreamEvent(
          answer: BoardGameAiAnswer(
            text: '原请求继续完成',
            source: AnswerSource.generalAdvice,
          ),
          isDone: true,
        ),
      );
      unawaited(ai.streams.first.close());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await sending;
      expect(
        controller.history.selectedConversation!.messages.last.text,
        '原请求继续完成',
      );
      expect(
        controller.history.selectedConversation!.lastRun!.model,
        'gpt-6-astra',
      );
      expect(
        controller.runs
            .aiRunEventsForContext(useGlobalMode: true)
            .where((event) => event.model != null)
            .every((event) => event.model == 'gpt-6-astra'),
        isTrue,
      );
      Navigator.of(
        tester.element(
          find.byKey(const ValueKey('desktop-model-picker-panel')),
        ),
      ).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final next = controller.runs.sendPrompt('下一个问题', useGlobalMode: true);
      await pumpUntilLocalCommit(tester, () => ai.configs.length == 2);
      await tester.pump();
      expect(ai.configs.last.model, 'gpt-5.6-sol');
      expect(ai.configs.last.reasoningEffort, AiReasoningEffort.high);
      expect(ai.configs.last.responseSpeed, AiResponseSpeed.fast);
      expect(ai.modes.last, AiAnswerMode.libraryAll);
      await controller.runs.stopGenerating(useGlobalMode: true);
      await tester.pump();
      await next;
      expect(ai.aborts, 1);
      expect(tester.takeException(), isNull);
    },
  );

  _assistantDesignTest(
    'resource access shows the application service on demand',
    (tester) async {
      final webDav = WebDavSettingsController(
        store: _MemoryWebDavSettingsStore(
          const WebDavSettings(
            mode: ExternalStorageMode.webDav,
            baseUrl: 'https://dav.example.com/friend/',
          ),
        ),
        connectionTester: const _SuccessfulWebDavConnectionTester(),
      );
      await webDav.load();
      addTearDown(webDav.dispose);
      final controller = _createSourcePreviewWorkspace(webDav);
      await controller.connectivity.refreshAssetAccessStatus();
      addTearDown(controller.dispose);
      await _mount(tester, controller, const Size(1280, 800));
      await _navigate(tester, '设置');
      await _selectDesktopSettingsTab(tester, 'data');
      final summary = find.byKey(const ValueKey('resource-access-summary'));
      await tester.ensureVisible(summary);
      await tester.pumpAndSettle();
      expect(find.text('资源可用'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('resource-source-application_service')),
        findsNothing,
      );
      await tester.tap(summary);
      await tester.pumpAndSettle();
      final card = find.byKey(
        const ValueKey('resource-source-application_service'),
      );
      expect(
        find.descendant(of: card, matching: find.text('公开资料')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('已连接')),
        findsOneWidget,
      );
      expect(
        find.text(
          'https://catalog.example/v1/apps/board_game_agent/catalog/revision',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('resource-source-lan_share')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('resource-source-cznas_dev')),
        findsNothing,
      );
      expect(find.text('已连接 1/2'), findsNothing);
      expect(
        find.byKey(const ValueKey('desktop-settings-webdav-url')).hitTestable(),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in const [Size(320, 600), Size(1280, 800)]) {
    _assistantDesignTest(
      'unconfigured model picker shrinks to its notice at $size',
      (tester) async {
        await context.controller.ai.saveAiApiConfig(AiApiConfig.defaultOpenAi);
        await _mount(tester, context.controller, size);
        await _navigate(tester, 'AI助手');
        await tester.tap(find.byKey(const ValueKey('assistant-draft')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
        await tester.pumpAndSettle();
        expect(find.text('请先在设置中配置 AI 服务'), findsOneWidget);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('desktop-model-picker-panel')))
              .height,
          lessThan(230),
        );
        expect(find.text('服务等级'), findsNothing);
        expect(
          find.byKey(const ValueKey('assistant-configure-ai')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('assistant-configure-ai')));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester
              .widget<DesktopSettingsPane>(find.byType(DesktopSettingsPane))
              .focusAiSettings,
          isTrue,
        );
        final highlight = tester.widget<AnimatedContainer>(
          find.byKey(const ValueKey('ai-settings-highlight')),
        );
        expect(
          ((highlight.foregroundDecoration! as BoxDecoration).border! as Border)
              .top
              .color,
          isNot(Colors.transparent),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  _assistantDesignTest(
    'model picker fits one model without a blank list area',
    (tester) async {
      await context.controller.ai.saveAiApiConfig(
        context.controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await _mount(tester, context.controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      await tester.tap(find.byKey(const ValueKey('assistant-draft')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('desktop-model-picker-list'));
      final option = find.byKey(
        const ValueKey('desktop-model-option-gpt-5.6-luna'),
      );
      expect(
        tester.getSize(list).height - tester.getSize(option).height,
        lessThan(20),
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('desktop-model-picker-panel')))
            .height,
        lessThan(400),
      );
      await _captureDesktopTypography(tester, 'model-picker-content-height');
      expect(tester.takeException(), isNull);
    },
  );

  _assistantDesignTest(
    'failed model config write retains current choice and retry works',
    (tester) async {
      final preferences = _FailingAiPreferences();
      final controller = await tester.runAsync(
        () => _createController(preferencesService: preferences),
      );
      addTearDown(controller!.dispose);
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-6-astra'),
      );
      preferences.fail = true;
      await expectLater(
        controller.ai.setAiModel('gpt-5.6-luna'),
        throwsStateError,
      );
      expect(controller.ai.aiApiConfig.model, 'gpt-6-astra');
      expect((await preferences.loadAiApiConfig()).model, 'gpt-6-astra');
      preferences.fail = false;
      await controller.ai.setAiModel('gpt-5.6-luna');
      expect(controller.ai.aiApiConfig.model, 'gpt-5.6-luna');
      expect((await preferences.loadAiApiConfig()).model, 'gpt-5.6-luna');
    },
  );

  _assistantDesignTest(
    'assistant header is explicit and model summary has uniform type',
    (tester) async {
      await context.controller.ai.saveAiApiConfig(
        context.controller.ai.aiApiConfig.copyWith(
          model: 'gpt-6-astra',
          reasoningEffort: AiReasoningEffort.max,
        ),
      );
      await _mount(tester, context.controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      expect(find.byIcon(Icons.more_horiz_rounded), findsNothing);
      expect(
        find.byKey(const ValueKey('assistant-header-new-conversation')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-model-selector')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-composer-scope')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('desktop-answer-mode-selector')),
        findsNothing,
      );
      final composer = tester.getRect(
        find.byKey(const ValueKey('desktop-composer-box')),
      );
      final send = tester.getRect(
        find.byKey(const ValueKey('desktop-composer-send')),
      );
      expect(composer.right - send.right, lessThanOrEqualTo(14));
      final inspectorToggle = tester.getRect(
        find.byKey(const ValueKey('desktop-assistant-inspector-toggle')),
      );
      expect(1280 - inspectorToggle.right, lessThanOrEqualTo(16));
      await tester.tap(find.byKey(const ValueKey('assistant-draft')));
      await tester.pumpAndSettle();
      final model = find.descendant(
        of: find.byKey(const ValueKey('desktop-model-selector')),
        matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
      );
      expect(model, findsOneWidget);
      expect(find.text('最高'), findsNothing);
      expect(find.text('极高'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('assistant-context-button')));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is ListTile &&
              (widget.key == const ValueKey('assistant-context-knowledge') ||
                  widget.key == const ValueKey('assistant-context-smart')),
        ),
        findsNWidgets(2),
      );
      expect(
        find.byKey(const ValueKey('assistant-context-knowledge')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('assistant-context-smart')),
        findsOneWidget,
      );
      await _captureDesktopTypography(tester, 'assistant-answer-mode');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-context-knowledge')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in const [Size(320, 600), Size(736, 700), Size(1280, 800)]) {
    _assistantDesignTest(
      'answer choices stay within viewport at $size and enlarged text',
      (tester) async {
        await _mount(
          tester,
          context.controller,
          size,
          textScaler: const TextScaler.linear(1.25),
        );
        await _navigate(tester, 'AI助手');
        await tester.tap(
          find.byKey(const ValueKey('assistant-context-button')),
        );
        await tester.pumpAndSettle();
        for (final key in [
          'assistant-context-knowledge',
          'assistant-context-smart',
        ]) {
          final rect = tester.getRect(find.byKey(ValueKey(key)));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width));
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(size.height));
        }
        await tester.tapAt(const Offset(1, 1));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('assistant-context-smart')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  _assistantDesignTest(
    'general web search preserves the draft and only adds one prefix',
    (tester) async {
      final controller = context.controller;
      await controller.ai.saveAiApiConfig(AiApiConfig.defaultLoomex);
      controller.history.openGlobalAssistant();
      await _mount(tester, controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      final draft = find.byKey(const ValueKey('assistant-draft'));
      await tester.enterText(draft, '最新动态');
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('assistant-context-button')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('assistant-context-web-search')),
        );
        await tester.pumpAndSettle();
        expect(find.text('联网搜索：最新动态'), findsOneWidget);
      }
    },
  );

  _assistantDesignTest(
    'answer choice persists, rolls back failure and allows retry',
    (tester) async {
      final preferences = _ControlledAnswerPreferences();
      final controller = createTestWorkspace(
        preferencesService: preferences,
        aiService: _FakeAiService(),
        conversationStore: MemoryConversationStore(),
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: OfflineAssets(),
        speechService: SpeechService(),
        ttsService: UnavailableTts(),
      );
      addTearDown(controller.dispose);
      await tester.runAsync(controller.catalog.reloadGames);
      controller.history.openGlobalAssistant();
      await _mount(tester, controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      expect(find.text('通用 · 智能补充'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('assistant-header-scope-anchor')),
      );
      await tester.pumpAndSettle();
      final knowledge = find.byKey(
        const ValueKey('assistant-context-knowledge'),
      );
      final smart = find.byKey(const ValueKey('assistant-context-smart'));
      await tester.tap(knowledge);
      await tester.pump(const Duration(milliseconds: 180));
      expect(preferences.calls, 1);
      expect(tester.widget<ListTile>(smart).enabled, isFalse);
      await tester.tap(smart);
      await tester.pump();
      expect(preferences.calls, 1);
      preferences.completion.complete();
      await tester.pumpAndSettle();
      expect(preferences.saved, AiAnswerMode.libraryAll);
      expect(
        find.text('${controller.selectedGame.title} · 知识库综合'),
        findsOneWidget,
      );
      expect(controller.history.globalUseCurrentGameKnowledge, isTrue);
      expect(preferences.savedUseContext, isTrue);
      expect(controller.history.globalAnswerMode, AiAnswerMode.libraryAll);
      expect(controller.history.gameAnswerMode, AiAnswerMode.smartSupplement);
      preferences.completion = Completer<void>();
      preferences.fail = true;
      await tester.tap(smart);
      await tester.pump(const Duration(milliseconds: 180));
      preferences.completion.complete();
      await tester.pumpAndSettle();
      expect(controller.history.globalAnswerMode, AiAnswerMode.libraryAll);
      expect(preferences.saved, AiAnswerMode.libraryAll);
      expect(find.text('设置未保存，请重试'), findsOneWidget);
      expect(tester.widget<ListTile>(smart).enabled, isTrue);
      preferences.completion = Completer<void>();
      preferences.fail = false;
      await tester.tap(smart);
      await tester.pump(const Duration(milliseconds: 180));
      preferences.completion.complete();
      await tester.pumpAndSettle();
      expect(controller.history.globalAnswerMode, AiAnswerMode.smartSupplement);
      expect(preferences.saved, AiAnswerMode.smartSupplement);
      expect(controller.history.gameAnswerMode, AiAnswerMode.smartSupplement);
      expect(preferences.calls, 3);
      expect(tester.takeException(), isNull);
    },
  );

  _assistantDesignTest(
    'cover continuity completes and rapid navigation cancels its overlay',
    (tester) async {
      await _mount(tester, context.controller, const Size(1280, 800));
      await _navigate(tester, '游戏库');
      final game = context.controller.games.first;
      final poster = find.byKey(ValueKey('desktop-poster-${game.id}'));
      await tester.tap(_desktopCardAction(poster));
      await tester.pump();
      await tester.pump();
      expect(find.byType(GameCoverFlight), findsOneWidget);
      expect(find.byType(DesktopGameDetailPane), findsOneWidget);
      expect(find.byType(DesktopGamesPane), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(GameCoverFlight), findsNothing);
      await _navigate(tester, '首页');
      await _navigate(tester, '游戏库');
      await tester.tap(_desktopCardAction(poster));
      await tester.pump();
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('desktop-sidebar-item-sidebar_ai.png')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GameCoverFlight), findsNothing);
      expect(find.byType(DesktopAssistantPane), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _assistantDesignTest(
    'favorite feedback shows intent immediately, guards duplicate presses and reports rollback',
    (tester) async {
      final preferences = _ControlledFavoritePreferences();
      final controller = createTestWorkspace(
        preferencesService: preferences,
        aiService: _FakeAiService(),
        conversationStore: MemoryConversationStore(),
        gameManifestService: FixtureGameManifestService(),
        remoteAssetService: OfflineAssets(),
        speechService: SpeechService(),
        ttsService: UnavailableTts(),
      );
      await tester.runAsync(controller.catalog.reloadGames);
      addTearDown(controller.dispose);
      final game = controller.games.first;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: buildDesktopTheme(),
            home: Scaffold(body: FavoriteToggleButton(game: game)),
          ),
        ),
      );
      final button = find.descendant(
        of: find.byType(FavoriteToggleButton),
        matching: find.byType(IconButton),
      );
      await tester.tap(button);
      await tester.pump();
      expect(preferences.calls, 1);
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      expect(
        tester
            .widget<FavoriteFeedbackIcon>(find.byType(FavoriteFeedbackIcon))
            .selected,
        isTrue,
      );
      tester.widget<IconButton>(button).onPressed!();
      await tester.pump();
      expect(preferences.calls, 1);
      preferences.completion.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        tester
            .widget<FavoriteFeedbackIcon>(find.byType(FavoriteFeedbackIcon))
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<ScaleTransition>(
              find.descendant(
                of: find.byType(FavoriteFeedbackIcon),
                matching: find.byType(ScaleTransition),
              ),
            )
            .scale
            .value,
        greaterThan(1),
      );
      await tester.pumpAndSettle();
      preferences.completion = Completer<void>();
      preferences.fail = true;
      await tester.tap(button);
      await tester.pump();
      preferences.completion.complete();
      await tester.pumpAndSettle();
      expect(controller.favorites.isFavorite(game), isTrue);
      expect(find.text(controller.copy.favoriteSaveFailed), findsOneWidget);
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      expect(preferences.calls, 2);
      expect(tester.takeException(), isNull);
    },
  );

  _assistantDesignTest(
    'rapid sidebar navigation keeps one current page and restores the draft',
    (tester) async {
      await _mount(tester, context.controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      await tester.enterText(
        find.byKey(const ValueKey('assistant-draft')),
        '保留这份草稿',
      );
      await tester.pump();
      for (final asset in [
        'sidebar_library.png',
        'sidebar_ai.png',
        'sidebar_settings.png',
        'sidebar_ai.png',
      ]) {
        await tester.tap(find.byKey(ValueKey('desktop-sidebar-item-$asset')));
        await tester.pump(const Duration(milliseconds: 25));
        expect(
          find.byType(DesktopAssistantPane),
          asset == 'sidebar_ai.png' ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('assistant-draft')))
            .controller!
            .text,
        '保留这份草稿',
      );
    },
  );

  for (final size in const [
    Size(320, 600),
    Size(736, 700),
    Size(1280, 800),
    Size(1920, 1080),
  ]) {
    _assistantDesignTest(
      'assistant welcome and tools fit at $size with large text',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        context.controller.history.openGlobalAssistant();
        await context.controller.ai.saveAiApiConfig(
          context.controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: context.controller,
            child: MaterialApp(
              theme: buildDesktopTheme(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.25)),
                child: child!,
              ),
              home: Scaffold(body: DesktopAssistantPane()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('assistant-welcome')), findsOneWidget);
        final composer = tester.getRect(
          find.byKey(const ValueKey('desktop-composer-box')),
        );
        expect(composer.width, lessThanOrEqualTo(760));
        expect(composer.left, greaterThanOrEqualTo(0));
        expect(composer.right, lessThanOrEqualTo(size.width));
        expect(composer.bottom, lessThanOrEqualTo(size.height));
        expect(
          find.byKey(const ValueKey('desktop-composer-send')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  _assistantDesignTest(
    'prompt cards fill a draft and preserve it when no model is selected',
    (tester) async {
      await _mount(tester, context.controller, const Size(1280, 800));
      await _navigate(tester, 'AI助手');
      await _captureDesktopTypography(tester, 'assistant-welcome');
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('assistant-prompt-0')),
          matching: find.byType(InkWell),
        ),
      );
      await tester.pumpAndSettle();
      final draft = tester.widget<TextField>(
        find.byKey(const ValueKey('assistant-draft')),
      );
      expect(draft.controller!.text, '帮我梳理一遍回合流程');
      expect(draft.focusNode!.hasFocus, isTrue);
      expect(
        context.controller.history.selectedConversation!.messages,
        isEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('desktop-composer-send')));
      await tester.pump();
      expect(
        context.controller.history.selectedConversation!.messages,
        isEmpty,
      );
      expect(draft.controller!.text, '帮我梳理一遍回合流程');
      expect(
        find.text(context.controller.copy.aiApiModelRequired),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  _assistantDesignTest('new chat isolates a draft and history restores it', (
    tester,
  ) async {
    final controller = createTestWorkspace(
      preferencesService: _InMemoryPreferencesService(),
      aiService: _FakeAiService(),
      conversationStore: MemoryConversationStore(),
      gameManifestService: FixtureGameManifestService(),
      remoteAssetService: OfflineAssets(),
      speechService: SpeechService(),
      ttsService: UnavailableTts(),
    );
    await tester.runAsync(controller.catalog.reloadGames);
    addTearDown(controller.dispose);
    await _mount(tester, controller, const Size(1280, 800));
    await _navigate(tester, 'AI助手');
    await tester.runAsync(() async {
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await controller.runs.sendPrompt('已有对话用于草稿恢复', useGlobalMode: true);
    });
    await tester.pumpAndSettle();
    final original = controller.history.selectedConversationId!;
    await tester.enterText(
      find.byKey(const ValueKey('assistant-draft')),
      '原会话草稿',
    );
    await tester.tap(
      find.byKey(const ValueKey('assistant-header-new-conversation')),
    );
    await tester.pumpAndSettle();
    expect(controller.history.selectedConversationId, isNot(original));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('assistant-draft')))
          .controller!
          .text,
      isEmpty,
    );
    expect(
      find.byKey(const ValueKey('desktop-conversation-sidebar')),
      findsOneWidget,
    );
    await _captureDesktopTypography(tester, 'assistant-sidebar');
    await tester.tap(find.byKey(ValueKey('assistant-conversation-$original')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('assistant-draft')))
          .controller!
          .text,
      '原会话草稿',
    );
    expect(tester.takeException(), isNull);
  });

  _assistantDesignTest('composer keyboard keeps Shift Enter as a newline', (
    tester,
  ) async {
    await _mount(tester, context.controller, const Size(1280, 800));
    await _navigate(tester, 'AI助手');
    final draft = find.byKey(const ValueKey('assistant-draft'));
    await tester.enterText(draft, '第一行');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(context.controller.history.selectedConversation!.messages, isEmpty);
    expect(find.text(context.controller.copy.aiApiModelRequired), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(
      find.text(context.controller.copy.aiApiModelRequired),
      findsOneWidget,
    );
    expect(tester.widget<TextField>(draft).controller!.text, contains('第一行'));
  });
}

class _RetryModelDiscoveryAi extends _FakeAiService {
  bool fail = true;
  int requests = 0;

  @override
  Future<List<AiModel>> listModels(AiApiConfig config) async {
    requests++;
    if (fail) throw StateError('test model discovery failure');
    return super.listModels(config);
  }
}

class _ControlledFavoritePreferences extends _InMemoryPreferencesService {
  Completer<void> completion = Completer<void>();
  bool fail = false;
  int calls = 0;
  @override
  Future<void> saveFavoriteGames(Iterable<FavoriteGameRecord> records) async {
    calls++;
    await completion.future;
    if (fail) throw StateError('test write failure');
    await super.saveFavoriteGames(records);
  }
}

class _ControlledAnswerPreferences extends _InMemoryPreferencesService {
  Completer<void> completion = Completer<void>();
  bool fail = false;
  int calls = 0;
  AiAnswerMode? saved;
  bool? savedUseContext;
  @override
  Future<void> saveGlobalAnswerSettings(
    AiAnswerMode mode,
    bool useContext,
  ) async {
    await saveGlobalAnswerMode(mode);
    savedUseContext = useContext;
  }

  @override
  Future<void> saveGlobalAnswerMode(AiAnswerMode mode) async {
    calls++;
    await completion.future;
    if (fail) throw StateError('test mode write failure');
    saved = mode;
  }
}

class _FailingAiPreferences extends _InMemoryPreferencesService {
  bool fail = false;
  @override
  Future<AiApiConfig> loadAiApiConfig() async =>
      _aiApiConfig ?? await super.loadAiApiConfig();
  @override
  Future<void> saveAiApiConfig(AiApiConfig config) async {
    if (fail) throw StateError('test AI config write failure');
    await super.saveAiApiConfig(config);
  }
}

void _assistantDesignTest(String name, WidgetTesterCallback body) {
  testWidgets(name, (tester) async {
    final previous = debugDisableShadows;
    try {
      debugDisableShadows = false;
      await body(tester);
    } finally {
      debugDisableShadows = previous;
    }
  });
}

class _NextSendAi extends _FakeAiService {
  final configs = <AiApiConfig>[];
  final modes = <AiAnswerMode>[];
  final streams = <StreamController<BoardGameAiStreamEvent>>[];
  int aborts = 0;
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
    configs.add(config);
    modes.add(answerMode);
    final events = StreamController<BoardGameAiStreamEvent>();
    streams.add(events);
    abortTrigger?.then((_) {
      aborts++;
      if (!events.isClosed) unawaited(events.close());
    });
    return events.stream;
  }
}

ProviderContainer _createSourcePreviewWorkspace(
  WebDavSettingsController webDav,
) => createTestWorkspace(
  providerOverrides: [
    webDavSettingsControllerProvider.overrideWithValue(webDav),
  ],
  preferencesService: _InMemoryPreferencesService(),
  aiService: _FakeAiService(),
  gameManifestService: FixtureGameManifestService(),
  speechService: SpeechService(),
  ttsService: UnavailableTts(),
  remoteAssetService: _PreviewAssets(),
);

class _PreviewAssets extends OfflineAssets {
  @override
  Uri get serviceOrigin => Uri.parse('https://catalog.example');
  @override
  Future<ConnectivityStatus> checkAccess(
    AssetSourceConfig source, {
    Completer<void>? abort,
    void Function(int)? onRevision,
  }) async => ConnectivityStatus(
    state: ConnectivityState.success,
    message: '资源可用',
    checkedAt: DateTime.now(),
  );
}
