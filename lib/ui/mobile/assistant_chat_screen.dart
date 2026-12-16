import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/workspace_lifecycle.dart';
import '../../features/assistant/services/citation_text_sanitizer.dart';
import '../../features/assistant/state/ai_run_provider.dart';
import '../../features/assistant/state/assistant_turn_diagnostics.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/assistant/state/voice_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/documents/document_viewer_launcher.dart';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantConversationActions,
        AssistantHeaderTitle,
        AssistantScrollToBottomButton,
        AssistantScrollFollowController,
        AssistantVectorIcon,
        AssistantVectorGlyph,
        AssistantHeaderPressFeedback;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_palette.dart';
import '../../features/assistant/models/chat_message.dart';
import '../shared/assistant/ai_run_activity.dart';
import '../shared/assistant/assistant_context_menu.dart';
import '../shared/assistant/assistant_presentation.dart';
import '../shared/assistant/assistant_theme.dart';
import '../shared/assistant/assistant_workspace.dart';
import '../shared/assistant/conversation_drawer.dart';
import '../shared/assistant/conversation_save_notice.dart';
import '../shared/assistant/message_bubble.dart';
import '../shared/assistant/sky_scene.dart';

class AssistantChatScreen extends ConsumerStatefulWidget {
  const AssistantChatScreen({
    super.key,
    this.initialDraft,
    this.customTitle,
    this.useGlobalMode = false,
    this.keyboardVisible,
  });

  final String? initialDraft;
  final String? customTitle;
  final bool useGlobalMode;
  final bool? keyboardVisible;

  @override
  ConsumerState<AssistantChatScreen> createState() =>
      _AssistantChatScreenState();
}

