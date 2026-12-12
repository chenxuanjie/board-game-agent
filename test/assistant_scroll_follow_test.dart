import 'dart:collection';

import 'package:board_game_agent/app/state/app_controller.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_motion.dart';
import 'package:board_game_agent/ui/shared/assistant/assistant_scroll_follow_controller.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    for (final font in {
      'Noto Sans SC': 'assets/fonts/NotoSansSC-Variable.ttf',
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  for (final desktop in [false, true]) {
    testWidgets(
      'reading anchor survives reflow and new content desktop=$desktop',
      (tester) async {
        final controller = _HistoryController()..openGlobalAssistant();
        addTearDown(controller.dispose);
        for (var i = 0; i < controller._history.length; i++) {
          final message = controller._history[i];
          controller._history[i] = message.copyWith(
            text: message.text.replaceAll('\n', '') * 2,
          );
        }
        await _mount(tester, desktop: desktop, existing: controller);
        await _wheel(tester, desktop, -2800);
        final reading = controller.assistantSession.current.reading!;
        expect(reading.messageId, isNotNull);
        controller.appendDelta();
        await _frames(tester);
        await _mount(tester, desktop: !desktop, existing: controller);
        final bubble = find.byWidgetPredicate(
          (widget) =>
              widget is MessageBubble && widget.message.id == reading.messageId,
        );
        expect(bubble, findsOneWidget);
        final viewport = tester.getRect(_messageList(!desktop));
        void expectAnchor(Rect viewport) {
          final box = tester.getRect(bubble);
          expect(box.overlaps(viewport), isTrue);
          expect(
            box.top + box.height * reading.fraction,
            closeTo(viewport.top + viewport.height / 3, 36),
          );
        }

        expectAnchor(viewport);
        expect(
          controller.assistantSession.current.reading!.hasNewContent,
          isTrue,
        );
        // Continue resizing after the breakpoint without replacing the layout.
        await tester.binding.setSurfaceSize(
          desktop ? const Size(650, 844) : const Size(1040, 800),
        );
        await tester.pumpAndSettle();
        expect(bubble, findsOneWidget);
        expectAnchor(tester.getRect(_messageList(!desktop)));
        final position = _position(tester, !desktop);
        final before = position.pixels;
        expect(position.extentAfter, greaterThan(100));
        controller.appendDelta();
        await _frames(tester);
        expect(position.pixels, closeTo(before, 1));
        await _wheel(tester, !desktop, position.extentAfter + 100);
        expect(controller.assistantSession.current.reading, isNull);
        await _mount(tester, desktop: desktop, existing: controller);
        expect(_position(tester, desktop).extentAfter, closeTo(0, 1));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    for (final streaming in [false, true]) {
      testWidgets(
        'slow drag keeps control through layout and deltas desktop=$desktop streaming=$streaming',
        (tester) async {
          final controller = await _mount(tester, desktop: desktop);
          final list = _messageList(desktop);
          controller.setSending(streaming);
          await _frames(tester);
          ScrollPosition position() => _position(tester, desktop);
          expect(position().extentAfter, closeTo(0, 1));
          final rect = tester.getRect(list);
          final drag = await tester.startGesture(
            Offset(rect.right - 25, rect.center.dy),
          );
          for (var step = 0; step < 8; step++) {
            await drag.moveBy(const Offset(0, 20));
            if (streaming) controller.appendDelta();
            await tester.pump(const Duration(milliseconds: 40));
            expect(
              position().extentAfter,
              greaterThanOrEqualTo(19 * (step + 1)),
            );
            expect(position().isScrollingNotifier.value, isTrue);
          }
          await drag.up();
          await _frames(tester);
          expect(position().extentAfter, greaterThan(140));
          controller.setSending(false);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'wheel pauses follow and unread only tracks content desktop=$desktop',
      (tester) async {
        final controller = await _mount(tester, desktop: desktop);
        controller.setSending(true);
        await _frames(tester);
        ScrollPosition position() => _position(tester, desktop);
        await _wheel(tester, desktop, -40);
        expect(position().extentAfter, greaterThanOrEqualTo(39));
        final offset = position().pixels;
        controller.unrelatedChange();
        await _frames(tester);
        final button = find.byKey(const ValueKey('assistant-scroll-to-bottom'));
        expect(
          tester.widget<IconButton>(button).tooltip,
          controller.copy.desktopJumpToBottom,
        );
        for (var chunk = 0; chunk < 5; chunk++) {
          controller.appendDelta();
          await tester.pump(const Duration(milliseconds: 40));
          expect(position().pixels, closeTo(offset, 1));
        }
        expect(
          tester.widget<IconButton>(button).tooltip,
          contains(controller.copy.aiNewMessages),
        );
        await tester.tap(button);
        await _frames(tester);
        expect(position().extentAfter, closeTo(0, 1));
        controller.appendDelta();
        await _frames(tester);
        expect(position().extentAfter, closeTo(0, 1));

        await _wheel(tester, desktop, -140);
        controller.appendDelta();
        await _frames(tester);
        expect(position().extentAfter, greaterThan(100));
        await _wheel(tester, desktop, position().extentAfter + 20);
        controller.appendDelta();
        await _frames(tester);
        expect(position().extentAfter, closeTo(0, 1));
        expect(
          tester.widget<IconButton>(button).tooltip,
          controller.copy.desktopJumpToBottom,
        );
        controller.setSending(false);
        await tester.pumpAndSettle();
      },
    );

    testWidgets('queued scroll loses to user intent desktop=$desktop', (
      tester,
    ) async {
      final controller = await _mount(tester, desktop: desktop);
      ScrollPosition position() => _position(tester, desktop);
      controller.appendDelta();
      // The delta has queued a frame, but the user takes control first.
      await _wheel(tester, desktop, -40);
      expect(position().extentAfter, greaterThanOrEqualTo(39));
      await tester.pumpAndSettle();
      expect(position().extentAfter, greaterThanOrEqualTo(39));
    });
  }

  for (final wheel in [false, true]) {
    testWidgets('user interrupts return animation wheel=$wheel', (
      tester,
    ) async {
      final scroll = ScrollController();
      final follow = AssistantScrollFollowController(
        scrollController: scroll,
        animationDuration: () => const Duration(milliseconds: 200),
      );
      addTearDown(scroll.dispose);
      addTearDown(follow.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistantConversationTransition(
              identity: 'animation',
              compact: true,
              showWelcome: false,
              welcome: const SizedBox(),
              onScrollNotification: follow.handleScrollNotification,
              onMetricsNotification: follow.handleMetricsNotification,
              messages: ListView(
                controller: scroll,
                children: const [SizedBox(height: 2000)],
              ),
            ),
          ),
        ),
      );
      follow.restore(offset: 800);
      await tester.pumpAndSettle();
      follow.followLatest();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(scroll.offset, greaterThan(800));
      expect(scroll.position.extentAfter, greaterThan(20));
      final center = tester.getCenter(find.byType(ListView));
      TestGesture? drag;
      if (wheel) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -40),
          ),
        );
      } else {
        drag = await tester.startGesture(center);
        await drag.moveBy(const Offset(0, 40));
      }
      expect(follow.isFollowing, isFalse);
      final offset = scroll.offset;
      await tester.pump(const Duration(milliseconds: 240));
      expect(scroll.offset, closeTo(offset, 1));
      await drag?.up();
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, greaterThan(20));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'viewport changes, nested scrolling and bounce respect follow state',
    (tester) async {
      final scroll = ScrollController();
      final follow = AssistantScrollFollowController(
        scrollController: scroll,
        animationDuration: () => const Duration(milliseconds: 200),
      );
      addTearDown(scroll.dispose);
      addTearDown(follow.dispose);
      final height = ValueNotifier(400.0);
      addTearDown(height.dispose);
      final nestedKey = GlobalKey();
      final messages = <ChatMessage>[
        ChatMessage(
          id: 'tail',
          role: ChatRole.assistant,
          text: 'answer',
          timestamp: DateTime(2026),
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<double>(
              valueListenable: height,
              builder: (context, value, _) => SizedBox(
                height: value,
                child: AssistantConversationTransition(
                  identity: 'test',
                  compact: true,
                  showWelcome: false,
                  welcome: const SizedBox(),
                  onScrollNotification: follow.handleScrollNotification,
                  onMetricsNotification: follow.handleMetricsNotification,
                  messages: ListView(
                    controller: scroll,
                    children: [
                      const SizedBox(height: 1200),
                      SingleChildScrollView(
                        key: nestedKey,
                        scrollDirection: Axis.horizontal,
                        child: const SizedBox(
                          width: 1800,
                          height: 80,
                          child: Text('code'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      follow.restore();
      follow.updateContent(
        messages: messages,
        events: const [],
        isRunning: false,
      );
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, closeTo(0, 1));
      height.value = 300;
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, closeTo(0, 1));
      await tester.drag(find.byKey(nestedKey), const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(follow.isFollowing, isTrue);

      final context = tester.element(find.byKey(nestedKey));
      follow.handleScrollNotification(
        ScrollUpdateNotification(
          metrics: FixedScrollMetrics(
            minScrollExtent: 0,
            maxScrollExtent: 1000,
            pixels: 1010,
            viewportDimension: 300,
            axisDirection: AxisDirection.down,
            devicePixelRatio: 1,
          ),
          context: context,
          scrollDelta: -10,
        ),
      );
      expect(follow.isFollowing, isTrue);

      follow.pauseFollowing();
      scroll.jumpTo(scroll.position.maxScrollExtent - 200);
      await tester.pumpAndSettle();
      final offset = scroll.offset;
      height.value = 250;
      await tester.pumpAndSettle();
      expect(scroll.offset, offset);
      follow.followLatest();
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, closeTo(0, 1));

      follow.restore(offset: 500);
      await tester.pumpAndSettle();
      expect(scroll.offset, 500);
      expect(follow.isFollowing, isFalse);
      // A new prompt uses followLatest before its content arrives on either page.
      follow.followLatest(animated: false);
      messages.add(
        ChatMessage(
          id: 'question',
          role: ChatRole.user,
          text: 'next',
          timestamp: DateTime(2026),
        ),
      );
      follow.updateContent(
        messages: messages,
        events: const [],
        isRunning: true,
      );
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, closeTo(0, 1));
      expect(follow.isFollowing, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

Future<_HistoryController> _mount(
  WidgetTester tester, {
  required bool desktop,
  _HistoryController? existing,
}) async {
  final controller = existing ?? (_HistoryController()..openGlobalAssistant());
  if (existing == null) addTearDown(controller.dispose);
  await tester.binding.setSurfaceSize(
    desktop ? const Size(1280, 800) : const Size(390, 844),
  );
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.buildTheme(controller.palette),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: desktop
          ? Scaffold(body: DesktopAssistantPane(controller: controller))
          : AssistantChatScreen(controller: controller, useGlobalMode: true),
    ),
  );
  await tester.pumpAndSettle();
  if (existing == null) {
    expect(_position(tester, desktop).extentAfter, closeTo(0, 1));
  }
  return controller;
}

Finder _messageList(bool desktop) => desktop
    ? find.byKey(const ValueKey('assistant-message-list'))
    : find.byType(ListView).first;

ScrollPosition _position(WidgetTester tester, bool desktop) =>
    tester.widget<ListView>(_messageList(desktop)).controller!.position;

Future<void> _wheel(WidgetTester tester, bool desktop, double delta) async {
  await tester.sendEventToBinding(
    PointerScrollEvent(
      position: tester.getCenter(_messageList(desktop)),
      scrollDelta: Offset(0, delta),
    ),
  );
  await _frames(tester);
}

Future<void> _frames(WidgetTester tester) async {
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

class _HistoryController extends AppController {
  _HistoryController()
    : super(
        preferencesService: PreferencesService(),
        aiService: _UnusedAi(),
        gameManifestService: GameManifestService(),
        remoteAssetService: RemoteAssetService(),
        speechService: SpeechService(),
        ttsService: _SilentTts(),
      );
  bool _sending = false;
  final _history = <ChatMessage>[
    for (var i = 0; i < 60; i++)
      ChatMessage(
        id: 'history-$i',
        role: i.isEven ? ChatRole.user : ChatRole.assistant,
        text: '消息 $i\n${List.filled(i % 5 + 1, '用于验证阅读旧消息时的滚动。').join('\n')}',
        timestamp: DateTime(2026).add(Duration(seconds: i)),
      ),
  ];
  @override
  UnmodifiableListView<ChatMessage> messagesForContext({
    required bool useGlobalMode,
  }) => UnmodifiableListView(_history);
  @override
  bool isSendingForContext({required bool useGlobalMode}) => _sending;
  void setSending(bool value) {
    _sending = value;
    notifyListeners();
  }

  void unrelatedChange() => notifyListeners();
  void appendDelta() {
    _history[_history.length - 1] = _history.last.copyWith(
      text: '${_history.last.text}追加内容',
    );
    assistantContentChanges.notifyListeners();
  }
}

class _UnusedAi extends Fake implements AiService {}

class _SilentTts extends TtsService {
  @override
  Future<void> stop() async {}
}
