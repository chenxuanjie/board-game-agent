part of '../desktop_workspace_test.dart';

void _registerDesktopTypographyTests(_DesktopWorkspaceTestContext context) {
  testWidgets('real font stays readable at 125 percent in desktop controls', (
    tester,
  ) async {
    final shadowsDisabled = debugDisableShadows;
    debugDisableShadows = false;
    try {
      await context.controller.ai.saveAiApiConfig(
        context.controller.ai.aiApiConfig.copyWith(
          model: 'gpt-5.6-luna',
          apiKey: 'test-key',
        ),
      );
      await context.controller.ai.refreshAiModels();
      await _mount(
        tester,
        context.controller,
        const Size(1280, 800),
        textScaler: const TextScaler.linear(1.25),
      );
      await _captureDesktopTypography(tester, 'home');
      expect(tester.takeException(), isNull);

      await _navigate(tester, '设置');
      await tester.tap(
        find.byKey(const ValueKey<String>('desktop-settings-tab-ai')),
      );
      await tester.pumpAndSettle();
      final speed = find.byKey(
        const ValueKey<String>('desktop-settings-ai-speed'),
      );
      await tester.ensureVisible(speed);
      await tester.pumpAndSettle();
      for (final dropdown in tester.widgetList<DropdownButton<dynamic>>(
        find.byWidgetPredicate((widget) => widget is DropdownButton<dynamic>),
      )) {
        expect(dropdown.style?.fontFamily, 'Noto Sans SC');
      }
      await _captureDesktopTypography(tester, 'settings');
      expect(
        find.descendant(of: speed, matching: find.text('快速')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.descendant(of: speed, matching: find.text('标准')).hitTestable(),
        findsOneWidget,
      );
      for (final label in ['标准', '快速']) {
        final rendered = tester.renderObject<RenderParagraph>(
          find.descendant(of: speed, matching: find.text(label)),
        );
        expect(rendered.text.style?.fontFamily, 'Noto Sans SC');
        expect(rendered.didExceedMaxLines, isFalse);
      }
      final provider = find.byKey(
        const ValueKey<String>('desktop-settings-ai-provider'),
      );
      await tester.ensureVisible(provider);
      await tester.tap(provider);
      await tester.pumpAndSettle();
      await _captureDesktopTypography(tester, 'speed-menu');
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await _navigate(tester, 'AI助手');
      await tester.tap(find.byKey(const ValueKey('assistant-draft')));
      await tester.pumpAndSettle();
      final triggerRect = tester.getRect(
        find.byKey(const ValueKey<String>('desktop-model-selector')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('desktop-model-selector')),
      );
      await tester.pumpAndSettle();
      final pickerRect = tester.getRect(
        find.byKey(const ValueKey<String>('desktop-model-picker-panel')),
      );
      expect((pickerRect.right - triggerRect.right).abs(), lessThan(2));
      final searchContext = tester.element(
        find.byKey(const ValueKey<String>('desktop-model-picker-panel')),
      );
      expect(
        Theme.of(searchContext).textTheme.bodySmall?.fontFamily,
        'Noto Sans SC',
      );
      final focused = Theme.of(
        searchContext,
      ).inputDecorationTheme.focusedBorder;
      expect(focused?.borderSide.color, DesktopColors.orange);
      await _captureDesktopTypography(tester, 'model-picker');
      await _captureDesktopTypography(tester, 'reasoning-picker');
      final xhigh = find.descendant(
        of: find.byKey(
          const ValueKey<String>('desktop-reasoning-option-xhigh'),
        ),
        matching: find.byType(Text),
      );
      expect(
        tester.renderObject<RenderParagraph>(xhigh).didExceedMaxLines,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    } finally {
      debugDisableShadows = shadowsDisabled;
    }
  });
}

// Optional screenshots use production widgets and the bundled font. They are
// test-rendered previews, not evidence of native OS rasterization.
Future<void> _captureDesktopTypography(WidgetTester tester, String name) async {
  final directory = Platform.environment['DESKTOP_UI_CAPTURE_DIR'];
  if (directory == null || directory.isEmpty) return;
  // Asset decoding uses real asynchronous work; allow it to complete before
  // capturing an isolated test that has not warmed the image/SVG caches.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey<String>('desktop-test-capture')),
  );
  await tester.runAsync(() async {
    final rendered = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await rendered.toByteData(format: ImageByteFormat.png);
      if (bytes == null) {
        throw StateError('Desktop screenshot could not be encoded');
      }
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      rendered.dispose();
    }
  });
}
