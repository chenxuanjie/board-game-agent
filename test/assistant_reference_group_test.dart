import 'package:flutter/rendering.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_workspace.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_reference.dart';
import 'package:board_game_agent/ui/shared/assistant/citation_reference_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

RuleCitation rule(
  int page, {
  int? end,
  String document = '忍者之夜英文规则',
  String ruleset = 'en-1e1p',
  String? resource,
}) => RuleCitation(
  sourceType: 'rulebook',
  sourceId: 'rules-en',
  resourceId: resource,
  title: '第 $page 条证据',
  section: '$document > 第 $page 条证据',
  rulesetId: ruleset,
  sourceLanguage: 'en',
  page: page,
  pageEnd: end,
  evidenceId: 'E$page',
);

void main() {
  test('Chinese rule headings hide only the trailing English chapter', () {
    final copy = AppCopy(AppLanguage.zhHans);
    final citation = rule(1);
    String label(String value) => ruleHeading(citation, value, copy);
    const original = '放牌：投资区或市场区 (6. Set down a card)';
    expect(label(original), '放牌：投资区或市场区');
    expect(label('拿牌：摸牌库付税与拿市场限制（5. Take a card）'), '拿牌：摸牌库付税与拿市场限制');
    expect(label('计分规则（双人局） (Scoring)'), '计分规则（双人局）');
    for (final value in [
      '计分规则（双人局）',
      '计分（FAQ）',
      '6. Set down a card',
      '规则（2-4人）',
      'Take a card (Draw)',
    ]) {
      expect(label(value), value);
    }
    expect(ruleHeading(citation, original, AppCopy(AppLanguage.en)), original);
    expect(
      keepCitationPageTogether('说明书 · 第 123 页'),
      '说明书 · 第\u00a0123\u00a0页',
    );
  });
  test(
    'source imprint and chapter use separate rows and original language',
    () {
      final copy = AppCopy(AppLanguage.zhHans);
      const c = RuleCitation(
        sourceType: 'rulebook',
        sourceId: 'scout',
        sourceAuthority: 'official',
        edition: 'Oink Games 英文说明书 ver.1.1（2220820222）',
        sourceLanguage: 'en',
        language: 'zh',
        page: 2,
        section: 'SCOUT 基础版：中文规则整理稿 > 挖角：取哪张、如何插牌',
      );
      final group = AssistantReferenceGroup([(index: 0, citation: c)]);
      expect(group.title(copy), '挖角：取哪张、如何插牌');
      expect(shortSourceTitle(c, copy), '官方原件 · Oink Games 说明书（英文）');
      expect(
        shortSourceTitle(
          const RuleCitation(
            sourceType: 'rulebook',
            sourceId: 'duel',
            sourceAuthority: 'official',
            edition: 'Repos Production 英文基础版（2015，官方现行 PDF）',
            sourceLanguage: 'en',
          ),
          copy,
        ),
        '官方原件 · Repos Production 说明书（英文）',
      );
    },
  );
  test(
    'same highlight merges different extracts, separate positions stay separate',
    () {
      RuleCitation at(double y, String quote) => RuleCitation(
        sourceType: 'rulebook',
        sourceId: 'book',
        resourceId: 'pdf',
        page: 2,
        quote: quote,
        rects: [PdfHighlightRect(page: 2, x0: .1, y0: y, x1: .7, y1: y + .1)],
      );
      final entries = [
        (index: 0, citation: at(.2, '挖角')),
        (index: 1, citation: at(.2, '挖角后插牌')),
        (index: 2, citation: at(.6, '挖角')),
      ];
      expect(referencePassages(entries).length, 2);
      expect(
        referencePassages(
          entries,
          selected: 1,
        ).single.entryFor(1).citation.quote,
        '挖角后插牌',
      );
    },
  );

  test(
    'source titles preserve official attribution and distinguish summaries',
    () {
      final copy = AppCopy(AppLanguage.zhHans);
      String? label(String title, {String? authority}) => shortSourceTitle(
        RuleCitation(
          sourceId: 'scout',
          sourceType: 'rulebook',
          title: title,
          sourceAuthority: authority,
        ),
        copy,
      );
      expect(
        label('Oink Games 英文说明书 ver.1.1', authority: 'official'),
        '官方原件 · Oink Games 说明书（英文）',
      );
      expect(label('官方中文规则说明书'), '官方原件 · 说明书（中文）');
      expect(label('SCOUT 基础版：中文规则整理稿'), '中文规则整理稿');
      expect(label('东方扩展英文说明书', authority: 'official'), '官方东方扩展');
      expect(label('官方常见问题'), '官方 FAQ');
      expect(label('非官方英文说明书'), '英文规则书');
    },
  );
  test(
    'published page merges repeated passages without losing tap indices',
    () {
      RuleCitation source(String id, String quote) => RuleCitation(
        sourceType: 'rulebook',
        sourceId: 'scout',
        publicationRevision: 17,
        page: 2,
        evidenceId: id,
        quote: quote,
      );
      final group = groupAssistantReferenceEntries([
        (index: 0, citation: source('a', '如何 插牌')),
        (index: 3, citation: source('b', '如何  插牌')),
        (index: 4, citation: source('c', '不同内容')),
      ]).single;
      expect(group.passages.length, 2);
      expect(group.passages.first.entryFor(3).index, 3);
    },
  );
  testWidgets('long passage scrolls directly to the first highlighted line', (
    tester,
  ) async {
    final text = "${'前文\n' * 80}如何 插牌${'\n后文' * 30}";
    final range = citationHighlight(
      text,
      const RuleCitation(
        sourceType: 'rulebook',
        sourceId: 'scout',
        quote: '如何  插牌',
      ),
    )!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertDialog(
            scrollable: true,
            content: CitationHighlightText(text, range),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scroll.position.pixels, greaterThan(0));
    final paragraph = tester.renderObject<RenderParagraph>(
      find
          .descendant(
            of: find.byType(CitationHighlightText),
            matching: find.byType(RichText),
          )
          .first,
    );
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: range.start, extentOffset: range.end),
        )
        .first;
    expect(
      tester
          .getRect(find.byType(Scrollable).first)
          .contains(paragraph.localToGlobal(box.toRect().center)),
      isTrue,
    );
  });

  test('same archived PDF has one row per page and original indices', () {
    final refs = [
      (index: 0, citation: rule(1)),
      (index: 2, citation: rule(1)),
      (index: 4, citation: rule(3, end: 4)),
      (index: 8, citation: rule(4)),
    ];
    final groups = groupAssistantReferenceEntries(refs);
    expect(groups.map((g) => g.pageLabel(AppCopy(AppLanguage.zhHans))), [
      '第 1 页',
      '第 3 页',
      '第 4 页',
    ]);
    final group = groups.first;
    expect(group.entries.map((e) => e.index), [0, 2]);
    expect(groups[1].entryFor(4).citation, same(refs[2].citation));
    expect(group.containsIndex(2), isTrue);
    expect(group.containsIndex(9), isFalse);
  });

  test('separates games, editions and distinct FAQ items with shared PDFs', () {
    RuleCitation faq(String id) => RuleCitation(
      sourceType: 'faq',
      sourceId: 'faq-en',
      resourceId: 'cabo:derived:faq',
      documentType: 'faq',
      faqItemId: id,
      fileSha256: 'same',
      publicationRevision: 13,
      page: 1,
    );
    final groups = groupAssistantReferenceEntries([
      (index: 0, citation: rule(1)),
      (index: 1, citation: rule(1, document: '另一款桌游英文规则')),
      (index: 2, citation: rule(1, ruleset: 'en-2e')),
      (index: 3, citation: faq('one')),
      (index: 4, citation: faq('two')),
    ]);
    expect(groups.map((g) => g.entries.length), [1, 1, 1, 1, 1]);
  });

  testWidgets(
    'reference sheet focuses the requested passage and opens its original citation',
    (tester) async {
      final refs = [
        (index: 1, citation: rule(1, resource: 'ninja:source:rules-en')),
        (index: 7, citation: rule(3, resource: 'ninja:source:rules-en')),
      ];
      int? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCitationReferencesSheet(
                  context,
                  references: refs,
                  palette: PaletteRegistry.warmwoodStudy,
                  copy: AppCopy(AppLanguage.zhHans),
                  resolveTitle: (c) => c.title!,
                  onOpenReference: (i) => opened = i,
                  initialIndex: 7,
                ),
                child: const Text('Sources'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Sources'));
      await tester.pumpAndSettle();
      expect(find.byType(CitationReferenceCard), findsOneWidget);
      expect(find.textContaining('第\u00a03\u00a0页'), findsOneWidget);
      await tester.tap(find.text('打开原文').last);
      await tester.pumpAndSettle();
      expect(opened, 7);
    },
  );
}
