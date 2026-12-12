import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/theme/app_motion.dart';
import 'package:flutter/services.dart';
import '../shared/app_modals.dart';

import '../../features/assistant/models/ai_run.dart';
import '../../features/assistant/models/assistant_mode.dart';
import '../../features/assistant/models/chat_message.dart';
import '../../app/state/app_controller.dart';
import '../../core/theme/app_palette.dart';
import '../shared/assistant/ai_run_activity.dart';
import '../shared/assistant/assistant_context_menu.dart';
import '../shared/assistant/assistant_presentation.dart';
import '../shared/assistant/sky_scene.dart';
import '../shared/assistant/assistant_view_state.dart';
import '../shared/assistant/conversation_drawer.dart';
import '../shared/assistant/message_bubble.dart';
import '../shared/assistant/conversation_search_dialog.dart';
import '../shared/assistant/assistant_toolbar_icon.dart';
import '../shared/assistant/conversation_actions.dart';
import '../shared/assistant/scroll_to_bottom_button.dart';
import '../shared/assistant/assistant_scroll_follow_controller.dart';
import '../shared/assistant/assistant_dictation_session.dart';
import '../shared/assistant/assistant_reference.dart';
import '../shared/documents/document_viewer_launcher.dart';
import '../shared/assistant/conversation_save_notice.dart';

class AssistantChatScreen extends StatefulWidget {
  const AssistantChatScreen({
    super.key,
    required this.controller,
    this.initialDraft,
    this.customTitle,
    this.useGlobalMode = false,
    this.keyboardVisible,
  });

  final AppController controller;
  final String? initialDraft;
  final String? customTitle;
  final bool useGlobalMode;
  final bool? keyboardVisible;

  @override
  State<AssistantChatScreen> createState() => _AssistantChatScreenState();
}

