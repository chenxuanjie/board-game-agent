import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageByteFormat, PointerDeviceKind, SemanticsAction;

import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/theme/app_palette.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/ai_conversation.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/models/rule_citation.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/state/ai_run_provider.dart';
import 'package:board_game_agent/features/assistant/state/conversations_provider.dart';
import 'package:board_game_agent/features/assistant/state/streaming_reply_provider.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/features/skins/models/skin_shop_models.dart';
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/desktop/desktop_responsive.dart';
import 'package:board_game_agent/ui/desktop/theme.dart';
import 'package:board_game_agent/ui/desktop/workspace.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:board_game_agent/ui/mobile/home_screen.dart';
import 'package:board_game_agent/ui/shared/spatial/spatial_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/asset_fakes.dart';
import 'support/catalog_fixture.dart';
import 'support/memory_conversation_store.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantMessageEntrance,
        AssistantMessageSearchDialog,
        AssistantSearchEntry,
        assistantDesktopHeaderHeight;

part 'assistant/assistant_accessibility_cases.dart';
part 'assistant/assistant_session_flow_cases.dart';
part 'assistant/personal_refresh_frame_cases.dart';

void _uiTest(String name, WidgetTesterCallback body, {Timeout? timeout}) {
  testWidgets(name, (tester) async {
    final before = debugDisableShadows;
    try {
      debugDisableShadows = false;
      await body(tester);
    } finally {
      debugDisableShadows = before;
    }
  }, timeout: timeout);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Noto Sans SC',
    )..addFont(rootBundle.load('assets/fonts/NotoSansSC-Variable.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    rootBundle.clear();
  });

  _assistantAccessibilityTests();
  _assistantSessionFlowTests();
  _personalRefreshFrameTests();

  _uiTest('conversation search remains usable with keyboard and large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.viewInsets = FakeViewPadding(
      bottom: 250 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: const AssistantMessageSearchDialog(
          entries: [
            AssistantSearchEntry(id: 'one', excerpt: '战争之匣的规则', label: '我'),
          ],
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('assistant-search-query')),
      '战争',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('assistant-search-result-one')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final desktop in [false, true]) {
    _uiTest('sending from history resumes follow desktop=$desktop', (
      tester,
    ) async {
      final store = _usedConversationStore();
      final saved = jsonDecode(store.value!) as Map<String, dynamic>;
      saved['conversations']['global']['messages'] = [
        for (var i = 0; i < 60; i++)
          ChatMessage(
            id: 'history-$i',
            role: i.isEven ? ChatRole.user : ChatRole.assistant,
            text: '历史消息 $i\n用于验证发送新问题后恢复自动跟随。',
            timestamp: DateTime.utc(2026).add(Duration(seconds: i)),
          ).toMap(),
      ];
      store.value = jsonEncode(saved);
      final controller = _buildController(store);
      addTearDown(controller.dispose);
      await tester.runAsync(controller.initialize);
      await controller.skins.equipSkin(
        SkinSlot.composer,
        SkinShopCatalog.composerDefaultId,
      );
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await _mount(
        tester,
        controller,
        desktop ? const Size(1280, 800) : const Size(390, 844),
        desktop: desktop,
        textScale: 1,
      );
      final list = find.byKey(
        ValueKey(
          'assistant-message-list-${controller.history.selectedConversationId}',
        ),
      );
      ScrollPosition position() =>
          tester.widget<ListView>(list).controller!.position;
      expect(position().extentAfter, closeTo(0, 1));
      await tester.drag(list, const Offset(0, 240));
      await tester.pumpAndSettle();
      expect(position().extentAfter, greaterThan(100));
      await tester.enterText(
        find.byKey(const ValueKey('assistant-draft')),
        '新的问题',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          ValueKey(
            desktop ? 'desktop-composer-send' : 'assistant-composer-send',
          ),
        ),
      );
      // Initialization uses native async storage. Let those callbacks complete
      // alongside widget frames without advancing the fake clock to a timeout.
      for (
        var frame = 0;
        frame < 50 && controller.runs.isSendingForContext(useGlobalMode: true);
        frame++
      ) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
      expect(
        controller.history.messagesForContext(useGlobalMode: true).last.text,
        '已完成的回答',
      );
      expect(position().extentAfter, closeTo(0, 1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    _uiTest(
      'new action reuses an unsent draft and first send preserves the input desktop=$desktop',
      (tester) async {
        final store = MemoryConversationStore();
        final controller = await _controller(store);
        addTearDown(controller.dispose);
        controller.history.openGlobalAssistant();
        await _mount(
          tester,
          controller,
          desktop ? const Size(1280, 800) : const Size(320, 700),
          desktop: desktop,
        );
        final initial = controller.history.selectedConversationId;
        final field = find.byKey(const ValueKey('assistant-draft'));
        final editor = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        await tester.enterText(field, '空白页的草稿');
        final editable = tester.state<EditableTextState>(editor);
        for (var i = 0; i < 3; i++) {
          await tester.tap(
            find.byKey(const ValueKey('assistant-header-new-conversation')),
          );
          await tester.pumpAndSettle();
          expect(controller.history.selectedConversationId, initial);
          expect(controller.history.conversations, isEmpty);
          expect(tester.widget<TextField>(field).controller!.text, '空白页的草稿');
        }
        expect(store.writes, 0);
        await controller.ai.saveAiApiConfig(
          controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(
            ValueKey(
              desktop ? 'desktop-composer-send' : 'assistant-composer-send',
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 40));
        expect(tester.state<EditableTextState>(editor), same(editable));
        await tester.pumpAndSettle();
        expect(controller.history.conversations, hasLength(1));
        expect(
          controller.history.conversations.single.messages.first.text,
          '空白页的草稿',
        );
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        await _capture(tester, 'assistant-first-send-desktop-$desktop');
        await tester.tap(
          find.byKey(const ValueKey('assistant-header-new-conversation')),
        );
        await tester.pumpAndSettle();
        final pending = controller.history.selectedConversationId;
        expect(pending, isNot(initial));
        await tester.enterText(field, '下一份草稿');
        await tester.tap(
          find.byKey(const ValueKey('assistant-header-new-conversation')),
        );
        await tester.pumpAndSettle();
        expect(controller.history.selectedConversationId, pending);
        expect(tester.widget<TextField>(field).controller!.text, '下一份草稿');
        expect(controller.history.conversations, hasLength(1));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    _uiTest(
      'shared header searches and deletes without a clear action desktop=$desktop',
      (tester) async {
        final now = DateTime.utc(2026);
        final conversation = AiConversation(
          id: 'global',
          title: '测试对话',
          scope: AiConversationScope.global,
          createdAt: now,
          updatedAt: now,
          messages: List.generate(
            70,
            (i) => ChatMessage(
              id: 'msg-$i',
              role: ChatRole.user,
              text: i == 2 ? '目标规则在哪里' : '普通消息 $i',
              timestamp: now,
            ),
          ),
        );
        final store = MemoryConversationStore()
          ..value = jsonEncode({
            'version': 4,
            'selectedConversationId': 'global',
            'conversations': {'global': conversation.toMap()},
          });
        final controller = _buildController(store);
        addTearDown(controller.dispose);
        await tester.runAsync(controller.initialize);
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerDefaultId,
        );
        await _mount(
          tester,
          controller,
          desktop ? const Size(1280, 800) : const Size(390, 844),
          desktop: desktop,
        );
        expect(
          find.byKey(const ValueKey('assistant-header-back')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('assistant-header-share')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('assistant-conversations-trigger')),
          findsOneWidget,
        );
        Future<void> openMenu() async {
          await tester.tap(find.byKey(const ValueKey('assistant-more-menu')));
          await tester.pumpAndSettle();
          expect(find.text('查找'), findsOneWidget);
          expect(find.text('清空'), findsNothing);
          expect(
            find.byKey(const ValueKey('assistant-menu-clear')),
            findsNothing,
          );
          expect(find.text('删除'), findsOneWidget);
          expect(find.text('语音朗读'), findsNothing);
        }

        await openMenu();
        await _capture(tester, 'assistant-actions-desktop-$desktop');
        await tester.tap(find.byKey(const ValueKey('assistant-menu-find')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('assistant-search-query')),
          '目标规则',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('assistant-search-result-msg-2')),
        );
        for (
          var i = 0;
          i < 100 && find.text('目标规则在哪里').hitTestable().evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('目标规则在哪里').hitTestable(), findsOneWidget);
        await openMenu();
        await tester.tap(find.byKey(const ValueKey('assistant-menu-delete')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          controller.history.selectedConversation!.messages,
          hasLength(70),
        );
        await openMenu();
        await tester.tap(find.byKey(const ValueKey('assistant-menu-delete')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('assistant-confirm-change')),
        );
        // The shared delete state also animates the desktop history spinner.
        // Let the real async initialization queue drain before settling it.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        expect(find.text('操作未完成，请重试'), findsNothing);
        expect(controller.history.selectedConversationId, isNot('global'));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final spatial in [false, true]) {
    _uiTest('resize preserves game run, draft and selection spatial=$spatial', (
      tester,
    ) async {
      final ai = _DelayedAi(honorAbort: true);
      final controller = await _controller(MemoryConversationStore(), ai: ai);
      addTearDown(controller.dispose);
      await _mountResponsiveAssistant(tester, controller, spatial: spatial);
      final field = find.byKey(const ValueKey('assistant-draft'));
      TextEditingController editor() =>
          tester.widget<TextField>(field).controller!;
      await tester.enterText(field, '全局草稿');
      expect(controller.history.openGameAssistant('puerto-rico'), isTrue);
      await tester.pumpAndSettle();
      expect(editor().text, isEmpty);
      final id = controller.history.selectedConversationId;
      final pending = controller.runs.sendPrompt('先手是谁？');
      await tester.pump(const Duration(milliseconds: 250));
      expect(ai.started.isCompleted, isTrue);
      ai.events.add(const BoardGameAiStreamEvent(delta: '第一段'));
      await tester.pump(const Duration(milliseconds: 100));
      final sizes = spatial
          ? [
              const Size(980, 800),
              const Size(759, 800),
              const Size(390, 844),
              const Size(760, 800),
              const Size(1280, 800),
            ]
          : [
              const Size(1099, 800),
              const Size(1100, 800),
              const Size(1280, 799),
              const Size(1280, 800),
              const Size(1100, 801),
            ];
      for (final size in sizes) {
        final draft = TextEditingValue(
          text: '继续提问 $size',
          selection: const TextSelection(baseOffset: 4, extentOffset: 1),
        );
        editor().value = draft;
        await tester.binding.setSurfaceSize(size);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: '$size');
        expect(controller.history.selectedConversationId, id, reason: '$size');
        expect(
          controller.runs.isSendingForContext(useGlobalMode: false),
          isTrue,
        );
        expect(editor().value, draft, reason: '$size');
      }
      ai.events.add(const BoardGameAiStreamEvent(delta: '第二段'));
      await tester.pump(const Duration(milliseconds: 100));
      controller.history.openGlobalAssistant();
      await tester.pump();
      expect(controller.runs.isConversationRunning(id!), isTrue);
      _answer(ai.events, '第一段第二段');
      await tester.pumpAndSettle();
      await pending;
      expect(editor().text, '全局草稿');
      controller.history.selectConversation(id);
      await tester.pumpAndSettle();
      expect(
        controller.history.selectedConversation!.messages.last.text,
        '第一段第二段',
      );
      expect(editor().text, '继续提问 ${sizes.last}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  _uiTest('game assistant opened as a page has a working back button', (
    tester,
  ) async {
    final controller = await _controller(MemoryConversationStore());
    addTearDown(controller.dispose);
    controller.history.openGameAssistant('puerto-rico');
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: controller,
        child: MaterialApp(
          theme: AppTheme.buildTheme(controller.palette),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AssistantChatScreen(),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assistant-header-back')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('assistant-header-back')));
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  _uiTest(
    'compact assistant remains usable with large text and a short viewport',
    (tester) async {
      final controller = await _controller(MemoryConversationStore());
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await _mount(tester, controller, const Size(320, 600), textScale: 1.5);
      await _capture(tester, 'assistant-small-large-text');
      for (final key in [
        'assistant-conversations-trigger',
        'assistant-header-new-conversation',
        'assistant-more-menu',
      ]) {
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
        expect(rect.height, greaterThanOrEqualTo(48));
      }
      final composer = find.byKey(const ValueKey('assistant-composer-box'));
      final collapsedHeight = tester.getSize(composer).height;
      await tester.enterText(
        find.byKey(const ValueKey('assistant-draft')),
        '战争之匣的回合流程是什么？\n请按行动顺序详细解释，并列出需要注意的规则。',
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(composer).height, greaterThan(collapsedHeight));
      expect(find.byKey(const ValueKey('assistant-prompt-0')), findsNothing);
      await _capture(tester, 'assistant-small-multiline');
      await tester.tap(find.byKey(const ValueKey('assistant-context-button')));
      await tester.pumpAndSettle();
      final contextMenu = tester.getRect(
        find.byKey(const ValueKey('assistant-context-menu')),
      );
      expect(contextMenu.left, greaterThanOrEqualTo(0));
      expect(contextMenu.right, lessThanOrEqualTo(320));
      expect(contextMenu.top, greaterThanOrEqualTo(64));
      await _capture(tester, 'assistant-small-context');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('assistant-more-menu')));
      await tester.pumpAndSettle();
      expect(find.text('清空'), findsNothing);
      await _capture(tester, 'assistant-small-actions');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  _uiTest('header buttons respond to press and return to their original size', (
    tester,
  ) async {
    final controller = await _controller(MemoryConversationStore());
    addTearDown(controller.dispose);
    controller.history.openGlobalAssistant();
    await _mount(tester, controller, const Size(320, 700));
    final button = find.byKey(
      const ValueKey('assistant-conversations-trigger'),
    );
    final scale = find
        .ancestor(of: button, matching: find.byType(AnimatedScale))
        .first;
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.widget<AnimatedScale>(scale).scale, lessThan(1));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedScale>(scale).scale, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'message motion does not restart on a delta and respects reduced motion',
    (tester) async {
      Widget scene(String text, {bool reduced = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: AssistantMessageEntrance(
            key: const ValueKey('one-message'),
            child: Text(text),
          ),
        ),
      );
      await tester.pumpWidget(scene('第一段'));
      await tester.pump(const Duration(milliseconds: 80));
      final opacity = tester.widget<Opacity>(find.byType(Opacity)).opacity;
      expect(opacity, greaterThan(0));
      await tester.pumpWidget(scene('第一段，第二段'));
      expect(
        tester.widget<Opacity>(find.byType(Opacity)).opacity,
        greaterThanOrEqualTo(opacity),
      );
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
      await tester.pumpWidget(scene('关闭动画', reduced: true));
      expect(
        tester
            .widget<TweenAnimationBuilder<double>>(
              find.byType(TweenAnimationBuilder<double>),
            )
            .duration,
        Duration.zero,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('native snapshots commit and browser snapshots round trip', () async {
    final directory = await Directory.systemTemp.createTemp(
      'conversation-store-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final native = ConversationStore(directory: directory);
    await native.save('{"version":4}');
    await native.save('{"version":4,"conversations":{}}');
    expect(await native.load(), '{"version":4,"conversations":{}}');
    expect(
      await File('${directory.path}/chat_conversations.json.tmp').exists(),
      isFalse,
    );
    const browser = ConversationStore(browserStorage: true);
    await browser.save('{"version":4}');
    expect(await browser.load(), '{"version":4}');
  });

  testWidgets('mobile navigation shrinks with keyboard and returns smoothly', (
    tester,
  ) async {
    final controller = await _controller(MemoryConversationStore());
    addTearDown(controller.dispose);
    addTearDown(tester.view.resetViewInsets);
    await _mountResponsiveAssistant(tester, controller, spatial: false);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await _settleAssistant(tester);
    final bar = find.byKey(const ValueKey('mobile-bottom-navigation'));
    double height() => tester.getSize(bar).height;
    final full = height();
    expect(full, greaterThan(0));
    tester.view.viewInsets = const FakeViewPadding(bottom: 500);
    await tester.pump();
    expect(height(), full);
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(), inExclusiveRange(0, full));
    await tester.pump(const Duration(milliseconds: 120));
    expect(height(), 0);
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(), inExclusiveRange(0, full));
    await tester.pump(const Duration(milliseconds: 120));
    expect(height(), full);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('speech action switches to stop until playback finishes', (
    tester,
  ) async {
    final voice = _HeldTts();
    final controller = await _controller(MemoryConversationStore(), tts: voice);
    addTearDown(controller.dispose);
    await _mountResponsiveAssistant(tester, controller, spatial: false);
    final run = controller.runs.sendPrompt('朗读回答', useGlobalMode: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final stop = find.byTooltip('停止朗读');
    expect(stop, findsOneWidget);
    await tester.tap(stop);
    await tester.pump();
    expect(voice.stops, 1);
    await run;
    expect(find.byTooltip(controller.copy.speakAgain), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'speech survives layout changes and stops on a conversation switch',
    (tester) async {
      final voice = _HeldTts();
      final controller = await _controller(
        MemoryConversationStore(),
        tts: voice,
      );
      addTearDown(controller.dispose);
      await _mountResponsiveAssistant(tester, controller, spatial: true);
      final run = controller.voice.speakMessage('持续朗读', messageId: 'voice');
      for (final width in [759.0, 760.0, 1280.0]) {
        await tester.binding.setSurfaceSize(Size(width, 800));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.voice.isSpeakingMessage('voice'), isTrue);
        expect(voice.stops, 0);
      }
      controller.history.openGameAssistant(controller.games.first.id);
      await tester.pump();
      expect(controller.voice.isSpeakingMessage('voice'), isFalse);
      expect(voice.stops, 1);
      await run;
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'new topics isolate messages and restore alongside v4 conversations',
    () async {
      final store = MemoryConversationStore();
      final ai = _DelayedAi();
      final controller = await _controller(store, ai: ai);
      controller.history.openGameAssistant('puerto-rico');
      final legacy = controller.history.selectedConversationId!;
      final first = await controller.history.createConversation(
        useGlobalMode: false,
      );
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final response = controller.runs.sendPrompt('建筑如何计分？');
      await ai.started.future;
      expect(ai.requestedConversationId, first);
      ai.events.add(const BoardGameAiStreamEvent(delta: '部分答案'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final second = await controller.history.createConversation(
        useGlobalMode: false,
      );
      expect(controller.runs.isConversationRunning(first), isTrue);
      _answer(ai.events, '部分答案和后台补充');
      await response;
      expect(
        controller.history.messagesForContext(useGlobalMode: false),
        isEmpty,
      );
      controller.history.selectConversation(first);
      expect(
        controller.history.messagesForContext(useGlobalMode: false).first.text,
        '建筑如何计分？',
      );
      expect(controller.history.conversations, hasLength(1));
      expect(
        controller.history.selectedConversation!.messages.last.text,
        '部分答案和后台补充',
      );
      expect(
        controller.history.selectedConversation!.lastRun!.status.name,
        'completed',
      );
      controller.history.selectConversation(second);
      expect(
        controller.history.messagesForContext(useGlobalMode: false),
        isEmpty,
      );
      expect(first, legacy);
      expect(
        await controller.history.createConversation(useGlobalMode: false),
        second,
      );
      await controller.disposeServices();
      controller.dispose();
      final restored = _buildController(store);
      await restored.initialize();
      // Let the startup warm-up finish before disposing its controller.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Restore the completed background response but not the unsent workspace.
      expect(restored.history.selectedConversationId, isNull);
      expect(restored.history.conversations.map((c) => c.id), [first]);
      restored.history.selectConversation(first);
      expect(
        restored.history.selectedConversation!.messages.first.text,
        '建筑如何计分？',
      );
      expect(
        restored.history.selectedConversation!.messages.last.text,
        '部分答案和后台补充',
      );
      await restored.disposeServices();
      restored.dispose();
    },
  );

  test(
    'repeated new actions remain transient until a valid nonempty send',
    () async {
      final store = MemoryConversationStore();
      final controller = await _controller(store);
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      final drafts = await Future.wait(
        List.generate(
          12,
          (_) => controller.history.createConversation(useGlobalMode: true),
        ),
      );
      expect(drafts.toSet(), hasLength(1));
      expect(controller.history.conversations, isEmpty);
      await controller.runs.sendPrompt('   ', useGlobalMode: true);
      await controller.runs.sendPrompt('尚未选择模型', useGlobalMode: true);
      expect(controller.history.conversations, isEmpty);
      expect(store.writes, 0);
      controller.history.messagesForContext(useGlobalMode: false);
      await _submitQuestion(controller, useGlobalMode: true);
      await controller.prepareForAppUpdate();
      expect(controller.history.conversations, hasLength(1));
      expect(controller.history.selectedConversationId, drafts.first);
      final snapshot = jsonDecode(store.value!) as Map;
      expect((snapshot['conversations'] as Map).keys, [drafts.first]);
      final writes = store.writes;
      final next = await controller.history.createConversation(
        useGlobalMode: true,
      );
      expect(next, isNot(drafts.first));
      expect(
        await controller.history.createConversation(useGlobalMode: true),
        next,
      );
      expect(controller.history.conversations, hasLength(1));
      expect(store.writes, writes);
      controller.history.selectConversation(drafts.first);
      expect(
        await controller.history.createConversation(useGlobalMode: true),
        next,
      );
      expect(
        controller.history.messagesForContext(useGlobalMode: true),
        isEmpty,
      );
      await controller.disposeServices();
    },
  );

  test(
    'navigation before prompt commit preserves the original request',
    () async {
      final store = _GatedStore();
      final ai = _DelayedAi();
      final controller = await _controller(store, ai: ai);
      addTearDown(controller.dispose);
      addTearDown(() {
        unawaited(ai.events.close());
      });
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final source = controller.history.selectedConversationId!;
      final run = controller.runs.sendPrompt('保存期间切换', useGlobalMode: true);
      await store.started.future.timeout(const Duration(seconds: 5));
      controller.history.openGameAssistant(controller.games.last.id);
      final destination = controller.history.selectedConversationId;
      expect(ai.started.isCompleted, isFalse);
      expect(controller.runs.isConversationRunning(source), isTrue);
      store.release.complete();
      await ai.started.future.timeout(const Duration(seconds: 5));
      _answer(ai.events, '后台回答');
      await run.timeout(const Duration(seconds: 5));
      expect(controller.history.selectedConversationId, destination);
      expect(controller.runs.isConversationRunning(source), isFalse);
      controller.history.selectConversation(source);
      expect(
        controller.history.selectedConversation!.messages.last.text,
        '后台回答',
      );
      expect(
        controller.history.selectedConversation!.lastRun!.status.name,
        'completed',
      );
      expect(controller.runs.isSendingForContext(useGlobalMode: true), isFalse);
    },
  );

  for (final change in ['new', 'select', 'game']) {
    test(
      'navigation keeps streaming into the original conversation change=$change',
      () async {
        final ai = _DelayedAi();
        final controller = await _controller(
          change == 'select'
              ? _usedConversationStore()
              : MemoryConversationStore(),
          ai: ai,
        );
        if (change == 'select') await controller.initialize();
        addTearDown(controller.dispose);
        addTearDown(ai.events.close);
        controller.history.openGlobalAssistant();
        await controller.ai.saveAiApiConfig(
          controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
        );
        final source = controller.history.selectedConversationId!;
        String? target;
        if (change == 'select') {
          target = await controller.history.createConversation(
            useGlobalMode: true,
          );
          controller.history.selectConversation(source);
        }
        final pending = controller.runs.sendPrompt(
          '测试切换会话',
          useGlobalMode: true,
        );
        await ai.started.future.timeout(const Duration(seconds: 5));
        ai.events.add(const BoardGameAiStreamEvent(delta: '已经生成的部分回答'));
        // Navigate before the 40ms text batch is painted, preserving buffered text.
        await Future<void>.delayed(Duration.zero);
        if (change == 'new') {
          await controller.history.createConversation(useGlobalMode: true);
        } else if (change == 'select') {
          controller.history.selectConversation(target!);
        } else {
          controller.history.openGameAssistant(controller.games.last.id);
        }
        final destination = controller.history.selectedConversationId!;
        expect(destination, isNot(source));
        expect(controller.runs.isConversationRunning(source), isTrue);
        expect(controller.runs.isConversationRunning(destination), isFalse);
        _answer(ai.events, '已经生成的部分回答和后续内容');
        await pending.timeout(const Duration(seconds: 5));
        expect(controller.history.selectedConversationId, destination);
        expect(controller.history.selectedConversation!.messages, isEmpty);
        expect(controller.runs.isConversationRunning(source), isFalse);
        controller.history.selectConversation(source);
        final message = controller.history.selectedConversation!.messages.last;
        expect(message.text, '已经生成的部分回答和后续内容');
        expect(message.isStreaming, isFalse);
        expect(message.canRetry, isFalse);
        expect(
          controller.history.selectedConversation!.lastRun!.status.name,
          'completed',
        );
      },
    );
  }

  testWidgets(
    '40ms batches reach only their conversation and final text precedes speech',
    (tester) async {
      final ai = _SessionStreams();
      final tts = _HeldTts();
      final controller = await _controller(
        MemoryConversationStore(),
        ai: ai,
        tts: tts,
      );
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final id = controller.history.selectedConversationId!;
      final reply = controller.runs.sendPrompt('流式隔离', useGlobalMode: true);
      await tester.pump();
      final container = controller;
      final changes = <String>[];
      final subscriptions = [
        container.listen(
          conversationListProvider,
          (_, _) => changes.add('list'),
        ),
        container.listen(
          conversationMessagesProvider(id),
          (_, _) => changes.add('messages'),
        ),
        container.listen(
          aiRunStateProvider(id),
          (_, _) => changes.add('activity'),
        ),
        container.listen(
          streamingReplyProvider('other'),
          (_, _) => changes.add('other'),
        ),
        container.listen(
          streamingReplyProvider(id),
          (_, next) => changes.add(next?.text ?? 'end'),
        ),
      ];
      await tester.pump();
      expect(container.read(aiRunStateProvider(id)).isSending, isTrue);
      final events = ai.requests.single.events;
      events.add(const BoardGameAiStreamEvent(delta: '一'));
      events.add(const BoardGameAiStreamEvent(delta: '二'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 39));
      expect(changes, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(changes, ['一二']);
      _answer(events, '最终回答');
      await tester.pump();
      expect(tts.ended.isCompleted, isFalse);
      expect(
        container.read(conversationMessagesProvider(id)).last.text,
        '最终回答',
      );
      expect(container.read(streamingReplyProvider(id)), isNull);
      await controller.voice.stopSpeaking();
      await reply;
      await tester.pump();
      expect(container.read(aiRunStateProvider(id)).isSending, isFalse);
      for (final subscription in subscriptions) {
        subscription.close();
      }
      await tester.pump(Duration.zero);
    },
  );

  testWidgets('concurrent chats isolate stop, history and automatic speech', (
    tester,
  ) async {
    final ai = _SessionStreams();
    final tts = _RecordingTts();
    final store = MemoryConversationStore();
    final controller = await _controller(store, ai: ai, tts: tts);
    addTearDown(controller.dispose);
    controller.history.openGlobalAssistant();
    await controller.ai.saveAiApiConfig(
      controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
    );
    final first = controller.history.selectedConversationId!;
    final a = controller.runs.sendPrompt('问题一', useGlobalMode: true);
    await tester.pump();
    final second = await controller.history.createConversation(
      useGlobalMode: true,
    );
    final b = controller.runs.sendPrompt('问题二', useGlobalMode: true);
    await tester.pump();
    expect(controller.runs.isConversationRunning(first), isTrue);
    expect(controller.runs.isConversationRunning(second), isTrue);
    controller.history.selectConversation(first);
    expect(
      await controller.runs.sendPrompt('重复', useGlobalMode: true),
      isFalse,
    );
    expect(ai.requests.map((r) => r.prompt), ['问题一', '问题二']);
    controller.history.selectConversation(second);
    await controller.runs.stopGenerating(useGlobalMode: true);
    await tester.pump();
    await b;
    expect(controller.runs.isConversationRunning(second), isFalse);
    expect(controller.runs.isConversationRunning(first), isTrue);
    _answer(ai.requests.first.events, '后台完成');
    await tester.pump();
    await a;
    expect(tts.spoken, isEmpty);
    expect(controller.history.selectedConversationId, second);
    expect(
      controller.history.selectedConversation!.lastRun!.status.name,
      'cancelled',
    );
    expect(
      controller.history.selectedConversation!.messages.last.canRetry,
      isTrue,
    );
    controller.history.openGlobalAssistant();
    expect(controller.history.selectedConversationId, first);
    expect(controller.history.selectedConversation!.messages.last.text, '后台完成');
    final c = controller.runs.sendPrompt('问题三', useGlobalMode: true);
    await tester.pump();
    _answer(ai.requests.last.events, '前台完成');
    await tester.pump();
    await c;
    expect(tts.spoken, ['前台完成']);
    await tester.pump(const Duration(seconds: 1));
    expect(store.value, contains('后台完成'));
    expect(store.value, contains('问题二'));
  });

  testWidgets('disposing cancels foreground and background streams', (
    tester,
  ) async {
    final ai = _SessionStreams();
    final controller = await _controller(MemoryConversationStore(), ai: ai);
    controller.history.openGlobalAssistant();
    await controller.ai.saveAiApiConfig(
      controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
    );
    final first = controller.runs.sendPrompt('后台问题', useGlobalMode: true);
    await tester.pump();
    await controller.history.createConversation(useGlobalMode: true);
    final second = controller.runs.sendPrompt('前台问题', useGlobalMode: true);
    await tester.pump();
    expect(ai.requests, hasLength(2));
    expect(ai.requests.every((r) => r.events.hasListener), isTrue);
    controller.dispose();
    await tester.pump();
    expect(ai.requests.any((r) => r.events.hasListener), isFalse);
    await Future.wait([first, second]);
    ai.dispose();
  });

  test(
    'deletion is durable, keeps failed writes retryable and isolates late deltas',
    () async {
      final store = _usedConversationStore();
      final ai = _DelayedAi();
      final controller = await _controller(store, ai: ai);
      await controller.initialize();
      controller.history.openGlobalAssistant();
      final first = controller.history.selectedConversationId!;
      final current = await controller.history.createConversation(
        useGlobalMode: true,
      );
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      store.fail = true;
      await expectLater(
        controller.history.deleteConversation(first),
        throwsStateError,
      );
      expect(
        controller.history.conversations.map((item) => item.id),
        contains(first),
      );
      expect(controller.history.selectedConversationId, current);
      store.fail = false;
      await controller.history.deleteConversation(first);
      expect(controller.history.selectedConversationId, current);
      final response = controller.runs.sendPrompt(
        '测试中途删除',
        useGlobalMode: true,
      );
      await ai.started.future;
      ai.events.add(const BoardGameAiStreamEvent(delta: '部分内容'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await controller.history.deleteConversation(current);
      final fresh = controller.history.selectedConversationId!;
      expect(fresh, isNot(current));
      expect(controller.history.conversations, isEmpty);
      expect(controller.history.selectedConversation!.messages, isEmpty);
      ai.events.add(const BoardGameAiStreamEvent(delta: '已删除请求的迟到内容'));
      await ai.events.close();
      await response;
      await controller.disposeServices();
      controller.dispose();
      final snapshot = jsonDecode(store.value!) as Map<String, dynamic>;
      expect((snapshot['conversations'] as Map), isEmpty);
      final restored = _buildController(store);
      await restored.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(restored.history.selectedConversationId, isNull);
      expect(restored.history.conversations, isEmpty);
      await restored.disposeServices();
      restored.dispose();
    },
  );

  for (final desktop in [false, true]) {
    _uiTest('unsaved chat warning retries on both layouts desktop=$desktop', (
      tester,
    ) async {
      final store = MemoryConversationStore();
      final ai = _DelayedAi();
      final controller = await _controller(store, ai: ai);
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final send = controller.runs.sendPrompt('保存故障时保留回答', useGlobalMode: true);
      await ai.started.future;
      store.fail = true;
      ai.events.add(
        BoardGameAiStreamEvent(
          answer: BoardGameAiAnswer(
            text: '不能丢失的回答',
            source: AnswerSource.generalAdvice,
          ),
          isDone: true,
        ),
      );
      await ai.events.close();
      await send;
      await expectLater(controller.prepareForAppUpdate(), throwsStateError);
      await _mount(
        tester,
        controller,
        desktop ? const Size(1280, 800) : const Size(320, 700),
      );
      await tester.pumpAndSettle();
      expect(find.text(controller.copy.aiConversationNotSaved), findsOneWidget);
      store.fail = false;
      await tester.tap(find.text(controller.copy.retryConversationSave));
      await tester.pumpAndSettle();
      expect(find.text(controller.copy.aiConversationNotSaved), findsNothing);
      expect(store.value, contains('不能丢失的回答'));
      expect(tester.takeException(), isNull);
      await controller.disposeServices();
    });
  }

  for (final desktop in [false, true]) {
    _uiTest(
      'delete entry confirms, retries and clears deleted drafts desktop=$desktop',
      (tester) async {
        final store = MemoryConversationStore();
        final controller = await _controller(store);
        addTearDown(controller.dispose);
        controller.history.openGlobalAssistant();
        await _submitQuestion(controller, useGlobalMode: true);
        final deleted = controller.history.selectedConversationId!;
        await _mount(
          tester,
          controller,
          desktop ? const Size(1280, 800) : const Size(320, 700),
          desktop: desktop,
        );
        await tester.enterText(
          find.byKey(const ValueKey('assistant-draft')),
          '不能恢复的已删除草稿',
        );
        final drawer = find.byKey(
          const ValueKey('assistant-conversations-trigger'),
        );
        if (!desktop) {
          await tester.tap(drawer);
          await tester.pumpAndSettle();
        } else {
          expect(
            find.byKey(const ValueKey('desktop-conversation-sidebar')),
            findsOneWidget,
          );
        }
        final remove = find.byKey(
          ValueKey('assistant-delete-conversation-$deleted'),
        );
        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(controller.history.selectedConversationId, deleted);
        store.fail = true;
        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('assistant-confirm-delete')),
        );
        await tester.pumpAndSettle();
        expect(find.text('删除失败，会话已保留，请重试。'), findsOneWidget);
        expect(controller.history.selectedConversationId, deleted);
        store.fail = false;
        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('assistant-confirm-delete')),
        );
        await tester.pumpAndSettle();
        expect(remove, findsNothing);
        expect(controller.history.selectedConversationId, isNot(deleted));
        await _capture(
          tester,
          desktop
              ? 'desktop-delete-conversation'
              : 'compact-delete-conversation',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        controller.history.openGlobalAssistant();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('assistant-draft')))
              .controller!
              .text,
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  _uiTest(
    'desktop answer copies to clipboard and hides unavailable speech',
    (tester) async {
      final ai = _DelayedAi(honorAbort: true);
      final controller = await _controller(MemoryConversationStore(), ai: ai);
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _mount(tester, controller, const Size(1280, 800), desktop: true);
      final response = controller.runs.sendPrompt('验证复制', useGlobalMode: true);
      await ai.started.future;
      ai.events.add(const BoardGameAiStreamEvent(delta: '保留的答案内容'));
      await tester.pump(const Duration(milliseconds: 250));
      await controller.runs.stopGenerating(useGlobalMode: true);
      await tester.pump(const Duration(milliseconds: 250));
      await response;
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
      await tester.tap(find.byTooltip(controller.copy.copyAnswer));
      await tester.pumpAndSettle();
      expect(clipboard, '保留的答案内容');
      expect(
        controller.history.messagesForContext(useGlobalMode: true).last.source,
        isNull,
      );
      expect(find.text(controller.copy.answerCopied), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'manual stop before the first token persists a retry without copy or speech',
    (tester) async {
      final ai = _SessionStreams();
      final store = MemoryConversationStore();
      final controller = await _controller(store, ai: ai);
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await _mount(tester, controller, const Size(390, 844));
      final response = controller.runs.sendPrompt(
        '  取消回归  ',
        useGlobalMode: true,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(ai.requests.single.prompt, '取消回归');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('assistant-composer-send')));
      await tester.pumpAndSettle();
      await response;
      final reply = controller.history
          .messagesForContext(useGlobalMode: true)
          .last;
      expect(reply.isCancelled, isTrue);
      expect(reply.canRetry, isTrue);
      expect(reply.retryPrompt, '取消回归');
      expect(reply.source, isNull);
      expect(reply.text, '已停止生成');
      expect(store.value, contains('已停止生成'));
      final retry = find.widgetWithText(TextButton, controller.copy.retry);
      expect(retry, findsOneWidget);
      expect(find.byTooltip(controller.copy.copyAnswer), findsNothing);
      expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
      await tester.tap(retry);
      await tester.pump(const Duration(milliseconds: 250));
      expect(ai.requests.map((r) => r.prompt), ['取消回归', '取消回归']);
      await controller.runs.stopGenerating(useGlobalMode: true);
      await tester.pumpAndSettle();
      expect(
        controller.history
            .messagesForContext(useGlobalMode: true)
            .where((m) => m.role == ChatRole.user),
        hasLength(1),
      );
    },
  );
  testWidgets(
    'AI stop finishes in fake time before delayed provider cleanup',
    (tester) async {
      final cleanup = Completer<void>();
      var cancellations = 0;
      final ai = _DelayedAi(
        onCancel: () {
          cancellations++;
          return cleanup.future;
        },
      );
      final controller = await _controller(MemoryConversationStore(), ai: ai);
      addTearDown(controller.dispose);
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      final response = controller.runs.sendPrompt('取消回归', useGlobalMode: true);
      var finished = false;
      response.then((_) => finished = true);
      await ai.started.future;
      ai.events.add(const BoardGameAiStreamEvent(delta: '保留部分内容'));
      await tester.pump(const Duration(milliseconds: 20));
      await controller.runs.stopGenerating(useGlobalMode: true);
      await tester.pump();
      expect(finished, isTrue);
      expect(cancellations, 1);
      expect(cleanup.isCompleted, isFalse);
      expect(controller.runs.isSendingForContext(useGlobalMode: true), isFalse);
      expect(
        controller.history.messagesForContext(useGlobalMode: true).last.text,
        '保留部分内容',
      );
      ai.events.add(const BoardGameAiStreamEvent(delta: '迟到输出'));
      await tester.pump();
      expect(
        controller.history.messagesForContext(useGlobalMode: true).last.text,
        '保留部分内容',
      );
      cleanup.complete();
      await tester.pump();
      await response;
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'AI normal stream close finishes without recancelling its source',
    (tester) async {
      var cancellations = 0;
      final ai = _DelayedAi(
        onCancel: () {
          cancellations++;
        },
      );
      final controller = await _controller(MemoryConversationStore(), ai: ai);
      addTearDown(controller.dispose);
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      var finished = false;
      final response = controller.runs.sendPrompt('完成回归', useGlobalMode: true);
      response.then((_) => finished = true);
      await ai.started.future;
      ai.events.add(
        BoardGameAiStreamEvent(
          answer: BoardGameAiAnswer(
            text: '完整回答',
            source: AnswerSource.generalAdvice,
          ),
          isDone: true,
        ),
      );
      unawaited(ai.events.close());
      await tester.pump();
      expect(finished, isTrue);
      expect(cancellations, 1);
      expect(
        controller.history.messagesForContext(useGlobalMode: true).last.text,
        '完整回答',
      );
      await response;
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  _uiTest('phone drawer switches scope and restores drafts at 320px', (
    tester,
  ) async {
    final store = MemoryConversationStore();
    final controller = await _controller(store);
    addTearDown(controller.dispose);
    controller.history.openGameAssistant('puerto-rico');
    await _submitQuestion(controller);
    final game = controller.history.selectedConversationId!;
    controller.history.openGlobalAssistant();
    await _submitQuestion(controller, useGlobalMode: true);
    await _mount(tester, controller, const Size(320, 700));
    await tester.enterText(find.byType(TextField).first, '通用草稿');
    await tester.tap(
      find.byKey(const ValueKey('assistant-conversations-trigger')),
    );
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('assistant-conversation-drawer'));
    expect(tester.getRect(panel).left, 12);
    expect(tester.getSize(panel).width, 274);
    await _capture(tester, 'phone-drawer');
    await tester.tap(find.byKey(ValueKey('assistant-conversation-$game')));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(controller.history.selectedConversationIsGlobal, isFalse);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    await tester.enterText(find.byType(TextField).first, '桌游草稿');
    await tester.tap(
      find.byKey(const ValueKey('assistant-conversations-trigger')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('assistant-conversation-global')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      '通用草稿',
    );
    await tester.tap(
      find.byKey(const ValueKey('assistant-conversations-trigger')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('assistant-new-conversation')));
    await tester.pumpAndSettle();
    expect(
      controller.history.selectedConversationId,
      startsWith('conversation:'),
    );
    expect(controller.history.selectedConversationIsGlobal, isTrue);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    expect(controller.history.conversations, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  _uiTest(
    'unsent workspace needs no record write and escape restores the page',
    (tester) async {
      final store = MemoryConversationStore();
      final controller = await _controller(store);
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await _mount(tester, controller, const Size(390, 844));
      store.fail = true;
      await tester.tap(
        find.byKey(const ValueKey('assistant-conversations-trigger')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('assistant-new-conversation')),
      );
      await tester.pumpAndSettle();
      expect(find.text(controller.copy.conversationSaveFailed), findsNothing);
      expect(controller.history.selectedConversationId, 'global');
      expect(controller.history.conversations, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('assistant-conversations-trigger')),
      );
      await tester.pumpAndSettle();
      store.fail = false;
      await tester.tap(
        find.byKey(const ValueKey('assistant-new-conversation')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-conversation-drawer')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('assistant-conversations-trigger')),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-conversation-drawer')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(720, 700),
    const Size(900, 800),
    const Size(1280, 800),
  ]) {
    _uiTest('desktop history fits scaled English text at $size', (
      tester,
    ) async {
      final controller = await _controller(MemoryConversationStore());
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      controller.history.openGameAssistant('puerto-rico');
      await controller.settings.setLanguage(AppLanguage.en);
      await _mount(tester, controller, size, desktop: true, textScale: 1.5);
      final trigger = find.byKey(
        const ValueKey('assistant-conversations-trigger'),
      );
      final sidebar = find.byKey(
        const ValueKey('desktop-conversation-sidebar'),
      );
      final drawer = find.byKey(
        const ValueKey('assistant-conversation-drawer'),
      );
      if (size.width < 980) {
        expect(sidebar, findsNothing);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(tester.getRect(drawer).right, lessThan(size.width));
        expect(tester.getRect(drawer).bottom, lessThan(size.height));
        expect(find.text('New chat'), findsOneWidget);
        for (final paragraph in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: drawer, matching: find.byType(RichText)),
        )) {
          expect(paragraph.didExceedMaxLines, isFalse);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(drawer, findsNothing);
      } else {
        expect(tester.getSize(sidebar).width, 260);
        expect(tester.getTopLeft(sidebar).dx, 0);
        expect(find.text('New chat'), findsOneWidget);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(sidebar, findsNothing);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(sidebar, findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  _uiTest(
    'workbench keeps the editor through panels, filters and window breakpoints',
    (tester) async {
      final controller = await _controller(MemoryConversationStore());
      addTearDown(controller.dispose);
      controller.history.openGameAssistant('puerto-rico');
      await _submitQuestion(controller);
      final gameChat = controller.history.selectedConversationId!;
      controller.history.openGlobalAssistant();
      await _submitQuestion(controller, useGlobalMode: true);
      final globalChat = controller.history.selectedConversationId!;
      await controller.settings.setLanguage(AppLanguage.en);
      await _mount(tester, controller, const Size(1440, 900), desktop: true);
      final sidebar = find.byKey(
        const ValueKey('desktop-conversation-sidebar'),
      );
      final inspector = find.byKey(
        const ValueKey('desktop-assistant-inspector'),
      );
      final inspectorToggle = find.byKey(
        const ValueKey('desktop-assistant-inspector-toggle'),
      );
      final draft = find.byKey(const ValueKey('assistant-draft'));
      final editable = find.descendant(
        of: draft,
        matching: find.byType(EditableText),
      );
      final editor = tester.state<EditableTextState>(editable);
      await tester.showKeyboard(draft);
      const composing = TextEditingValue(
        text: '草稿输入',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 2, end: 4),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pumpAndSettle();
      await tester.tap(inspectorToggle);
      await tester.pumpAndSettle();
      expect(inspector, findsOneWidget);
      expect(tester.widget<TextField>(draft).controller!.value, composing);
      await tester.tap(
        find.byKey(const ValueKey('assistant-conversations-trigger')),
      );
      await tester.pumpAndSettle();
      expect(sidebar, findsNothing);
      expect(tester.state<EditableTextState>(editable), same(editor));
      expect(tester.widget<TextField>(draft).controller!.value, composing);
      await tester.tap(
        find.byKey(const ValueKey('assistant-conversations-trigger')),
      );
      await tester.pumpAndSettle();

      final group = find.byKey(
        const ValueKey('desktop-conversation-group-game:puerto-rico'),
      );
      final gameRow = find.byKey(ValueKey('assistant-conversation-$gameChat'));
      await tester.tap(group);
      await tester.pumpAndSettle();
      expect(gameRow, findsNothing);
      final searchToggle = find.byKey(
        const ValueKey('desktop-conversation-search-toggle'),
      );
      await tester.tap(searchToggle);
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('desktop-conversation-search'));
      await tester.enterText(
        search,
        controller.games.firstWhere((g) => g.id == 'puerto-rico').title,
      );
      await tester.pumpAndSettle();
      expect(gameRow, findsOneWidget);
      expect(
        find.byKey(ValueKey('assistant-conversation-$globalChat')),
        findsNothing,
      );
      await tester.tap(draft);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(search, findsNothing);
      await tester.tap(group);
      await tester.pumpAndSettle();
      await tester.tap(gameRow);
      await tester.pumpAndSettle();
      expect(controller.history.selectedConversationId, gameChat);
      expect(inspector, findsOneWidget);
      expect(tester.getSize(inspector).width, 300);
      await tester.tap(inspectorToggle);
      await tester.pumpAndSettle();
      expect(inspector, findsNothing);
      expect(tester.state<EditableTextState>(editable), same(editor));
      await tester.tap(
        find.byKey(ValueKey('assistant-conversation-$globalChat')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(draft).controller!.text, composing.text);

      await tester.tap(gameRow);
      await tester.pumpAndSettle();
      expect(inspector, findsNothing);
      await tester.tap(
        find.byKey(ValueKey('assistant-conversation-$globalChat')),
      );
      await tester.pumpAndSettle();
      for (final width in [
        1280.0,
        1279.0,
        980.0,
        979.0,
        760.0,
        759.0,
        1280.0,
      ]) {
        await tester.binding.setSurfaceSize(Size(width, 800));
        await tester.pumpAndSettle();
        if (width >= 980) {
          expect(tester.getSize(sidebar).width, width >= 1280 ? 260 : 232);
        } else {
          expect(sidebar, findsNothing);
        }
        expect(inspectorToggle, width >= 760 ? findsOneWidget : findsNothing);
        expect(tester.state<EditableTextState>(editable), same(editor));
        expect(
          tester.widget<TextField>(draft).controller!.text,
          composing.text,
        );
        expect(tester.takeException(), isNull);
      }

      final historyCount = controller.history.conversations.length;
      await tester.tap(draft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(controller.history.selectedConversationId, isNot(globalChat));
      expect(controller.history.selectedConversation?.isDraft, isTrue);
      expect(controller.history.conversations.length, historyCount);
      expect(tester.takeException(), isNull);
    },
  );

  _uiTest(
    'historical answer exposes the source overview and handles unavailable documents',
    (tester) async {
      final now = DateTime.utc(2026);
      final chat = AiConversation(
        id: 'global',
        title: 'Source history',
        scope: AiConversationScope.global,
        createdAt: now,
        updatedAt: now,
        messages: [
          ChatMessage(
            id: 'question',
            role: ChatRole.user,
            text: 'Question',
            timestamp: now,
          ),
          ChatMessage(
            id: 'cited',
            role: ChatRole.assistant,
            text: 'First answer',
            timestamp: now,
            source: AnswerSource.rulebook,
            citations: const [
              RuleCitation(
                sourceType: 'file',
                sourceId: 'first',
                title: 'Setup',
                page: 3,
              ),
              RuleCitation(
                sourceType: 'file',
                sourceId: 'second',
                title: 'Turn order',
                page: 7,
                lineStart: 14,
                lineEnd: 19,
                section: 'Actions',
                quote: 'Resolve the action before drawing.',
              ),
            ],
          ),
          ChatMessage(
            id: 'latest',
            role: ChatRole.assistant,
            text: 'Latest answer',
            timestamp: now,
          ),
        ],
      );
      final store = MemoryConversationStore()
        ..value = jsonEncode({
          'version': 4,
          'selectedConversationId': chat.id,
          'conversations': {chat.id: chat.toMap()},
        });
      final controller = (await tester.runAsync(() async {
        final controller = await _controller(store);
        await controller.initialize();
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerDefaultId,
        );
        await controller.settings.setLanguage(AppLanguage.en);
        return controller;
      }))!;
      addTearDown(controller.dispose);
      await _mount(
        tester,
        controller,
        const Size(900, 800),
        desktop: true,
        textScale: 1.5,
      );
      final composer = find.byKey(const ValueKey('desktop-composer-box'));
      final initialComposer = tester.getRect(composer);
      final historicalActions = find.byKey(
        const ValueKey('desktop-message-actions-cited'),
      );
      final latestActions = find.byKey(
        const ValueKey('desktop-message-actions-latest'),
      );
      final inspector = find.byKey(
        const ValueKey('desktop-assistant-inspector'),
      );
      expect(tester.widget<AnimatedOpacity>(historicalActions).opacity, 0);
      expect(tester.widget<AnimatedOpacity>(latestActions).opacity, 1);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.text('First answer')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(historicalActions).opacity, 1);
      await mouse.moveTo(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(historicalActions).opacity, 0);
      await tester.tap(
        find.byKey(const ValueKey('desktop-message-source-cited')),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(composer), initialComposer);
      expect(tester.getRect(inspector).right, 900);
      expect(
        find.descendant(of: inspector, matching: find.text('Page 3')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final close = tester.widget<IconButton>(
        find.descendant(of: inspector, matching: find.byType(IconButton)).first,
      );
      expect(close.focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(inspector, findsNothing);
      await tester.tap(find.text('Turn order'));
      await tester.pumpAndSettle();
      expect(inspector, findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-rule-source-0')), findsNothing);
      final jumpedSource = find.byKey(const ValueKey('desktop-rule-source-1'));
      final jumpedSemantics = tester.widget<Semantics>(
        find.ancestor(of: jumpedSource, matching: find.byType(Semantics)).first,
      );
      expect(jumpedSemantics.properties.selected, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(inspector, findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('desktop-message-source-cited')),
      );
      await tester.pumpAndSettle();
      final source = find.byKey(const ValueKey('desktop-rule-source-1'));
      expect(
        find.descendant(
          of: source,
          matching: find.text('Page 7 · Lines 14–19 · Actions'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: source,
          matching: find.text('Resolve the action before drawing.'),
        ),
        findsOneWidget,
      );
      final cardSemantics = tester.widget<Semantics>(
        find.ancestor(of: source, matching: find.byType(Semantics)).first,
      );
      expect(cardSemantics.properties.selected, isFalse);
      await _capture(tester, 'desktop-rule-source-overlay');
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(inspector, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _uiTest(
    'workbench avoids duplicate triggers, keeps 3-column headers aligned under 2x text, satisfies contrast, and resets inspected message on send',
    (tester) async {
      double contrastRatio(Color a, Color b) {
        final l1 = a.computeLuminance();
        final l2 = b.computeLuminance();
        return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
      }

      final now = DateTime.utc(2026);
      final chat = AiConversation(
        id: 'game-chat',
        title: 'Puerto Rico',
        scope: AiConversationScope.game,
        gameId: 'puerto-rico',
        createdAt: now,
        updatedAt: now,
        messages: [
          ChatMessage(
            id: 'q1',
            role: ChatRole.user,
            text: 'First question',
            timestamp: now,
          ),
          ChatMessage(
            id: 'cited-old',
            role: ChatRole.assistant,
            text: 'Old cited answer',
            timestamp: now,
            source: AnswerSource.rulebook,
            citations: const [
              RuleCitation(
                sourceType: 'file',
                sourceId: 'old-rule',
                title: 'Old citation title',
                page: 2,
              ),
            ],
          ),
          ChatMessage(
            id: 'latest-plain',
            role: ChatRole.assistant,
            text: 'Latest answer',
            timestamp: now,
          ),
        ],
      );
      final store = MemoryConversationStore()
        ..value = jsonEncode({
          'version': 4,
          'selectedConversationId': chat.id,
          'conversations': {chat.id: chat.toMap()},
        });
      final controller = (await tester.runAsync(() async {
        final controller = await _controller(store);
        await controller.initialize();
        await controller.ai.saveAiApiConfig(
          controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
        );
        await controller.skins.equipSkin(
          SkinSlot.composer,
          SkinShopCatalog.composerDefaultId,
        );
        return controller;
      }))!;
      addTearDown(controller.dispose);

      // Verify single trigger, aligned 3-column headers at 2.0x text scale, and
      // contrast/hover theme tokens in light mode.
      await _mount(
        tester,
        controller,
        const Size(1440, 900),
        desktop: true,
        textScale: 2.0,
      );
      final sidebar = find.byKey(
        const ValueKey('desktop-conversation-sidebar'),
      );
      final inspector = find.byKey(
        const ValueKey('desktop-assistant-inspector'),
      );
      final trigger = find.byKey(
        const ValueKey('assistant-conversations-trigger'),
      );
      expect(sidebar, findsOneWidget);
      expect(inspector, findsOneWidget);
      expect(trigger, findsOneWidget);
      expect(find.descendant(of: sidebar, matching: trigger), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-conversation-sidebar-close')),
        findsNothing,
      );
      final composerElement = tester.element(
        find.byKey(const ValueKey('desktop-composer-box')),
      );
      final lightPalette = AppPalette.of(composerElement);
      final lightTheme = Theme.of(composerElement);
      expect(
        contrastRatio(lightPalette.primary, lightPalette.onPrimary),
        greaterThanOrEqualTo(4.5),
      );
      expect(lightTheme.hoverColor.a, greaterThan(0));
      expect(lightTheme.colorScheme.primary, lightPalette.primary);

      // Verify 3-column header seam alignment under 2.0x text scaling.
      final expectedHeader = assistantDesktopHeaderHeight(composerElement);
      expect(expectedHeader, greaterThan(52));
      final sidebarHeader = tester
          .widgetList<Container>(
            find.descendant(of: sidebar, matching: find.byType(Container)),
          )
          .first;
      final inspectorHeader = tester
          .widgetList<Container>(
            find.descendant(of: inspector, matching: find.byType(Container)),
          )
          .first;
      expect(sidebarHeader.constraints?.maxHeight, expectedHeader);
      expect(inspectorHeader.constraints?.maxHeight, expectedHeader);

      // Inspect old message, then send a new prompt and verify inspector resets
      // away from the old citation instead of staying stuck.
      await tester.tap(
        find.byKey(const ValueKey('desktop-message-source-cited-old')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: inspector,
          matching: find.text('Old citation title'),
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('assistant-draft')),
        '新的规则问题',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-composer-send')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: inspector,
          matching: find.text('Old citation title'),
        ),
        findsNothing,
      );

      // Verify dark Spatial Cinema palette contrast & high-contrast model pill.
      await tester.runAsync(
        () =>
            controller.settings.setColorScheme(ColorSchemeOption.spatialCinema),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            theme: AppTheme.buildTheme(controller.palette),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(highContrast: true, disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(body: DesktopAssistantPane()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final darkElement = tester.element(
        find.byKey(const ValueKey('desktop-composer-box')),
      );
      final darkPalette = AppPalette.of(darkElement);
      expect(
        contrastRatio(darkPalette.primary, darkPalette.onPrimary),
        greaterThanOrEqualTo(4.5),
      );
      final modelBox = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(const ValueKey('desktop-model-selector')),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final modelDeco = modelBox.decoration! as BoxDecoration;
      expect(modelDeco.color, Colors.transparent);
      expect(modelDeco.border, isNotNull);

      // Verify decorated skins (Fireside & FrostSnow) keep safe inner padding.
      await tester.runAsync(
        () => controller.skins.unlockSkin(SkinShopCatalog.composerFiresideId),
      );
      for (final skinId in [
        SkinShopCatalog.composerFiresideId,
        SkinShopCatalog.composerFrostSnowId,
      ]) {
        await tester.runAsync(
          () => controller.skins.equipSkin(SkinSlot.composer, skinId),
        );
        await tester.pumpAndSettle();
        expect(controller.skins.equippedSkinIdFor(SkinSlot.composer), skinId);
        final box = tester.getRect(
          find.byKey(const ValueKey('desktop-composer-box')),
        );
        final send = tester.getRect(
          find.byKey(const ValueKey('desktop-composer-send')),
        );
        expect(box.right - send.right, greaterThanOrEqualTo(16));
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final language in [AppLanguage.zhHans, AppLanguage.en]) {
    _uiTest('compact assistant draft and picker adapt in $language', (
      tester,
    ) async {
      final controller = await _controller(MemoryConversationStore());
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await controller.settings.setLanguage(language);
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await _mount(tester, controller, const Size(390, 844));
      await _capture(tester, 'assistant-compact-${language.name}');
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('assistant-prompt-0')),
          matching: find.byType(InkWell),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.history.selectedConversation!.messages, isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('assistant-draft')))
            .controller!
            .text,
        isNotEmpty,
      );
      tester.view.viewInsets = FakeViewPadding(
        bottom: 180 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-model-selector')));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('desktop-model-picker-panel'));
      expect(panel, findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-reasoning-option-none')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('desktop-reasoning-option-automatic')),
        findsNothing,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('desktop-reasoning-option-high')),
      );
      await tester.tap(
        find.byKey(const ValueKey('desktop-reasoning-option-high')),
      );
      await tester.pumpAndSettle();
      expect(controller.ai.aiApiConfig.reasoningEffort, AiReasoningEffort.high);
      await tester.ensureVisible(
        find.byKey(const ValueKey('assistant-service-tier-fast')),
      );
      await tester.tap(
        find.byKey(const ValueKey('assistant-service-tier-fast')),
      );
      await tester.pumpAndSettle();
      expect(controller.ai.aiApiConfig.responseSpeed, AiResponseSpeed.fast);
      tester.view.viewInsets = FakeViewPadding(
        bottom: 300 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final rect = tester.getRect(panel);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(390));
      expect(rect.bottom, lessThanOrEqualTo(544));
      await tester.binding.setSurfaceSize(const Size(320, 600));
      await tester.pumpAndSettle();
      expect(tester.getRect(panel).right, lessThanOrEqualTo(320));
      expect(tester.getRect(panel).bottom, lessThanOrEqualTo(300));
      expect(tester.takeException(), isNull);
    });
  }

  _uiTest(
    'shared composer stops a real pending stream and keeps partial text',
    (tester) async {
      final ai = _DelayedAi(honorAbort: true);
      final controller = await _controller(MemoryConversationStore(), ai: ai);
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await _mount(tester, controller, const Size(390, 844));
      await tester.enterText(
        find.byKey(const ValueKey('assistant-draft')),
        '回合顺序是什么？',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('assistant-composer-send')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(ai.started.isCompleted, isTrue);
      expect(controller.runs.isSendingForContext(useGlobalMode: true), isTrue);
      ai.events.add(const BoardGameAiStreamEvent(delta: '这是部分答案'));
      await tester.pump(const Duration(milliseconds: 250));
      await _capture(tester, 'assistant-compact-stream');
      await tester.tap(find.byKey(const ValueKey('assistant-composer-send')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(controller.runs.isSendingForContext(useGlobalMode: true), isFalse);
      expect(
        controller.history.messagesForContext(useGlobalMode: true).last.text,
        contains('这是部分答案'),
      );
      await ai.events.close();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  _uiTest(
    'compact header anchor opens context menu and renders cleanly across widths and high contrast',
    (tester) async {
      final controller = await _controller(MemoryConversationStore());
      addTearDown(controller.dispose);
      controller.history.openGlobalAssistant();
      await _submitQuestion(controller, useGlobalMode: true);
      for (final (size, highContrast) in const [
        (Size(320, 640), false),
        (Size(390, 844), false),
        (Size(430, 932), true),
      ]) {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              key: UniqueKey(),
              theme: AppTheme.buildTheme(controller.palette),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  highContrast: highContrast,
                  disableAnimations: highContrast,
                ),
                child: child!,
              ),
              home: AssistantChatScreen(useGlobalMode: true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final anchor = find.byKey(
          const ValueKey('assistant-header-scope-anchor'),
        );
        expect(anchor, findsOneWidget);
        final fade = find.byKey(const ValueKey('assistant-header-fade'));
        expect(fade, findsOneWidget);
        expect(tester.getSize(fade).height, greaterThanOrEqualTo(90));
        final anchorRect = tester.getRect(anchor);
        expect(anchorRect.left, greaterThanOrEqualTo(0));
        expect(anchorRect.right, lessThanOrEqualTo(size.width));
        await tester.tap(anchor);
        await tester.pumpAndSettle();
        final menu = find.byKey(const ValueKey('assistant-context-menu'));
        expect(menu, findsOneWidget);
        expect(tester.getRect(menu).top, greaterThanOrEqualTo(0));
        expect(tester.getRect(menu).right, lessThanOrEqualTo(size.width));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );
}

Future<void> _mount(
  WidgetTester tester,
  ProviderContainer controller,
  Size size, {
  bool desktop = false,
  double textScale = 1.25,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('conversation-capture'),
      child: UncontrolledProviderScope(
        container: controller,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: desktop
              ? buildDesktopTheme()
              : AppTheme.buildTheme(controller.palette),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: desktop
              ? Scaffold(body: DesktopAssistantPane())
              : AssistantChatScreen(useGlobalMode: true),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  final output = Platform.environment['CONVERSATION_UI_CAPTURE_DIR'];
  if (output == null) return;
  final context = tester.element(find.byType(Scaffold).first);
  final providers = tester
      .widgetList<Image>(find.byType(Image))
      .map((image) => image.image)
      .toList();
  await tester.runAsync(() async {
    await Future.wait(
      providers.map((provider) => precacheImage(provider, context)),
    );
  });
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('conversation-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ImageByteFormat.png);
    await Directory(output).create(recursive: true);
    await File('$output/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<ProviderContainer> _controller(
  MemoryConversationStore store, {
  AiService? ai,
  SilentTts? tts,
}) async {
  final controller = _buildController(store, ai: ai, tts: tts);
  await controller.catalog.reloadGames();
  return controller;
}

Future<void> _submitQuestion(
  ProviderContainer controller, {
  bool useGlobalMode = false,
}) async {
  await controller.ai.saveAiApiConfig(
    controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
  );
  await controller.runs.sendPrompt('已发送的问题', useGlobalMode: useGlobalMode);
}

MemoryConversationStore _usedConversationStore() {
  final now = DateTime.utc(2026);
  final conversation = AiConversation(
    id: 'global',
    title: '已有对话',
    scope: AiConversationScope.global,
    createdAt: now,
    updatedAt: now,
    messages: [
      ChatMessage(
        id: 'existing-user',
        role: ChatRole.user,
        text: '原有问题',
        timestamp: now,
      ),
    ],
  );
  return MemoryConversationStore()
    ..value = jsonEncode({
      'version': 4,
      'selectedConversationId': 'global',
      'conversations': {'global': conversation.toMap()},
    });
}

ProviderContainer _buildController(
  MemoryConversationStore store, {
  AiService? ai,
  SilentTts? tts,
}) => createTestWorkspace(
  preferencesService: PreferencesService(),
  aiService: ai ?? _ImmediateAi(),
  gameManifestService: FixtureGameManifestService(),
  remoteAssetService: OfflineAssets(),
  speechService: SpeechService(),
  ttsService: tts ?? SilentTts(),
  conversationStore: store,
);

void _answer(StreamController<BoardGameAiStreamEvent> events, String text) {
  events.add(
    BoardGameAiStreamEvent(
      answer: BoardGameAiAnswer(text: text, source: AnswerSource.generalAdvice),
      isDone: true,
    ),
  );
  unawaited(events.close());
}

class _HeldTts extends SilentTts {
  final ended = Completer<void>();
  int stops = 0;
  @override
  bool get isAvailable => true;
  @override
  Future<void> speak(String text) => ended.future;
  @override
  Future<void> stop() async {
    stops++;
    if (!ended.isCompleted) ended.complete();
  }
}

class _RecordingTts extends SilentTts {
  final spoken = <String>[];
  @override
  bool get isAvailable => true;
  @override
  Future<void> speak(String text) async {
    spoken.add(text);
  }
}

class _GatedStore extends MemoryConversationStore {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> save(String payload) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    await super.save(payload);
  }
}

class _UnusedAi extends Fake implements AiService {
  @override
  void dispose() {}
}

class _ImmediateAi extends _UnusedAi {
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) => Stream.value(
    BoardGameAiStreamEvent(
      answer: BoardGameAiAnswer(
        text: '已完成的回答',
        source: AnswerSource.generalAdvice,
      ),
      isDone: true,
    ),
  );
}

class _DelayedAi extends _UnusedAi {
  _DelayedAi({this.honorAbort = false, FutureOr<void> Function()? onCancel})
    : events = StreamController<BoardGameAiStreamEvent>(onCancel: onCancel);
  final bool honorAbort;
  final StreamController<BoardGameAiStreamEvent> events;
  final started = Completer<void>();
  String? requestedConversationId;
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) {
    requestedConversationId = conversationId;
    if (honorAbort && abortTrigger != null) {
      unawaited(
        abortTrigger.then((_) async {
          if (!events.isClosed) await events.close();
        }),
      );
    }
    if (!started.isCompleted) started.complete();
    return events.stream;
  }
}
