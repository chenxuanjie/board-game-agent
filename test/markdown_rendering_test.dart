import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _rules = '''
## 回合流程

抽取 **2 张牌**。

> 保留 `A`

| Players | Gold |
| --- | ---: |
| 2 | 3 |
''';

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Noto Sans SC',
    )..addFont(rootBundle.load('assets/fonts/NotoSansSC-Variable.ttf'))).load();
  });

  Finder selectable(String text) => find.byWidgetPredicate(
    (w) => w is SelectableText && w.textSpan?.toPlainText() == text,
  );

  void expectRules() {
    expect(find.byType(Table), findsOneWidget);
    for (final text in ['回合流程', '抽取 2 张牌。', '保留 A', 'Players', 'Gold']) {
      expect(selectable(text), findsOneWidget, reason: text);
    }
  }

  testWidgets(
    'streaming and completed answers retain selectable text and tables',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final (width, scale) in [
        (320.0, 2.0),
        (390.0, 1.5),
        (430.0, 1.0),
        (720.0, 1.25),
        (1280.0, 1.0),
        (1440.0, 2.0),
      ]) {
        await tester.binding.setSurfaceSize(Size(width, 800));
        for (final streaming in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(PaletteRegistry.spatialCinema),
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 800),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: MessageBubble(
                      message: ChatMessage(
                        id: 'rules',
                        role: ChatRole.assistant,
                        text: _rules,
                        timestamp: DateTime(2026),
                        state: streaming
                            ? ChatMessageState.streaming
                            : ChatMessageState.complete,
                      ),
                      desktopLayout: width >= 760,
                      palette: PaletteRegistry.spatialCinema,
                      onSpeak: null,
                      copy: AppCopy(AppLanguage.zhHans),
                    ),
                  ),
                ),
              ),
            ),
          );
          expectRules();
          expect(tester.takeException(), isNull);
        }
      }

      // The final render replaces the stream blocks. Select a single cell
      // and use Flutter's selection toolbar, independently of full-answer copy.
      await tester.pumpAndSettle();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.hasStrings') return {'value': false};
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'] as String;
          }
          return null;
        },
      );
      final field = tester.state<EditableTextState>(
        find.descendant(
          of: selectable('Gold'),
          matching: find.byType(EditableText),
        ),
      );
      final render = field.renderEditable;
      final caret = render.getLocalRectForCaret(const TextPosition(offset: 1));
      await tester.longPressAt(render.localToGlobal(caret.center));
      await tester.pumpAndSettle();
      expect(field.textEditingValue.selection.textInside('Gold'), 'Gold');
      expect(field.mounted, isTrue);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(copied, 'Gold');
    },
  );
}