class _AssistantChatScreenState extends State<AssistantChatScreen> {
  late final TextEditingController _textController;
  late final ScrollController _scrollController;
  late final AssistantDictationSession _dictation;
  bool _showMessageTimes = false;
  late final AssistantScrollFollowController _scrollFollow;
  String? _lastScrollContextKey;
  final Map<String, double> _scrollOffsets = <String, double>{};
  final Map<String, String> _drafts = <String, String>{};
  Timer? _messageTimeVisibilityTimer;
  final _composerKey = GlobalKey<AssistantComposerState>();
  bool _creating = false;
  bool _openingReference = false;
  final Set<String> _knownMessages = {};
  final Map<String, GlobalKey> _messageKeys = {};
  Timer? _searchHighlightTimer;
  String? _searchHighlight;
  bool _changingConversation = false;
  PageStorageBucket? _viewBucket;
  bool _restoredView = false;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialDraft ?? '');
    _scrollController = ScrollController();
    _dictation = AssistantDictationSession(
      controller: widget.controller,
      draft: _textController,
    );
    _scrollFollow = AssistantScrollFollowController(
      scrollController: _scrollController,
      animationDuration: () => AppMotion.duration(context, AppMotion.content),
    );
    _textController.addListener(_onDraftChanged);
    final selectedConversation = widget.controller.selectedConversation;
    if (widget.useGlobalMode) {
      if (selectedConversation?.isGlobal != true) {
        widget.controller.openGlobalAssistant();
      }
    } else if (widget.controller.hasGames &&
        (selectedConversation?.isGlobal == true ||
            selectedConversation?.gameId !=
                widget.controller.selectedGame.id)) {
      widget.controller.openGameAssistant(widget.controller.selectedGame.id);
    }
    _rememberCurrentMessages();
    widget.controller.addListener(_onControllerChanged);
    widget.controller.assistantContentChanges.addListener(
      _handleContentChanged,
    );
    _lastScrollContextKey = _conversationContextKey;
    _scrollFollow.addListener(_onScrollFollowChanged);
    _scheduleInitialScrollToBottom();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewBucket = PageStorage.maybeOf(context);
    if (_restoredView) return;
    _restoredView = true;
    final saved = _viewBucket?.readState(
      context,
      identifier: widget.controller,
    );
    if (saved is AssistantViewState) {
      _drafts.addAll(saved.drafts);
      _scrollOffsets.addAll(saved.offsets);
      _textController.text =
          widget.initialDraft ?? _drafts[_conversationContextKey] ?? '';
    }
  }

  @override
  void dispose() {
    widget.controller.stopSpeaking();
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.assistantContentChanges.removeListener(
      _handleContentChanged,
    );
    _scrollFollow.removeListener(_onScrollFollowChanged);
    _dictation.dispose();
    _scrollFollow.dispose();
    _saveScrollPosition();
    _drafts[_lastScrollContextKey ?? _conversationContextKey] =
        _textController.text;
    _viewBucket?.writeState(
      context,
      AssistantViewState(drafts: _drafts, offsets: _scrollOffsets),
      identifier: widget.controller,
    );
    _textController.removeListener(_onDraftChanged);
    _textController.dispose();
    _scrollController.dispose();
    _messageTimeVisibilityTimer?.cancel();
    _searchHighlightTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AssistantBackdrop(controller: widget.controller, builder: _chat);

  Widget _chat(BuildContext context) {
    final backdrop = AssistantBackdrop.active(context);
    final controller = widget.controller;
    final copy = controller.copy;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final palette = AppPalette.of(context);
    final canGoBack = ModalRoute.of(context)?.canPop ?? false;
    final double topSafeInset = MediaQuery.paddingOf(context).top;
    final double headerInset = topSafeInset + 78;
    final showRuleSearchNotice = controller.usesIndexedRulesForContext(
      useGlobalMode: _useGlobalMode,
    );
    final String? scopedGameTitle = !_useGlobalMode && controller.hasGames
        ? controller.games
              .where((g) => g.id == controller.selectedConversation?.gameId)
              .firstOrNull
              ?.title
        : null;
    final String headerTitle =
        scopedGameTitle ?? copy.localized('桌游助手', 'Assistant');
    final String? headerBadge = _useGlobalMode
        ? (controller.globalUseCurrentGameKnowledge && controller.hasGames
              ? controller.selectedGame.title
              : copy.conversationGeneral)
        : null;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Widget conversationsTrigger = AssistantHeaderPressFeedback(
      child: IconButton(
        key: const ValueKey('assistant-conversations-trigger'),
        tooltip: copy.openConversations,
        onPressed: () =>
            showConversationDrawer(context, controller: controller),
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
        icon: AssistantToolbarIcon(
          asset: 'assets/mobile/assistant/menu.png',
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
          builder: (anchorContext) => _AssistantHeaderAnchor(
            title: headerTitle,
            badge: headerBadge,
            compact: screenWidth < 360 || canGoBack,
            tooltip: copy.assistantContextTitle,
            onTap: () => showAssistantContextMenu(
              anchorContext,
              controller,
              useGlobalMode: _useGlobalMode,
            ),
          ),
        ),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: AssistantConversationActions(
              copy: copy,
              title:
                  controller.selectedConversation?.title ??
                  widget.customTitle ??
                  copy.globalAiTitle,
              creating: _creating,
              onCreate: _createConversation,
              onFind:
                  controller
                      .messagesForContext(useGlobalMode: _useGlobalMode)
                      .isEmpty
                  ? null
                  : () => unawaited(_findInConversation()),
              onDelete:
                  controller.selectedConversation?.isDraft != false ||
                      _changingConversation
                  ? null
                  : () => unawaited(_deleteConversation()),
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
            child: Column(
              children: <Widget>[
                if (showRuleSearchNotice)
                  Padding(
                    padding: EdgeInsets.fromLTRB(18, topSafeInset + 72, 18, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AssistantRuleSearchNotice(copy: copy),
                    ),
                  ),
                Expanded(
                  child: Stack(
                    children: <Widget>[
                      AnimatedBuilder(
                        animation: Listenable.merge([
                          controller,
                          controller.assistantContentChanges,
                        ]),
                        builder: (context, _) {
                          final messages = controller.messagesForContext(
                            useGlobalMode: _useGlobalMode,
                          );
                          return _MessageList(
                            controller: controller,
                            messages: messages,
                            scrollController: _scrollController,
                            onQuickPrompt: _sendQuickPrompt,
                            onCopy: _copyAssistantAnswer,
                            useGlobalMode: _useGlobalMode,
                            showMessageTimes: _showMessageTimes,
                            onMessageTap: _showMessageTimesTemporarily,
                            runContextKey: _conversationContextKey,
                            runExpanded: controller.aiRunExpandedForContext(
                              useGlobalMode: _useGlobalMode,
                            ),
                            onRunExpandedChanged: (bool expanded) =>
                                controller.setAiRunExpandedForContext(
                                  useGlobalMode: _useGlobalMode,
                                  expanded: expanded,
                                ),
                            animateMessage: _knownMessages.add,
                            messageKeys: _messageKeys,
                            highlightedId: _searchHighlight,
                            headerInset: showRuleSearchNotice
                                ? 12
                                : headerInset + 6,
                            scrollFollow: _scrollFollow,
                            onReferenceTap: _openReference,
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
                                        palette.pageBackground.withValues(
                                          alpha: 0,
                                        ),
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
                                        palette.pageBackground.withValues(
                                          alpha: 0,
                                        ),
                                      ],
                                stops: backdrop || showRuleSearchNotice
                                    ? const <double>[0, 1]
                                    : const <double>[
                                        0,
                                        0.48,
                                        0.62,
                                        0.76,
                                        0.89,
                                        1,
                                      ],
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
                            visible: _scrollFollow.showJumpToBottom,
                            tooltip: _scrollFollow.hasNewContent
                                ? '${copy.desktopJumpToBottom} · ${copy.aiNewMessages}'
                                : copy.desktopJumpToBottom,
                            onPressed: _scrollFollow.followLatest,
                          ),
                        ),
                      ),
                      if (_openingReference)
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
                  ),
                ),
                ConversationSaveNotice(controller: controller),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    screenWidth >= 720 ? 28 : 16,
                    8,
                    screenWidth >= 720 ? 28 : 16,
                    12,
                  ),
                  child: _Composer(
                    controller: controller,
                    textController: _textController,
                    composerKey: _composerKey,
                    useGlobalMode: _useGlobalMode,
                    onSend: _sendCurrentText,
                    onMicTap: _toggleListening,
                    keyboardVisible:
                        widget.keyboardVisible ??
                        MediaQuery.viewInsetsOf(context).bottom > 0,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _onScrollFollowChanged() {
    if (mounted) setState(() {});
  }

  void _handleContentChanged() {
    if (mounted) _updateScrollContent();
  }

  void _updateScrollContent() {
    _scrollFollow.updateContent(
      messages: widget.controller.messagesForContext(
        useGlobalMode: _useGlobalMode,
      ),
      events: widget.controller.aiRunEventsForContext(
        useGlobalMode: _useGlobalMode,
      ),
      isRunning: widget.controller.isSendingForContext(
        useGlobalMode: _useGlobalMode,
      ),
    );
  }

  void _onControllerChanged() {
    if (!mounted) {
      return;
    }
    final retainedIds = widget.controller.conversationContextIds;
    _drafts.removeWhere((id, _) => !retainedIds.contains(id));
    _scrollOffsets.removeWhere((id, _) => !retainedIds.contains(id));
    final String contextKey = _conversationContextKey;
    final bool contextChanged =
        _lastScrollContextKey != null && _lastScrollContextKey != contextKey;
    if (contextChanged) {
      if (_dictation.ownsRecording) unawaited(_stopListening());
      _searchHighlightTimer?.cancel();
      _searchHighlight = null;
      _messageKeys.clear();
      _rememberCurrentMessages();
      if (retainedIds.contains(_lastScrollContextKey)) {
        _saveScrollPosition();
        _drafts[_lastScrollContextKey!] = _textController.text;
      }
      _textController.text = _drafts[contextKey] ?? '';
      _lastScrollContextKey = contextKey;
    }
    setState(() {});
    if (contextChanged) {
      _scrollFollow.restore(offset: _scrollOffsets[contextKey]);
    }
    _updateScrollContent();
  }

  void _rememberCurrentMessages() => _knownMessages.addAll(
    widget.controller
        .messagesForContext(useGlobalMode: _useGlobalMode)
        .map((m) => m.id),
  );

  bool get _useGlobalMode =>
      widget.controller.selectedConversation?.isGlobal ?? widget.useGlobalMode;

  String get _conversationContextKey =>
      widget.controller.selectedConversationId ??
      (_useGlobalMode ? 'global' : 'game:${widget.controller.selectedGame.id}');

  void _saveScrollPosition() {
    if (_lastScrollContextKey == null || !_scrollController.hasClients) return;
    _scrollOffsets[_lastScrollContextKey!] = _scrollController.position.pixels;
  }

  void _scheduleInitialScrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollFollow.restore(offset: _scrollOffsets[_conversationContextKey]);
      _updateScrollContent();
    });
  }

  void _onDraftChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _findInConversation() async {
    final controller = widget.controller;
    final id = controller.selectedConversationId;
    final identity = controller.identityUserId;
    final messages = controller.messagesForContext(
      useGlobalMode: _useGlobalMode,
    );
    if (id == null || messages.isEmpty) return;
    final target = await showAppDialog<String>(
      context: context,
      builder: (_) => ConversationSearchDialog(
        messages: List.of(messages),
        copy: controller.copy,
      ),
    );
    if (!mounted ||
        target == null ||
        id != controller.selectedConversationId ||
        identity != controller.identityUserId) {
      return;
    }
    await _revealSearchResult(target, id, identity);
  }

  Future<void> _revealSearchResult(
    String messageId,
    String conversationId,
    String? identity,
  ) async {
    if (!_scrollController.hasClients) return;
    _searchHighlightTimer?.cancel();
    setState(() {
      _searchHighlight = messageId;
    });
    _scrollFollow.pauseFollowing();
    _scrollController.jumpTo(0);
    await WidgetsBinding.instance.endOfFrame;
    for (var step = 0; step < 500; step++) {
      if (!mounted ||
          !_scrollController.hasClients ||
          widget.controller.selectedConversationId != conversationId ||
          widget.controller.identityUserId != identity) {
        return;
      }
      final targetContext = _messageKeys[messageId]?.currentContext;
      if (targetContext != null && targetContext.mounted && mounted) {
        await Scrollable.ensureVisible(
          targetContext,
          alignment: .2,
          duration: AppMotion.duration(context, AppMotion.content),
          curve: AppMotion.curve,
        );
        if (!mounted) return;
        _searchHighlightTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _searchHighlight = null);
        });
        return;
      }
      final position = _scrollController.position;
      final next = (position.pixels + position.viewportDimension * .8).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if (next <= position.pixels) break;
      _scrollController.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted) {
      setState(() => _searchHighlight = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.controller.copy.localized(
              '暂时无法定位消息',
              'Could not locate this message',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _deleteConversation() async {
    if (_changingConversation) return;
    final controller = widget.controller;
    final conversation = controller.selectedConversation;
    if (conversation == null) return;
    final identity = controller.identityUserId;
    final copy = controller.copy;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy.localized('删除对话？', 'Delete conversation?')),
        content: Text(
          copy.localized(
            '将删除“${conversation.title}”及其消息，此操作无法撤销。',
            'This conversation and its messages will be deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(copy.localized('取消', 'Cancel')),
          ),
          TextButton(
            key: const ValueKey('assistant-confirm-change'),
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: AppPalette.of(context).error,
            ),
            child: Text(copy.localized('删除', 'Delete')),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        controller.selectedConversationId != conversation.id ||
        controller.identityUserId != identity) {
      return;
    }
    setState(() => _changingConversation = true);
    try {
      await controller.deleteConversation(conversation.id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              copy.localized(
                '操作未完成，请重试',
                'Could not complete the action. Try again.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _changingConversation = false);
    }
  }

  Future<void> _copyAssistantAnswer(String text) async {
    final String value = text.trim();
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
              widget.controller.copy.localized(
                '复制失败，请重试',
                'Could not copy. Try again.',
              ),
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
        SnackBar(content: Text(widget.controller.copy.answerCopied)),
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

  Future<void> _createConversation() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      await widget.controller.createConversation(useGlobalMode: _useGlobalMode);
      if (mounted) _composerKey.currentState?.focusDraft();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.controller.copy.conversationSaveFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _sendCurrentText() async {
    final text = _textController.text.trim();
    if (text.isEmpty ||
        widget.controller.isSendingForContext(useGlobalMode: _useGlobalMode)) {
      return;
    }

    // Validate the model before clearing the draft. The controller also
    // guards this invariant for non-UI callers, but the chat page must give
    // immediate feedback while preserving the user's text.
    if (!widget.controller.hasSelectedAiModel) {
      final messenger = ScaffoldMessenger.of(context);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(widget.controller.copy.aiApiModelRequired)),
        );
      return;
    }

    final conversationId = widget.controller.selectedConversationId;
    _scrollFollow.followLatest(animated: false);
    _textController.clear();
    final accepted = await widget.controller.sendPrompt(
      text,
      useGlobalMode: _useGlobalMode,
    );
    if (!accepted &&
        mounted &&
        _textController.text.isEmpty &&
        widget.controller.selectedConversationId == conversationId) {
      _textController.text = text;
      final error = widget.controller.lastPromptSaveError;
      if (error != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
    }
  }

  Future<void> _sendQuickPrompt(String prompt) async {
    _textController.text = prompt;
    _textController.selection = TextSelection.collapsed(offset: prompt.length);
    _composerKey.currentState?.focusDraft();
  }

  Future<void> _toggleListening() async {
    final controller = widget.controller;
    if (controller.assistantMode == AssistantMode.realtimeVoice) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(controller.copy.assistantRealtimeUnavailable)),
        );
      }
      return;
    }
    if (!controller.speechAvailable) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            controller.speechError == null
                ? controller.copy.micUnavailable
                : '${controller.copy.micUnavailable} ${controller.speechError}',
          ),
        ),
      );
      return;
    }

    if (controller.isListening || _dictation.isStarting) {
      if (_dictation.ownsRecording) {
        await _stopListening();
      } else {
        await controller.stopListening();
      }
      return;
    }

    final conversation = controller.selectedConversationId;
    final identity = controller.identityUserId;
    await _dictation.start(
      isCurrent: () =>
          mounted &&
          controller.selectedConversationId == conversation &&
          controller.identityUserId == identity,
    );
    if (!controller.isListening && controller.speechError != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(controller.speechError!)));
    }
  }

  Future<void> _stopListening() async {
    try {
      await _dictation.stop();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.controller.copy.localized(
                '无法结束听写，请重试。',
                'Could not stop dictation. Try again.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _openReference(ChatMessage message, int index) async {
    if (_openingReference ||
        index < 0 ||
        index >= message.citations.length + message.evidence.length) {
      return;
    }
    final controller = widget.controller;
    final conversation = controller.selectedConversationId;
    final identity = controller.identityUserId;
    bool current() =>
        mounted &&
        controller.selectedConversationId == conversation &&
        controller.identityUserId == identity &&
        !controller.isSwitchingIdentityScope;
    final citation = index < message.citations.length
        ? message.citations[index]
        : null;
    final evidence = citation == null
        ? message.evidence[index - message.citations.length]
        : null;
    setState(() => _openingReference = true);
    try {
      await _dictation.stop();
      if (!mounted || !current()) return;
      final resource = findAssistantReferenceResource(
        controller.libraryResources,
        path: citation?.path ?? evidence?.sourcePath,
        sourceId: citation?.sourceId,
      );
      if (resource == null) throw StateError('Source unavailable');
      final document = await controller.resolveLibraryResource(resource);
      if (!mounted || !current()) return;
      if (document == null) throw StateError('Source unavailable');
      setState(() => _openingReference = false);
      await DocumentViewerLauncher.open(
        context,
        controller: controller,
        document: document,
        title: resource.title,
        page: (citation?.page ?? 1) > 0 ? citation?.page ?? 1 : 1,
      );
    } catch (_) {
      if (mounted && current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              controller.copy.localized(
                '无法打开规则资料，请重试。',
                'Could not open the source. Try again.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted && _openingReference) {
        setState(() => _openingReference = false);
      }
    }
  }
}

class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.controller,
    required this.messages,
    required this.scrollController,
    required this.onQuickPrompt,
    required this.onCopy,
    required this.useGlobalMode,
    required this.showMessageTimes,
    required this.onMessageTap,
    required this.runContextKey,
    required this.runExpanded,
    required this.onRunExpandedChanged,
    required this.animateMessage,
    required this.messageKeys,
    required this.highlightedId,
    required this.headerInset,
    required this.scrollFollow,
    required this.onReferenceTap,
  });

  final AppController controller;
  final List<ChatMessage> messages;
  final ScrollController scrollController;
  final Future<void> Function(String prompt) onQuickPrompt;
  final Future<void> Function(String text) onCopy;
  final bool useGlobalMode;
  final bool showMessageTimes;
  final VoidCallback onMessageTap;
  final String runContextKey;
  final bool? runExpanded;
  final ValueChanged<bool> onRunExpandedChanged;
  final bool Function(String id) animateMessage;
  final Map<String, GlobalKey> messageKeys;
  final String? highlightedId;
  final double headerInset;
  final AssistantScrollFollowController scrollFollow;
  final Future<void> Function(ChatMessage, int) onReferenceTap;

  @override
  Widget build(BuildContext context) {
    final copy = controller.copy;
    final List<AiRunEvent> runEvents = controller.aiRunEventsForContext(
      useGlobalMode: useGlobalMode,
    );
    final bool showRun =
        runEvents.isNotEmpty ||
        controller.isSendingForContext(useGlobalMode: useGlobalMode);
    final int lastAssistantIndex = messages.lastIndexWhere(
      (ChatMessage message) => message.role == ChatRole.assistant,
    );
    return AssistantConversationTransition(
      identity: runContextKey,
      onMetricsChanged: scrollFollow.handleMetricsNotification,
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
                    !useGlobalMode || controller.globalUseCurrentGameKnowledge
                    ? controller.selectedGame.title
                    : null,
                onPrompt: (prompt) => onQuickPrompt(prompt),
              ),
            ),
          ),
        ),
      ),
      messages: ListView.builder(
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(18, headerInset + 4, 18, 16),
        itemCount:
            messages.length + (showRun && lastAssistantIndex < 0 ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == messages.length) {
            return AiRunActivity(
              events: runEvents,
              isRunning: controller.isSendingForContext(
                useGlobalMode: useGlobalMode,
              ),
              palette: AppPalette.of(context),
              copy: copy,
              contextKey: runContextKey,
              initialExpanded: runExpanded,
              onExpandedChanged: onRunExpandedChanged,
            );
          }
          return Column(
            key: ValueKey('$runContextKey:${messages[index].id}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showRun && index == lastAssistantIndex)
                AiRunActivity(
                  events: runEvents,
                  isRunning: controller.isSendingForContext(
                    useGlobalMode: useGlobalMode,
                  ),
                  palette: AppPalette.of(context),
                  copy: copy,
                  contextKey: runContextKey,
                  initialExpanded: runExpanded,
                  onExpandedChanged: onRunExpandedChanged,
                ),
              if (!(messages[index].role == ChatRole.assistant &&
                  messages[index].isStreaming &&
                  messages[index].text.trim().isEmpty &&
                  showRun))
                AssistantMessageEntrance(
                  key: ValueKey('$runContextKey:${messages[index].id}'),
                  animate: animateMessage(messages[index].id),
                  child: AnimatedContainer(
                    key: messageKeys.putIfAbsent(
                      messages[index].id,
                      GlobalKey.new,
                    ),
                    duration: AppMotion.duration(context),
                    decoration: BoxDecoration(
                      color: highlightedId == messages[index].id
                          ? AppPalette.of(
                              context,
                            ).primary.withValues(alpha: .10)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: MessageBubble(
                      message: messages[index],
                      onReferenceTap: (reference) =>
                          onReferenceTap(messages[index], reference),
                      palette: AppPalette.of(context),
                      copy: copy,
                      showAssistantAvatar: false,
                      onSpeak:
                          messages[index].role == ChatRole.assistant &&
                              controller.voiceReplyAvailable
                          ? () => controller.speakMessage(messages[index].text)
                          : null,
                      speakTooltip: copy.speakAgain,
                      onCopy:
                          messages[index].role == ChatRole.assistant &&
                              !messages[index].isStreaming &&
                              !messages[index].isFailed
                          ? () => onCopy(messages[index].text)
                          : null,
                      copyTooltip: copy.copyAnswer,
                      onRetry: messages[index].canRetry
                          ? () => controller.retryMessage(
                              messages[index],
                              useGlobalMode: useGlobalMode,
                            )
                          : null,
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

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.textController,
    required this.composerKey,
    required this.useGlobalMode,
    required this.onSend,
    required this.onMicTap,
    required this.keyboardVisible,
  });
  final AppController controller;
  final TextEditingController textController;
  final GlobalKey<AssistantComposerState> composerKey;
  final bool useGlobalMode;
  final Future<void> Function() onSend;
  final Future<void> Function() onMicTap;
  final bool keyboardVisible;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (controller.isListening)
        _RecordingBanner(
          controller: controller,
          transcript: textController.text,
          onStop: onMicTap,
        ),
      AssistantComposer(
        key: composerKey,
        controller: controller,
        textController: textController,
        useGlobalMode: useGlobalMode,
        onSend: onSend,
        onMicTap: onMicTap,
        keyboardVisible: keyboardVisible,
      ),
    ],
  );
}

class _RecordingBanner extends StatelessWidget {
  const _RecordingBanner({
    required this.controller,
    required this.transcript,
    required this.onStop,
  });

  final AppController controller;
  final String transcript;
  final Future<void> Function() onStop;

  @override
  Widget build(BuildContext context) {
    final copy = controller.copy;
    final palette = AppPalette.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: palette.primary,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.mic_rounded, color: palette.onPrimary),
          const SizedBox(width: 10),
          SizedBox(
            width: 70,
            height: 28,
            child: _SpeechWaveform(
              level: controller.speechLevel,
              color: palette.onPrimary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  copy.assistantRecordingTitle,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(color: palette.onPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  transcript.trim().isEmpty
                      ? copy.assistantRecordingHint
                      : transcript,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.onPrimary.withValues(alpha: 0.82),
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () {
              onStop();
            },
            style: TextButton.styleFrom(foregroundColor: palette.onPrimary),
            child: Text(copy.tapToStop),
          ),
        ],
      ),
    );
  }
}

