import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/evidence_chunk.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/core/localization/app_copy.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
}
