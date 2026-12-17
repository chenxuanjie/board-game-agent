import 'dart:convert';

import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/ui/shared/documents/markdown_document_screen.dart';
import 'package:board_game_agent/ui/shared/documents/markdown_reader_formatter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formats web_page evidence blocks into clickable links and strips metadata', () {
    const raw = '''
# 未标印次的官方 FAQ

## 受攻击后拆除只结算一个回合 <!-- id: faq.defuse-attack -->

**问**：被攻击后需要连走 2 回合，第一回合拆除只结束 1 回合吗？

**答**：是的，只结束当前这 1 个回合。

```evidence
- {"kind":"web_page","source_id":"faq-defuse-attack","permalink":"https://exploding-kittens.gorgias.help/en-US/defuse-cardattack-turns-9456353","title":"Defuse Card/Attack turns","retrieved_at":"2026-12-15","authority":"official","quote":"The Defuse card would only end 1 turn"}
```
''';

    final zh = formatRuleMarkdownForReader(raw, isChinese: true);
    expect(zh, contains('## 受攻击后拆除只结算一个回合'));
    expect(zh, isNot(contains('<!-- id:')));
    expect(zh, isNot(contains('"source_id"')));
    expect(zh, isNot(contains('The Defuse card would only end 1 turn')));
    expect(
      zh,
      contains(
        '> 参考来源：[Defuse Card/Attack turns](https://exploding-kittens.gorgias.help/en-US/defuse-cardattack-turns-9456353)（官方）',
      ),
    );

    final en = formatRuleMarkdownForReader(raw, isChinese: false);
    expect(
      en,
      contains(
        '> Source: [Defuse Card/Attack turns](https://exploding-kittens.gorgias.help/en-US/defuse-cardattack-turns-9456353) (Official)',
      ),
    );
  });

  test('formats pdf evidence and callouts while leaving normal code blocks untouched', () {
    const raw = '''
# 规则对比 <!-- p.2 -->

> [!DIFF id=attack.diff rulesets=en-2025,zh-hant-2019] 反打攻击回合数
说明正文。

```evidence
- {"kind":"pdf","source_id":"en-2025","page_start":2,"ruleset_id":"en-2025","authority":"official","rects":[{"page":2,"x0":0.1,"y0":0.1,"x1":0.9,"y1":0.2}]}
```

```json
{"keep_normal_code_block": true}
```
''';

    final out = formatRuleMarkdownForReader(raw, isChinese: true);
    expect(out, contains('# 规则对比'));
    expect(out, isNot(contains('<!-- p.2 -->')));
    expect(out, contains('> **印次差异**：反打攻击回合数'));
    expect(out, contains('> 参考来源：规则原件 en-2025 · 第 2 页（官方）'));
    expect(out, isNot(contains('"rects"')));
    expect(out, contains('{"keep_normal_code_block": true}'));
  });

  testWidgets('MarkdownDocumentScreen renders Q&A FAQ without raw evidence JSON', (
    tester,
  ) async {
    const faq = '''
# 未标印次的官方 FAQ

## 拆除后不再抽牌 <!-- id: faq.defuse-draw -->

**问**：打出拆除牌后，本回合还需要再抽一张牌吗？

**答**：不需要。

```evidence
- {"kind":"web_page","source_id":"faq-defuse-draw","permalink":"https://exploding-kittens.gorgias.help/en-US/draw-after-defuse-9456371","title":"Draw after defuse?","retrieved_at":"2026-12-15","authority":"official","quote":"your turn ends"}
```
''';

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(PaletteRegistry.spatialCinema),
          home: MarkdownDocumentScreen(
            remotePath: 'rules/faq_unknown.md',
            title: '常见问题',
            verifiedBytes: utf8.encode(faq),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('打出拆除牌后'), findsOneWidget);
    expect(find.textContaining('Draw after defuse?'), findsOneWidget);
    expect(find.textContaining('source_id'), findsNothing);
    expect(find.textContaining('faq.defuse-draw'), findsNothing);
  });
}