class _SpeechWaveform extends StatelessWidget {
  const _SpeechWaveform({required this.level, required this.color});

  final double level;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SpeechWaveformPainter(level: level, color: color),
      child: const SizedBox.expand(),
    );
  }
}

class _SpeechWaveformPainter extends CustomPainter {
  const _SpeechWaveformPainter({required this.level, required this.color});

  final double level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color.withValues(alpha: 0.9)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const List<double> profile = <double>[
      0.34,
      0.56,
      0.82,
      1,
      0.68,
      0.45,
      0.78,
      0.54,
      0.32,
    ];
    final double center = size.height / 2;
    final double spacing = size.width / (profile.length - 1);
    for (int index = 0; index < profile.length; index += 1) {
      final double height = 5 + (size.height * 0.42 * profile[index] * level);
      final double x = spacing * index;
      canvas.drawLine(
        Offset(x, center - height / 2),
        Offset(x, center + height / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SpeechWaveformPainter oldDelegate) =>
      (oldDelegate.level - level).abs() > 0.01 || oldDelegate.color != color;
}

class _AssistantHeaderAnchor extends StatelessWidget {
  const _AssistantHeaderAnchor({
    required this.title,
    required this.badge,
    required this.compact,
    required this.tooltip,
    required this.onTap,
  });

  final String title;
  final String? badge;
  final bool compact;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final double textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final bool showBadge = badge != null && !compact && textScale <= 1.25;
    final Color badgeBg = isDark
        ? palette.surfaceVariant
        : Color.lerp(palette.pageBackground, palette.surfaceVariant, 0.78)!;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          key: const ValueKey('assistant-header-scope-anchor'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.15,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                if (showBadge) ...<Widget>[
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 0,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 72),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 3),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: palette.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
