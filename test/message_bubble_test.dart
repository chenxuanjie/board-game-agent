import 'package:board_game_agent/ui/shared/assistant/assistant_reference.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/evidence_chunk.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:board_game_agent/ui/shared/assistant/rule_source_location.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('classifies content independently of provenance links', () {
    RuleCitation sample(String type, {String? authority, String? expansion}) =>
        RuleCitation(
          sourceId: 'id',
          sourceType: type,
          sourceAuthority: authority,
          expansionId: expansion,
          permalink: 'https://example.com',
        );
    expect(CitationKind.resolve(sample('rulebook')), CitationKind.book);
    expect(
      CitationKind.resolve(sample('rulebook', expansion: 'x')),
      CitationKind.expansion,
    );
    expect(
      CitationKind.resolve(sample('community', authority: 'designer_ruling')),
      CitationKind.ruling,
    );
    expect(CitationKind.resolve(sample('community')), CitationKind.community);
    expect(CitationKind.resolve(sample('web_search')), CitationKind.web);
    expect(
      CitationKind.resolve(
        sample('faq', authority: 'designer_ruling', expansion: 'x'),
      ),
      CitationKind.faq,
    );
  });
  testWidgets('structured FAQ with permalink keeps local arrow', (
    tester,
  ) async {
    final taps = <int>[];
    const citations = [
      RuleCitation(
        sourceId: 'id',
        sourceType: 'faq',
        documentType: 'faq',
        faqItemId: 'q',
        resourceId: 'r',
        fileSha256: 'sha',
        publicationRevision: 1,
        permalink: 'https://example.com',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 320,
              child: MessageBubble(
                message: ChatMessage(
                  id: 'scout',
                  role: ChatRole.assistant,
                  text: '回答',
                  timestamp: DateTime(2026),
                  source: AnswerSource.rulebook,
                  citations: citations,
                ),
                palette: PaletteRegistry.warmwoodStudy,
                copy: AppCopy(AppLanguage.zhHans),
                onSpeak: () {},
                onReferenceTap: taps.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.help_rounded), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsWidgets);
    expect(find.byIcon(Icons.open_in_new_rounded), findsNothing);
    await tester.tap(find.byIcon(Icons.help_rounded));
    expect(taps, [0]);
  });
  testWidgets(
    'completed answer reveals actions and references without moving the text',
    (tester) async {
      final message = ValueNotifier(
        ChatMessage(
          id: 'completion',
          role: ChatRole.assistant,
          text: '答案正文',
          timestamp: DateTime(2026),
          state: ChatMessageState.streaming,
        ),
      );
      addTearDown(message.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ValueListenableBuilder(
                valueListenable: message,
                builder: (context, value, _) => MessageBubble(
                  message: value,
                  palette: PaletteRegistry.spatialCinema,
                  copy: AppCopy(AppLanguage.zhHans),
                  onSpeak: () {},
                  onCopy: () {},
                  copyTooltip: '复制回答',
                ),
              ),
            ),
          ),
        ),
      );
      final details = find.byKey(
        const ValueKey('assistant-actions-completion'),
      );
      expect(tester.getSize(details).height, 0);
      final textTop = tester.getTopLeft(find.text('答案正文')).dy;
      message.value = message.value.copyWith(
        state: ChatMessageState.complete,
        source: AnswerSource.generalAdvice,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final during = tester.getSize(details).height;
      expect(during, greaterThan(0));
      expect(tester.getTopLeft(find.text('答案正文')).dy, textTop);
      await tester.pumpAndSettle();
      expect(tester.getSize(details).height, greaterThan(during));
      expect(find.byTooltip('复制回答'), findsOneWidget);
      expect(
        find.text(AppCopy(AppLanguage.zhHans).answerSourceGeneral),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unavailable speech is hidden while copy remains usable', (
    tester,
  ) async {
    var copied = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: ChatMessage(
              id: 'available-copy',
              role: ChatRole.assistant,
              text: '完整回答',
              timestamp: DateTime(2026, 10, 2),
            ),
            palette: PaletteRegistry.spatialCinema,
            copy: AppCopy(AppLanguage.zhHans),
            onSpeak: null,
            onCopy: () => copied = true,
            showAssistantActionLabels: true,
            copyTooltip: '复制回答',
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
    await tester.tap(find.text('复制回答'));
    expect(copied, isTrue);
  });
  testWidgets('assistant bubble renders source, evidence and retry action', (
    WidgetTester tester,
  ) async {
    bool retried = false;
    final ChatMessage message = ChatMessage(
      id: 'failed',
      role: ChatRole.assistant,
      text: '这次回答失败了，请稍后再试。',
      timestamp: DateTime(2026, 8, 18, 12, 30),
      source: AnswerSource.insufficient,
      evidence: <EvidenceChunk>[
        const EvidenceChunk(
          sourcePath: 'assets/games/cabo/docs/local/knowledge/faq_cn.md',
          content: '',
        ),
      ],
      state: ChatMessageState.failed,
      canRetry: true,
      retryPrompt: '这个规则怎么处理？',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MessageBubble(
            message: message,
            palette: PaletteRegistry.spatialCinema,
            copy: AppCopy(AppLanguage.zhHans),
            onSpeak: () {},
            onRetry: () => retried = true,
            retryTooltip: '重试',
          ),
        ),
      ),
    );

    expect(find.text('信息不足'), findsOneWidget);
    expect(find.text('常见问题 FAQ'), findsOneWidget);
    expect(find.text('faq_cn.md'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    expect(retried, isTrue);
  });

  testWidgets('streaming bubble exposes an observable progress state', (
    WidgetTester tester,
  ) async {
    final ChatMessage message = ChatMessage(
      id: 'streaming',
      role: ChatRole.assistant,
      text: '',
      timestamp: DateTime(2026, 8, 18),
      state: ChatMessageState.streaming,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MessageBubble(
            message: message,
            palette: PaletteRegistry.spatialCinema,
            copy: AppCopy(AppLanguage.zhHans),
            onSpeak: () {},
          ),
        ),
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('正在回答…'), findsOneWidget);
  });

  testWidgets(
    'assistant actions and references render outside the answer bubble',
    (WidgetTester tester) async {
      bool copied = false;
      final ChatMessage message = ChatMessage(
        id: 'complete',
        role: ChatRole.assistant,
        text: '答案正文',
        timestamp: DateTime(2026, 8, 18, 12, 30),
        source: AnswerSource.rulebook,
        citations: <RuleCitation>[
          const RuleCitation(
            sourceType: 'file',
            sourceId: 'rulebook',
            path: 'assets/rulebook.md',
            page: 3,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: MessageBubble(
              message: message,
              palette: PaletteRegistry.spatialCinema,
              copy: AppCopy(AppLanguage.zhHans),
              onSpeak: () {},
              onCopy: () => copied = true,
              copyTooltip: '复制回答',
            ),
          ),
        ),
      );

      expect(find.byTooltip('复制回答'), findsOneWidget);
      expect(find.text('规则库'), findsOneWidget);
      expect(find.text('第 3 页'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byTooltip('复制回答')).dy,
        greaterThan(tester.getBottomLeft(find.text('答案正文')).dy),
      );
      expect(
        tester.getTopLeft(find.text('规则库')).dy,
        greaterThan(tester.getBottomLeft(find.text('答案正文')).dy),
      );

      await tester.tap(find.byTooltip('复制回答'));
      expect(copied, isTrue);
    },
  );

  testWidgets('chat bubble keeps time hidden until the parent reveals it', (
    WidgetTester tester,
  ) async {
    bool tapped = false;
    final ChatMessage message = ChatMessage(
      id: 'user-time',
      role: ChatRole.user,
      text: '你好',
      timestamp: DateTime(2026, 8, 18, 12, 30),
    );

    Widget buildBubble({required bool showTimestamp}) {
      return MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MessageBubble(
            message: message,
            palette: PaletteRegistry.spatialCinema,
            copy: AppCopy(AppLanguage.zhHans),
            onSpeak: () {},
            showTimestamp: showTimestamp,
            onTap: () => tapped = true,
          ),
        ),
      );
    }

    await tester.pumpWidget(buildBubble(showTimestamp: false));
    expect(find.text('12:30'), findsNothing);

    await tester.tap(find.text('你好'));
    expect(tapped, isTrue);

    await tester.pumpWidget(buildBubble(showTimestamp: true));
    expect(find.text('12:30'), findsNothing);
    await tester.pump(const Duration(milliseconds: 80));
    final fade = find
        .ancestor(of: find.text('12:30'), matching: find.byType(Opacity))
        .first;
    expect(tester.widget<Opacity>(fade).opacity, inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.widget<Opacity>(fade).opacity, 1);
    expect(find.text('12:30'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('12:30')).dy,
      greaterThan(tester.getBottomLeft(find.text('你好')).dy),
    );
  });

  testWidgets(
    'inline source pill aligns flush right and long narrow user bubble caps at 82% width',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final ChatMessage assistantMsg = ChatMessage(
        id: 'flush-right',
        role: ChatRole.assistant,
        text: '简短回答',
        timestamp: DateTime(2026, 8, 18, 12, 30),
        source: AnswerSource.generalAdvice,
      );
      final ChatMessage longUserMsg = ChatMessage(
        id: 'long-user',
        role: ChatRole.user,
        text: '这是一条很长的窄屏用户消息，用来验证右侧聊天气泡在多行情况下不会撑满整屏宽度，而是保留左侧呼吸留白。' * 3,
        timestamp: DateTime(2026, 8, 18, 12, 31),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  MessageBubble(
                    message: assistantMsg,
                    palette: PaletteRegistry.warmwoodStudy,
                    copy: AppCopy(AppLanguage.zhHans),
                    showAssistantAvatar: false,
                    onSpeak: () {},
                    onCopy: () {},
                    copyTooltip: '复制回答',
                  ),
                  MessageBubble(
                    key: const ValueKey('long-user-bubble'),
                    message: longUserMsg,
                    palette: PaletteRegistry.warmwoodStudy,
                    copy: AppCopy(AppLanguage.zhHans),
                    onSpeak: null,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const double contentRight = 390 - 18;
      final Rect sourceRect = tester.getRect(find.text('智能补充'));
      expect(contentRight - sourceRect.right, lessThanOrEqualTo(14));

      final Rect userTextRect = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('long-user-bubble')),
          matching: find.byType(Ink),
        ),
      );
      expect(userTextRect.width, lessThanOrEqualTo((390 - 36) * 0.82 + 1));
      expect(userTextRect.right, closeTo(contentRight, 1));
    },
  );

  testWidgets(
    'sanitizes legacy assistant citation markers on display while keeping user brackets verbatim and bolding CJK',
    (WidgetTester tester) async {
      final ChatMessage legacyAssistant = ChatMessage(
        id: 'legacy-cite',
        role: ChatRole.assistant,
        text:
            '的**攻击牌（Attack）**基本效果\uE200cite\uE202E9a1b2c3d4e01\uE201，以及**两个正常回合。**通常生效 [[E01]]。',
        timestamp: DateTime(2026, 12, 16, 12, 0),
        source: AnswerSource.rulebook,
      );
      final ChatMessage userMsg = ChatMessage(
        id: 'user-brackets',
        role: ChatRole.user,
        text: '请问 [E01] 和 [攻击牌] 是什么？',
        timestamp: DateTime(2026, 12, 16, 11, 59),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  MessageBubble(
                    message: userMsg,
                    palette: PaletteRegistry.spatialCinema,
                    copy: AppCopy(AppLanguage.zhHans),
                    onSpeak: null,
                  ),
                  MessageBubble(
                    message: legacyAssistant,
                    palette: PaletteRegistry.spatialCinema,
                    copy: AppCopy(AppLanguage.zhHans),
                    onSpeak: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // User message retains [E01] verbatim.
      expect(find.text('请问 [E01] 和 [攻击牌] 是什么？'), findsOneWidget);

      // Assistant message strips internal markers and renders CJK bold.
      final List<TextSpan> assistantSpans = <TextSpan>[];
      void collect(InlineSpan span, TextStyle? inherited) {
        if (span is TextSpan) {
          final TextStyle? merged = inherited?.merge(span.style) ?? span.style;
          if (span.text != null && span.text!.isNotEmpty) {
            assistantSpans.add(TextSpan(text: span.text, style: merged));
          }
          for (final InlineSpan child
              in span.children ?? const <InlineSpan>[]) {
            collect(child, merged);
          }
        }
      }

      for (final Text textWidget in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(SelectionArea),
          matching: find.byType(Text),
        ),
      )) {
        if (textWidget.textSpan != null) {
          collect(textWidget.textSpan!, textWidget.style);
        } else if (textWidget.data != null) {
          collect(TextSpan(text: textWidget.data), textWidget.style);
        }
      }
      final String combined = assistantSpans.map((s) => s.text).join();
      expect(combined, contains('的攻击牌（Attack）基本效果，以及两个正常回合。通常生效。'));
      expect(combined, isNot(contains('\uE200')));
      expect(combined, isNot(contains('E9a1b2c3d4e01')));
      expect(combined, isNot(contains('E01')));
      expect(
        assistantSpans.any(
          (s) =>
              s.text == '攻击牌（Attack）' &&
              (s.style?.fontWeight?.value ?? 400) >= FontWeight.w600.value,
        ),
        isTrue,
      );
      expect(
        assistantSpans.any(
          (s) =>
              s.text == '两个正常回合。' &&
              (s.style?.fontWeight?.value ?? 400) >= FontWeight.w600.value,
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'compact source cards keep the publisher and expand without renumbering',
    (tester) async {
      final taps = <int>[];
      final citations = [
        for (final i in [1, 1, 2, 3, 4, 5])
          RuleCitation(
            sourceType: 'rulebook',
            sourceId: 'scout',
            resourceId: 'scout-pdf',
            sourceAuthority: 'official',
            sourceLanguage: 'en',
            edition: 'Oink Games 英文说明书 ver.1.1（2220820222）',
            section: 'SCOUT 基础版：中文规则整理稿 > 规则 $i (6. Set down a card)',
            quote: '段落 $i',
            page: 2,
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 320,
                child: MessageBubble(
                  message: ChatMessage(
                    id: 'scout',
                    role: ChatRole.assistant,
                    text: '回答',
                    timestamp: DateTime(2026),
                    source: AnswerSource.rulebook,
                    citations: citations,
                  ),
                  palette: PaletteRegistry.warmwoodStudy,
                  copy: AppCopy(AppLanguage.zhHans),
                  onSpeak: () {},
                  onReferenceTap: taps.add,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('规则 1'), findsOneWidget);
      const detail = '官方原件 · Oink Games 说明书（英文） · 第\u00a02\u00a0页';
      expect(find.text(detail), findsNWidgets(3));
      expect(find.textContaining('Set down a card'), findsNothing);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.text(detail).first,
      );
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: detail.indexOf('第'),
          extentOffset: detail.length,
        ),
      );
      expect(boxes, isNotEmpty);
      expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      expect(find.text('规则 5'), findsNothing);
      await tester.tap(find.text('查看其余 2 条引用'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('规则 5'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('规则 5'));
      expect(taps, [5]);
      await tester.ensureVisible(find.text('收起引用'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收起引用'));
      await tester.pumpAndSettle();
      expect(find.text('规则 5'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'citation cards separate distinct passages on one PDF page but preserve other sources and 未标印次',
    (WidgetTester tester) async {
      final List<int> tappedIndices = <int>[];
      final List<RuleCitation> citations = <RuleCitation>[
        const RuleCitation(
          sourceType: 'rulebook',
          sourceId: 'ek-en-2023',
          resourceId: 'res-1',
          publicationRevision: 2,
          fileSha256: 'abc123',
          title: 'Exploding Kittens 英文官方规则书',
          sourceAuthority: 'official',
          contentOrigin: 'local_translation',
          editionScope: 'verified',
          edition: '2019 英文原版（EK-2023-24-r4）',
          page: 2,
          section: '2019 英文原版（EK-2023-24-r4） / 行动牌 / 攻击牌（Attack）',
        ),
        const RuleCitation(
          sourceType: 'rulebook',
          sourceId: 'ek-en-2023',
          resourceId: 'res-1',
          publicationRevision: 2,
          fileSha256: 'abc123',
          title: 'Exploding Kittens 英文官方规则书',
          sourceAuthority: 'official',
          contentOrigin: 'local_translation',
          editionScope: 'verified',
          edition: '2019 英文原版（EK-2023-24-r4）',
          page: 2,
          section: '2019 英文原版（EK-2023-24-r4） / 行动牌 / 跳过牌（Skip）',
        ),
        const RuleCitation(
          sourceType: 'community',
          sourceId: 'bgg-thread-1',
          title: 'BGG 攻击牌叠加讨论',
          sourceAuthority: 'community',
          editionScope: 'unknown',
          permalink: 'https://boardgamegeek.com/thread/12345#post-99',
          author: 'Designer',
          postedAt: '2025-05-01T10:00:00Z',
          section: 'BGG 攻击牌叠加讨论 / 叠加判定',
        ),
      ];

      final AppCopy copy = AppCopy(AppLanguage.zhHans);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MessageBubble(
                message: ChatMessage(
                  id: 'bug-13',
                  role: ChatRole.assistant,
                  text: '攻击牌会使下一位玩家连续进行两个回合。',
                  timestamp: DateTime(2026, 12, 16, 12, 0),
                  source: AnswerSource.rulebook,
                  citations: citations,
                ),
                palette: PaletteRegistry.spatialCinema,
                copy: copy,
                onSpeak: () {},
                onReferenceTap: tappedIndices.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('攻击牌'), findsOneWidget);
      expect(find.text('跳过牌'), findsOneWidget);
      expect(find.text('官方原件 · 说明书（英文） · 第\u00a02\u00a0页'), findsNWidgets(2));
      expect(find.text('BGG 社区讨论'), findsOneWidget);
      expect(citations[1].section, contains('跳过牌（Skip）'));
      // Unknown edition scope MUST keep 未标印次.
      expect(find.textContaining('未标印次'), findsOneWidget);
      // Compact card omits verbose print code when not colliding, and strips duplicate edition prefix.
      expect(find.textContaining('EK-2023-24-r4'), findsNothing);
      expect(find.textContaining('2019 英文原版'), findsNothing);

      // Detail view preserves full printing code.
      final String? detailLocation = formatRuleSourceLocation(
        citations[0],
        copy,
        title: citations[0].title,
        compact: false,
      );
      expect(detailLocation, contains('EK-2023-24-r4'));
      expect(detailLocation, contains('行动牌 / 攻击牌（Attack）'));
      // Section prefix edition was stripped rather than repeated twice.
      expect('EK-2023-24-r4'.allMatches(detailLocation!).length, 1);

      await tester.tap(find.text('攻击牌'));
      await tester.tap(find.text('跳过牌'));
      await tester.tap(find.text('BGG 社区讨论'));
      expect(tappedIndices, <int>[0, 1, 2]);

      // Colliding shortened editions automatically disambiguate print codes.
      final Set<int> disambiguate =
          disambiguatedCitationIndices(const <RuleCitation>[
            RuleCitation(
              sourceType: 'rulebook',
              sourceId: 'r1',
              rulesetId: '2019-r1',
              edition: '2019 英文原版（EK-2019-r1）',
            ),
            RuleCitation(
              sourceType: 'rulebook',
              sourceId: 'r2',
              rulesetId: '2019-r4',
              edition: '2019 英文原版（EK-2023-24-r4）',
            ),
          ]);
      expect(disambiguate, <int>{0, 1});
    },
  );
}