class _AssistantChatScreenState extends ConsumerState<AssistantChatScreen>
    with AssistantWorkspace<AssistantChatScreen> {
  bool _showMessageTimes = false;
  Timer? _messageTimeVisibilityTimer;

  @override
  Future<void> presentDocument(AssistantDocumentReference reference) async {
    await DocumentViewerLauncher.open(
      context,

      document: reference.document,
      title: reference.title,
      target: reference.target,
    );
  }

  @override
  bool get useGlobalMode =>
      ref.read(conversationListProvider).selectedConversation?.isGlobal ??
      widget.useGlobalMode;

  @override
  String? get initialDraft => widget.initialDraft;

  @override
  void dispose() {
    _messageTimeVisibilityTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    watchAssistantState();
    ref.watch(appLanguageProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(selectedGameProvider);
    ref.watch(workspaceIdentityUnavailableProvider);
    return AssistantBackdrop(builder: _chat);
  }

  Widget _chat(BuildContext context) {
    if (ref.read(workspaceIdentityUnavailableProvider) ||
        (widget.useGlobalMode &&
            ref.read(conversationListProvider).selectedConversation == null)) {
      return assistantLoading();
    }
    final backdrop = AssistantBackdrop.active(context);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final palette = AppPalette.of(context);
    final canGoBack = ModalRoute.of(context)?.canPop ?? false;
    final double topSafeInset = MediaQuery.paddingOf(context).top;
    final double headerInset = topSafeInset + 78;
    final showRuleSearchNotice = ref
        .read(conversationListProvider)
        .hasRuleContext(useGlobalMode: useGlobalMode);
    final String? scopedGameTitle =
        !useGlobalMode && ref.read(catalogSnapshotProvider).isNotEmpty
        ? ref
              .read(catalogSnapshotProvider)
              .where(
                (g) =>
                    g.id ==
                    ref
                        .read(conversationListProvider)
                        .selectedConversation
                        ?.gameId,
              )
              .firstOrNull
              ?.title
        : null;
    final String headerTitle =
        scopedGameTitle ?? copy.localized('桌游助手', 'Assistant');
    final String headerBadge = useGlobalMode
        ? (ref.read(conversationListProvider).globalUseCurrentGameKnowledge &&
                  ref.read(catalogSnapshotProvider).isNotEmpty
              ? ref.read(selectedGameProvider).title
              : copy.conversationGeneral)
        : copy.modeLabel(
            ref
                .read(conversationListProvider)
                .chatAnswerMode(useGlobalMode: useGlobalMode)
                .code,
          );
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Widget conversationsTrigger = AssistantHeaderPressFeedback(
      child: IconButton(
        key: const ValueKey('assistant-conversations-trigger'),
        tooltip: copy.openConversations,
        onPressed: () => showConversationDrawer(context),
        style: IconButton.styleFrom(
          minimumSize: const Size.square(48),
          maximumSize: const Size.square(48),
          padding: EdgeInsets.zero,
          hoverColor: palette.textPrimary.withValues(
            alpha: isDark ? 0.08 : 0.05,
          ),
          highlightColor: palette.textPrimary.withValues(
            alpha: isDark ? 0.12 : 0.08,
          ),
        ),
        icon: AssistantVectorIcon(
          glyph: AssistantVectorGlyph.menu,
          size: 22,
          color: palette.textPrimary,
        ),
      ),
    );

    return Scaffold(
      backgroundColor: backdrop ? Colors.transparent : null,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        toolbarHeight: 60,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        centerTitle: true,
        leadingWidth: canGoBack ? 100 : 56,
        titleSpacing: 4,
        leading: Padding(
          padding: EdgeInsets.only(left: canGoBack ? 2 : 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (canGoBack)
                BackButton(
                  key: const ValueKey('assistant-header-back'),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              conversationsTrigger,
            ],
          ),
        ),
        title: Builder(
          builder: (anchorContext) => AssistantHeaderTitle(
            appearance: palette.assistantAppearance,
            title: headerTitle,
            badge: headerBadge,
            compact: screenWidth < 360 || (canGoBack && useGlobalMode),
            tooltip: copy.assistantContextTitle,
            onTap: () => showBoardAnswerSettings(
              anchorContext,
              useGlobalMode: useGlobalMode,
            ),
          ),
        ),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: AssistantConversationActions(
              appearance: palette.assistantAppearance,
              copy: copy.assistantCopy,
              title:
                  ref
                      .read(conversationListProvider)
                      .selectedConversation
                      ?.title ??
                  widget.customTitle ??
                  copy.globalAiTitle,
              creating: session.creating,
              onCreate: createConversation,
              onFind:
                  ref
                      .read(conversationListProvider)
                      .messagesForContext(useGlobalMode: useGlobalMode)
                      .isEmpty
                  ? null
                  : () => unawaited(findInConversation()),
              onDelete:
                  ref
                              .read(conversationListProvider)
                              .selectedConversation
                              ?.isDraft !=
                          false ||
                      session.changing
                  ? null
                  : () => unawaited(deleteConversation()),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: screenWidth >= 980 ? 960 : double.infinity,
            ),
            child: AssistantChatBody(
              alignment: CrossAxisAlignment.center,
              header: [
                if (showRuleSearchNotice)
                  Padding(
                    padding: EdgeInsets.fromLTRB(18, topSafeInset + 72, 18, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AssistantRuleSearchNotice(copy: copy),
                    ),
                  ),
              ],
              transcript: [
                Consumer(
                  builder: (context, ref, _) {
                    final messages = ref.watch(
                      conversationMessagesProvider(_conversationContextKey),
                    );
                    final run = watchTranscript(ref, _conversationContextKey);
                    return _MessageList(
                      messages: messages,
                      scrollController: scrollController,
                      onRetry: retry,
                      onQuickPrompt: usePrompt,
                      onCopy: _copyAssistantAnswer,
                      useGlobalMode: useGlobalMode,
                      showMessageTimes: _showMessageTimes,
                      onMessageTap: _showMessageTimesTemporarily,
                      runContextKey: _conversationContextKey,
                      run: run,
                      onRunExpandedChanged: (bool expanded) => ref
                          .read(aiRunControllerProvider)
                          .setAiRunExpandedForContext(
                            useGlobalMode: useGlobalMode,
                            expanded: expanded,
                          ),
                      animateMessage: knownMessages.add,
                      messageKeys: messageKeys,
                      highlightedId: searchHighlight,
                      headerInset: showRuleSearchNotice ? 12 : headerInset + 6,
                      scrollFollow: scrollFollow,
                      onReferenceTap: openAssistantReference,
                    );
                  },
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: showRuleSearchNotice ? 22 : topSafeInset + 98,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: const ValueKey('assistant-header-fade'),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: backdrop
                              ? [
                                  palette.surface.withValues(alpha: .5),
                                  palette.surface.withValues(alpha: 0),
                                ]
                              : showRuleSearchNotice
                              ? <Color>[
                                  palette.pageBackground,
                                  palette.pageBackground.withValues(alpha: 0),
                                ]
                              : <Color>[
                                  palette.pageBackground,
                                  palette.pageBackground.withValues(
                                    alpha: 0.99,
                                  ),
                                  palette.pageBackground.withValues(
                                    alpha: 0.94,
                                  ),
                                  palette.pageBackground.withValues(
                                    alpha: 0.68,
                                  ),
                                  palette.pageBackground.withValues(
                                    alpha: 0.24,
                                  ),
                                  palette.pageBackground.withValues(alpha: 0),
                                ],
                          stops: backdrop || showRuleSearchNotice
                              ? const <double>[0, 1]
                              : const <double>[0, 0.48, 0.62, 0.76, 0.89, 1],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 8,
                  child: Center(
                    child: AssistantScrollToBottomButton(
                      appearance: palette.assistantAppearance,
                      visible: scrollFollow.showJumpToBottom,
                      tooltip: scrollFollow.hasNewContent
                          ? '${copy.desktopJumpToBottom} · ${copy.aiNewMessages}'
                          : copy.desktopJumpToBottom,
                      onPressed: scrollFollow.followLatest,
                    ),
                  ),
                ),
                if (openingReference)
                  Positioned(
                    left: 18,
                    right: 18,
                    top: showRuleSearchNotice ? 0 : headerInset + 4,
                    child: Semantics(
                      label: copy.localized('正在打开规则资料', 'Opening source'),
                      child: const LinearProgressIndicator(minHeight: 2),
                    ),
                  ),
              ],
              footer: [
                ConversationSaveNotice(),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    screenWidth >= 720 ? 28 : 16,
                    8,
                    screenWidth >= 720 ? 28 : 16,
                    12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (ref.read(voiceControllerProvider).isListening)
                        recordingBanner(context, desktop: false),
                      AssistantComposer(
                        textController: draftController,
                        key: composerKey,
                        useGlobalMode: useGlobalMode,
                        onSend: send,
                        onMicTap: toggleListening,
                        keyboardVisible:
                            widget.keyboardVisible ??
                            MediaQuery.viewInsetsOf(context).bottom > 0,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String get _conversationContextKey =>
      ref.read(conversationListProvider).selectedConversationId ??
      (useGlobalMode
          ? 'global'
          : 'game:${ref.read(conversationListProvider).assistantGame.id}');

  Future<void> _copyAssistantAnswer(String text) async {
    final String value = sanitizeAssistantCitationText(text).trim();
    if (value.isEmpty) {
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: value));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ref
                  .read(appSettingsProvider.notifier)
                  .copy
                  .localized('复制失败，请重试', 'Could not copy. Try again.'),
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ref.read(appSettingsProvider.notifier).copy.answerCopied,
          ),
        ),
      );
  }

  void _showMessageTimesTemporarily() {
    _messageTimeVisibilityTimer?.cancel();
    if (!mounted) {
      return;
    }
    if (_showMessageTimes) {
      setState(() {
        _showMessageTimes = false;
      });
      _messageTimeVisibilityTimer = null;
      return;
    }
    setState(() {
      _showMessageTimes = true;
    });
    _messageTimeVisibilityTimer = Timer(const Duration(seconds: 4), () {
      _messageTimeVisibilityTimer = null;
      if (!mounted) {
        return;
      }
      setState(() {
        _showMessageTimes = false;
      });
    });
  }
}

class _MessageList extends ConsumerWidget {
  const _MessageList({
    required this.messages,
    required this.scrollController,
    required this.onRetry,
    required this.onQuickPrompt,
    required this.onCopy,
    required this.useGlobalMode,
    required this.showMessageTimes,
    required this.onMessageTap,
    required this.runContextKey,
    required this.run,
    required this.onRunExpandedChanged,
    required this.animateMessage,
    required this.messageKeys,
    required this.highlightedId,
    required this.headerInset,
    required this.scrollFollow,
    required this.onReferenceTap,
  });

  final List<ChatMessage> messages;
  final ScrollController scrollController;
  final ValueChanged<ChatMessage> onRetry;
  final Future<void> Function(String prompt) onQuickPrompt;
  final Future<void> Function(String text) onCopy;
  final bool useGlobalMode;
  final bool showMessageTimes;
  final VoidCallback onMessageTap;
  final String runContextKey;
  final AiRunView run;
  final ValueChanged<bool> onRunExpandedChanged;
  final bool Function(String id) animateMessage;
  final Map<String, GlobalKey> messageKeys;
  final String? highlightedId;
  final double headerInset;
  final AssistantScrollFollowController scrollFollow;
  final Future<void> Function(ChatMessage, int) onReferenceTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);
    ref.watch(conversationListProvider);
    ref.watch(voiceControllerProvider);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final runEvents = run.events;
    final bool showRun =
        run.isSending || runEvents.isNotEmpty || run.runStatus != null;
    final int lastAssistantIndex = messages.lastIndexWhere(
      (ChatMessage message) => message.role == ChatRole.assistant,
    );
    return AssistantConversationTransition(
      positioning: scrollFollow.isPositioning,
      identity: runContextKey,
      onMetricsNotification: scrollFollow.handleMetricsNotification,
      onScrollNotification: scrollFollow.handleScrollNotification,
      compact: MediaQuery.sizeOf(context).width < 760,
      showWelcome: messages.isEmpty && !showRun,
      welcome: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, headerInset + 12, 20, 28),
              child: AssistantWelcome(
                copy: copy,
                compact: constraints.maxHeight - headerInset < 320,
                gameTitle:
                    !useGlobalMode ||
                        ref
                            .read(conversationListProvider)
                            .globalUseCurrentGameKnowledge
                    ? ref.read(conversationListProvider).assistantGame.title
                    : null,
                onPrompt: (prompt) => onQuickPrompt(prompt),
              ),
            ),
          ),
        ),
      ),
      messages: ListView.builder(
        key: ValueKey('assistant-message-list-$runContextKey'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(18, headerInset + 4, 18, 16),
        itemCount:
            messages.length + (showRun && lastAssistantIndex < 0 ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == messages.length) {
            return AiRunActivity(
              events: runEvents,
              isRunning: run.isSending,
              isStopping: run.isStopping,
              runStatus: run.runStatus,
              localTurnId: run.localTurnId,
              startedAt: run.startedAt,
              completedAt: run.completedAt,
              startedMonotonic: run.startedMonotonic,
              frozenElapsed: run.frozenElapsed,
              hasVisibleBody: false,
              clock: ref.read(assistantClockProvider),
              palette: AppPalette.of(context),
              copy: copy,
              contextKey: runContextKey,
              initialExpanded: run.runExpanded,
              onExpandedChanged: onRunExpandedChanged,
            );
          }
          final message = messages[index];
          final bool targetHasBody =
              message.role == ChatRole.assistant &&
              sanitizeAssistantCitationText(message.text).trim().isNotEmpty;
          return Column(
            key: ValueKey('$runContextKey:${message.id}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showRun && index == lastAssistantIndex)
                AiRunActivity(
                  events: runEvents,
                  isRunning: run.isSending,
                  isStopping: run.isStopping,
                  runStatus: run.runStatus,
                  localTurnId: run.localTurnId,
                  startedAt: run.startedAt,
                  completedAt: run.completedAt,
                  startedMonotonic: run.startedMonotonic,
                  frozenElapsed: run.frozenElapsed,
                  hasVisibleBody: targetHasBody,
                  onRetry: message.canRetry ? () => onRetry(message) : null,
                  clock: ref.read(assistantClockProvider),
                  palette: AppPalette.of(context),
                  copy: copy,
                  contextKey: runContextKey,
                  initialExpanded: run.runExpanded,
                  onExpandedChanged: onRunExpandedChanged,
                ),
              assistantMessageRow(
                conversationId: runContextKey,
                message: message,
                showRun: showRun,
                builder: (message) => AssistantMessageEntrance(
                  key: ValueKey('$runContextKey:${message.id}'),
                  animate: animateMessage(message.id),
                  highlightColor: highlightedId == message.id
                      ? AppPalette.of(context).primary.withValues(alpha: .10)
                      : null,
                  anchorKey: messageKeys.putIfAbsent(message.id, GlobalKey.new),
                  child: MessageBubble(
                    message: message,
                    onReferenceTap: (reference) =>
                        onReferenceTap(message, reference),
                    palette: AppPalette.of(context),
                    copy: copy,
                    showAssistantAvatar: false,
                    onSpeak:
                        message.role == ChatRole.assistant &&
                            ref
                                .read(voiceControllerProvider)
                                .voiceReplyAvailable
                        ? () => ref
                              .read(voiceControllerProvider)
                              .toggleSpeech(message)
                        : null,
                    speaking: ref
                        .read(voiceControllerProvider)
                        .isSpeakingMessage(message.id),
                    speakTooltip:
                        ref
                            .read(voiceControllerProvider)
                            .isSpeakingMessage(message.id)
                        ? ref
                              .read(appSettingsProvider.notifier)
                              .copy
                              .localized('停止朗读', 'Stop speaking')
                        : ref
                              .read(appSettingsProvider.notifier)
                              .copy
                              .speakAgain,
                    onCopy:
                        message.role == ChatRole.assistant &&
                            !message.isStreaming &&
                            !message.isFailed
                        ? () => onCopy(message.text)
                        : null,
                    copyTooltip: copy.copyAnswer,
                    onRetry: message.canRetry ? () => onRetry(message) : null,
                    retryTooltip: copy.retry,
                    showTimestamp: showMessageTimes,
                    onTap: onMessageTap,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
