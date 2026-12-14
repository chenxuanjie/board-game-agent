import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/state/ai_run_provider.dart';
import 'package:board_game_agent/features/assistant/state/assistant_domain.dart';
import 'package:board_game_agent/features/assistant/state/streaming_reply_provider.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:board_game_agent/ui/shared/assistant/message_bubble.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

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
      'drag hides keyboard and a new conversation drops inertia desktop=$desktop',
      (tester) async {
        final controller = await _mount(tester, desktop: desktop);
        await tester.runAsync(controller.catalog.reloadGames);
        await tester.pump();
        final field = find.byKey(const ValueKey('assistant-draft'));
        await tester.tap(field);
        await tester.pump();
        final focus = tester.widget<TextField>(field).focusNode!;
        expect(focus.hasFocus, isTrue);
        final old = _position(tester, desktop);
        final key = tester.widget<ListView>(_messageList(desktop)).key;
        await tester.fling(_messageList(desktop), const Offset(0, 260), 1800);
        await tester.pump();
        expect(focus.hasFocus, isFalse);
        expect(old.isScrollingNotifier.value, isTrue);
        expect(
          controller.history.openGameAssistant(controller.games.first.id),
          isTrue,
        );
        controller.seed(global: false);
        await tester.pump();
        expect(tester.widget<ListView>(_messageList(desktop)).key, isNot(key));
        expect(_position(tester, desktop), isNot(same(old)));
        await _frames(tester);
        expect(_position(tester, desktop).extentAfter, lessThanOrEqualTo(1));
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'reading anchor survives reflow and new content desktop=$desktop',
      (tester) async {
        final controller = _createHistoryWorkspace()
          ..history.openGlobalAssistant()
          ..seed();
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
}

Future<ProviderContainer> _mount(
  WidgetTester tester, {
  required bool desktop,
  ProviderContainer? existing,
}) async {
  final controller =
      existing ??
      (_createHistoryWorkspace()
        ..history.openGlobalAssistant()
        ..seed());
  if (existing == null) addTearDown(controller.dispose);
  await tester.binding.setSurfaceSize(
    desktop ? const Size(1280, 800) : const Size(390, 844),
  );
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: controller,
      child: MaterialApp(
        theme: AppTheme.buildTheme(controller.palette),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: desktop
            ? Scaffold(body: DesktopAssistantPane())
            : AssistantChatScreen(useGlobalMode: true),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (existing == null) {
    expect(_position(tester, desktop).extentAfter, closeTo(0, 1));
  }
  return controller;
}

Finder _messageList(bool desktop) => desktop
    ? find.byWidgetPredicate(
        (w) =>
            w is ListView &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'assistant-message-list-',
            ),
      )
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

ProviderContainer _createHistoryWorkspace() => createTestWorkspace(
  preferencesService: PreferencesService(),
  aiService: _UnusedAi(),
  gameManifestService: FixtureGameManifestService(),
  remoteAssetService: RemoteAssetService(),
  speechService: SpeechService(),
  ttsService: NoopStopTts(),
  providerOverrides: [
    aiRunControllerProvider.overrideWith(
      (ref) => _HistoryRuns(
        ref,
        ref.watch(activeAccountScopeProvider),
        ref.watch(assistantServicesProvider),
      ),
    ),
  ],
);

extension _HistoryControllerFixture on ProviderContainer {
  List<ChatMessage> get _history =>
      history.editableMessages(useGlobalMode: true);
  void seed({bool global = true}) {
    history.editableMessages(useGlobalMode: global).addAll([
      for (var i = 0; i < 60; i++)
        ChatMessage(
          id: 'history-$i',
          role: i.isEven ? ChatRole.user : ChatRole.assistant,
          text: '消息 $i\n${List.filled(i % 5 + 1, '用于验证阅读旧消息时的滚动。').join('\n')}',
          timestamp: DateTime(2026).add(Duration(seconds: i)),
        ),
    ]);
    history.publish();
  }

  void setSending(bool value) {
    (runs as _HistoryRuns).sending = value;
    _history.last = _history.last.copyWith(
      state: value ? ChatMessageState.streaming : ChatMessageState.complete,
    );
    history.publish();
    runs.publish();
  }

  void unrelatedChange() => history.publish();
  void appendDelta() {
    _history[_history.length - 1] = _history.last.copyWith(
      text: '${_history.last.text}追加内容',
    );
    final provider = streamingReplyProvider(history.selectedConversationId!);
    if (exists(provider)) {
      read(provider.notifier).replace(_history.last);
    }
  }
}

class _UnusedAi extends Fake implements AiService {}

class _HistoryRuns extends AiRunController {
  _HistoryRuns(super.ref, super.scope, super.services);
  bool sending = false;
  @override
  bool isConversationRunning(String conversationId) => sending;
  @override
  bool isSendingForContext({required bool useGlobalMode}) => sending;
}
