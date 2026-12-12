import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/services/markdown_sanitizer.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final speech = MarkdownSanitizer.toSpeechPlainText;

  test('keeps rule quantities, link titles and inline code', () {
    expect(
      speech('每人获得 **2 枚金币**，见[规则书](https://example.com)，执行 `A`。'),
      '每人获得 2 枚金币，见规则书，执行 A。',
    );
    expect(
      speech(
        'See [**setup** and *scoring*][book].\n\n[book]: https://example.com/(a)',
      ),
      'See setup and scoring.',
    );
  });

  test('keeps ordered steps and pauses between blocks and nested items', () {
    expect(
      speech('''
### 回合流程

1. 抽取 **2 张牌**
2. 执行最多 *3 次行动*
   - 交易
   - 建造
3. 弃掉多余的手牌。

---

> 注意！不要补牌。
'''),
      '回合流程。第1步，抽取 2 张牌。第2步，执行最多 3 次行动。交易。建造。第3步，弃掉多余的手牌。注意！不要补牌。',
    );
  });

  test('uses English step numbers, including non-default starts and gaps', () {
    expect(
      speech(
        '3. Draw **2** cards.\r\n4. ~~Pass~~\r\n5. Play `A`',
        language: AppLanguage.en,
      ),
      'Step 3, Draw 2 cards. Step 5, Play A.',
    );
  });

  test('pairs each value with its column without shifting empty cells', () {
    expect(
      speech('''
| 玩家人数 | 起始金币 | 起始手牌 |
|---|---:|---:|
| 2 人 | **3** | 5 |
| 3 人 | | `6` |
'''),
      '玩家人数 2 人，起始金币 3，起始手牌 5。玩家人数 3 人，起始手牌 6。',
    );
    expect(
      speech('Players | Gold\n---|---\n2 | 3\n4 | 5', language: AppLanguage.en),
      'Players 2, Gold 3. Players 4, Gold 5.',
    );
  });

  test('ignores URLs without consuming following Chinese text or code', () {
    expect(
      speech('详见规则 https://example.org/a，剩余**5 枚**。继续。'),
      '详见规则，剩余5 枚。继续。',
    );
    expect(speech('<https://example.org>\n\nwww.example.org'), isEmpty);
    expect(
      speech(
        'See the rules https://example.org.\nDraw a\ncard.',
        language: AppLanguage.en,
      ),
      'See the rules. Draw a card.',
    );
    expect(speech('`<A>` 及 `x_y`。'), '<A> 及 x_y。');
  });

  test(
    'reads image descriptions and visible HTML, skips footnote metadata',
    () {
      expect(
        speech('''
![**起始**布局](board.png)

> <b>2</b> &amp; 3<br>结束[^rule]。

<div>额外 <i>1</i> 分</div>

[^rule]: 不读脚注
'''),
        '起始布局。2 & 3。结束。额外 1 分。',
      );
    },
  );

  test('does not speak deleted rules, scripts, or code blocks', () {
    expect(
      speech('''
~~过期~~

<script>skip()</script>

```dart
doNotRead();
```

    ignored

~~~
unfinished
'''),
      isEmpty,
    );
    expect(speech('   \n\n---\n'), isEmpty);
  });

  testWidgets('passes spoken text to TTS in the active app language', (
    tester,
  ) async {
    const channel = MethodChannel('flutter_tts');
    final messenger = tester.binding.defaultBinaryMessenger;
    final utterances = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isLanguageAvailable') return true;
      if (call.method == 'speak') {
        final args = call.arguments;
        utterances.add(args is Map ? args['text'] as String : args as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = TtsService();
    await service.initialize(AppLanguage.zhHans);
    await service.speak('1. 获得 **2** 分');
    await service.speak('~~已撤销~~');
    await service.setLanguage(AppLanguage.en);
    await service.speak('1. Draw **2** cards');
    expect(utterances, ['第1步，获得 2 分。', 'Step 1, Draw 2 cards.']);
  });
}
