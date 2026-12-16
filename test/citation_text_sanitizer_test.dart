import 'package:board_game_agent/features/assistant/services/citation_text_sanitizer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const String screenshotSample =
      '的**攻击牌（Attack）**基本效果如下\uE200cite\uE202E9a1b2c3d4e01\uE201：\n'
      '1. 立刻结束你的回合且不用抽牌 [[E9a1b2c3d4e01, E9a1b2c3d4e02]]。\n'
      '2. 下一位玩家需要连续进行**两个正常回合。**通常称为叠加回合 [E01] [E02]。\n'
      '3. 参考联网补充 \uE200cite\uE202turn0search0\uE202turn0search2\uE201 和 [W01]。';

  const String expectedClean =
      '的**攻击牌（Attack）**基本效果如下：\n'
      '1. 立刻结束你的回合且不用抽牌。\n'
      '2. 下一位玩家需要连续进行**两个正常回合。**通常称为叠加回合。\n'
      '3. 参考联网补充 和。';

  test('strips PUA cite, double-bracket, and strict single-bracket IDs', () {
    final String actual = sanitizeAssistantCitationText(screenshotSample);
    expect(actual, expectedClean);
    expect(actual, isNot(contains('\uE200')));
    expect(actual, isNot(contains('\uE201')));
    expect(actual, isNot(contains('\uE202')));
    expect(actual, isNot(contains('cite')));
    expect(actual, isNot(contains('E9a1b2c3d4e01')));
    expect(actual, isNot(contains('E01')));
    expect(actual, isNot(contains('W01')));
    expect(actual, isNot(contains('turn0search0')));
    // Idempotency.
    expect(sanitizeAssistantCitationText(actual), actual);
  });

  test('every single split position and char-by-char streaming match full text', () {
    final String fullExpected = sanitizeAssistantCitationText(screenshotSample);

    // Every 2-chunk split position across the entire string.
    for (int split = 0; split <= screenshotSample.length; split++) {
      final CitationTextSanitizerBuffer buffer = CitationTextSanitizerBuffer();
      final String first = buffer.add(screenshotSample.substring(0, split));
      final String second = buffer.add(screenshotSample.substring(split));
      final String tail = buffer.finish();
      final String combined = '$first$second$tail';
      expect(
        combined,
        fullExpected,
        reason: 'Mismatch at split index $split',
      );
      expect(first, isNot(contains('\uE200')));
      expect(first, isNot(contains('E9a1b2c3d4e01')));
      expect(second, isNot(contains('\uE200')));
      expect(second, isNot(contains('E9a1b2c3d4e01')));
    }

    // Character-by-character streaming.
    final CitationTextSanitizerBuffer charBuffer = CitationTextSanitizerBuffer();
    final StringBuffer streamed = StringBuffer();
    for (int i = 0; i < screenshotSample.length; i++) {
      final String piece = charBuffer.add(screenshotSample[i]);
      expect(piece, isNot(contains('\uE200')));
      expect(piece, isNot(contains('\uE201')));
      expect(piece, isNot(contains('\uE202')));
      streamed.write(piece);
    }
    streamed.write(charBuffer.finish());
    expect(streamed.toString(), fullExpected);
  });

  test(
    'preserves normal brackets, links, inline code, fenced code blocks, and non-cite PUA glyphs',
    () {
      const String input = '''
保留普通方括号：[注意]、[攻击牌]、[1]、[Example]、[E]、[E-book]、[End]。
保留 Markdown 链接：[E01](https://example.com) 与 [E01][ref]。
保留行内代码：`[E01]`、`[[E9a1b2c3d4e01]]` 和 `\uE200cite\uE202E01\uE201`。
保留非引用私用区图标：\uE001图标。
真实标记应删除 [E01] 但保留后续文字。

```markdown
[E01]
[[E9a1b2c3d4e01]]
\uE200cite\uE202turn0search0\uE201
```

[E01]: https://example.com
''';
      final String actual = sanitizeAssistantCitationText(input);
      expect(actual, contains('[注意]、[攻击牌]、[1]、[Example]、[E]、[E-book]、[End]'));
      expect(actual, contains('[E01](https://example.com)'));
      expect(actual, contains('[E01][ref]'));
      expect(actual, contains('`[E01]`'));
      expect(actual, contains('`[[E9a1b2c3d4e01]]`'));
      expect(actual, contains('`\uE200cite\uE202E01\uE201`'));
      expect(actual, contains('\uE001图标'));
      expect(actual, contains('真实标记应删除 但保留后续文字。'));
      expect(
        actual,
        contains('```markdown\n[E01]\n[[E9a1b2c3d4e01]]\n\uE200cite\uE202turn0search0\uE201\n```'),
      );
      expect(actual, contains('[E01]: https://example.com'));
      // Streaming char-by-char preserves every protected construct identically.
      final CitationTextSanitizerBuffer stream = CitationTextSanitizerBuffer();
      final StringBuffer out = StringBuffer();
      for (int i = 0; i < input.length; i++) {
        out.write(stream.add(input[i]));
      }
      out.write(stream.finish());
      expect(out.toString(), actual);
    },
  );

  test('strips truncated PUA cite tail at EOF without swallowing punctuation', () {
    const String truncated = '效果立即生效。\uE200cite\uE202E9a1b2c3d4e01';
    expect(sanitizeAssistantCitationText(truncated), '效果立即生效。');

    const String bareStart = '效果立即生效。\uE200ci';
    expect(sanitizeAssistantCitationText(bareStart), '效果立即生效。');
  });
}
