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
  test(
    'same archived PDF has one row, unique page spans and original indices',
    () {
      final refs = [
        (index: 0, citation: rule(1)),
        (index: 2, citation: rule(1)),
        (index: 4, citation: rule(3, end: 4)),
        (index: 8, citation: rule(4)),
      ];
      final group = groupAssistantReferenceEntries(refs).single;
      expect(group.pageSpans, ['1', '3–4']);
      expect(group.pageLabel(AppCopy(AppLanguage.zhHans)), '第 1、3–4 页');
      expect(group.entries.map((e) => e.index), [0, 2, 4, 8]);
      expect(group.entryFor(4).citation, same(refs[2].citation));
      expect(group.containsIndex(2), isTrue);
      expect(group.containsIndex(9), isFalse);
    },
  );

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
    'reference sheet shows merged pages and opens the requested original citation',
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
      expect(find.text('英文规则书'), findsOneWidget);
      expect(find.text('第 1、3 页'), findsOneWidget);
      await tester.tap(find.text('打开原文'));
      await tester.pumpAndSettle();
      expect(opened, 7);
    },
  );
}
