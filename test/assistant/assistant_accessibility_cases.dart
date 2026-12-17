part of '../conversation_drawer_test.dart';

void _assistantAccessibilityTests() {
  for (final desktop in [false, true]) {
    for (final scale in [1.0, 1.5]) {
      for (final history in [false, true]) {
        _uiTest(
          'assistant guidelines desktop=$desktop history=$history scale=$scale',
          (tester) async {
            final semantics = tester.ensureSemantics();
            try {
              final controller = await _controller(MemoryConversationStore());
              addTearDown(controller.dispose);
              controller.history.openGlobalAssistant();
              await controller.ai.saveAiApiConfig(
                controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
              );
              if (history) {
                await controller.runs.sendPrompt('游戏规则', useGlobalMode: true);
              }
              final size = desktop
                  ? const Size(1280, 800)
                  : const Size(390, 844);
              _setAssistantViewport(tester, size);
              await _mount(
                tester,
                controller,
                size,
                desktop: desktop,
                textScale: scale,
              );
              final draft = find.byKey(const ValueKey('assistant-draft'));
              if (history) {
                await tester.enterText(draft, '下一步');
                await tester.pumpAndSettle();
                expect(find.text('已完成的回答'), findsOneWidget);
                expect(find.byTooltip(controller.copy.send), findsOneWidget);
              }
              await _checkAssistantTargets(tester, desktop: desktop);
              _checkAssistantColors(tester, history: history);

              // The screenshot histogram can pick antialiased edges or a chip
              // outline as the foreground of small CJK text. Check actual paint
              // colors at both scales and rendered contrast with larger glyphs.
              if (scale == 1.5) {
                await expectLater(
                  tester,
                  meetsGuideline(textContrastGuideline),
                );
              }
              await tester.pumpWidget(const SizedBox.shrink());
            } finally {
              semantics.dispose();
            }
          },
        );
      }
    }
  }

  _uiTest('assistant guidelines during streaming, cancellation and retry', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final ai = _SessionStreams();
      final controller = await _controller(MemoryConversationStore(), ai: ai);
      addTearDown(controller.dispose);
      await controller.settings.setColorScheme(ColorSchemeOption.spatialCinema);
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      const size = Size(320, 700);
      _setAssistantViewport(tester, size);
      await _mount(tester, controller, size);
      await tester.enterText(
        find.byKey(const ValueKey('assistant-draft')),
        '测试问题',
      );
      await tester.pumpAndSettle();
      final action = find.byKey(const ValueKey('assistant-composer-send'));
      final data = tester.getSemantics(action).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.hasAction(SemanticsAction.longPress), isTrue);
      expect(data.tooltip, controller.copy.send);
      await tester.tap(action);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final response = ai.requests.single.events;
      response.add(const BoardGameAiStreamEvent(delta: '暂存内容'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byTooltip(controller.copy.stopGenerating), findsOneWidget);
      await _checkAssistantTargets(tester, desktop: false);
      await tester.tap(action);
      await tester.pumpAndSettle();
      unawaited(response.close());
      expect(find.byTooltip(controller.copy.retry), findsOneWidget);
      await _checkAssistantTargets(tester, desktop: false);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      semantics.dispose();
    }
  });
}

void _setAssistantViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _checkAssistantTargets(
  WidgetTester tester, {
  required bool desktop,
}) async {
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  if (desktop) {
    // Guard the existing compact pointer layout against shrinking its
    // smallest icon targets. Touch surfaces use the platform guidelines.
    await expectLater(
      tester,
      meetsGuideline(
        const MinimumTapTargetGuideline(
          size: Size.square(32),
          link: 'docs/development-standards.md#ui',
        ),
      ),
    );
  } else {
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
  }
}

void _checkAssistantColors(WidgetTester tester, {required bool history}) {
  final palette = AppPalette.of(
    tester.element(find.byKey(const ValueKey('assistant-draft'))),
  );
  void check(String label, Color ink, Color surface) {
    final back = Color.alphaBlend(surface, palette.pageBackground);
    final a = Color.alphaBlend(ink, back).computeLuminance();
    final b = back.computeLuminance();
    expect(
      (math.max(a, b) + .05) / (math.min(a, b) + .05),
      greaterThanOrEqualTo(4.5),
      reason: label,
    );
  }

  if (!history) {
    final prompt = tester.widget<Text>(find.text('回合流程'));
    check('快捷提问', prompt.style!.color!, palette.surface);
    final subtitle = tester.widget<Text>(find.text('可以从回合流程、术语或具体情境开始。'));
    check('提问指引', subtitle.style!.color!, palette.pageBackground);
    return;
  }
  final badge = find.text('智能补充');
  final decoration =
      tester
              .widget<Container>(
                find
                    .ancestor(of: badge, matching: find.byType(Container))
                    .first,
              )
              .decoration!
          as BoxDecoration;
  check('回答来源', tester.widget<Text>(badge).style!.color!, decoration.color!);
  final fields = tester.widgetList<EditableText>(find.byType(EditableText));
  for (final (text, surface) in [
    ('下一步', palette.inputSurface),
    ('游戏规则', palette.surfaceVariant),
  ]) {
    final field = fields.singleWhere((item) => item.controller.text == text);
    check(text, field.style.color!, surface);
  }
  final reply = tester
      .widgetList<Text>(
        find.descendant(
          of: find.byType(SelectionArea),
          matching: find.byType(Text),
        ),
      )
      .singleWhere(
        (item) => (item.data ?? item.textSpan?.toPlainText()) == '已完成的回答',
      );
  final replyColor =
      reply.style?.color ?? reply.textSpan?.style?.color ?? palette.textPrimary;
  check('已完成的回答', replyColor, palette.pageBackground);
}
