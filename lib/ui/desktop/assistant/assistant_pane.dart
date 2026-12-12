part of '../business_panes.dart';

class DesktopAssistantPane extends StatefulWidget {
  const DesktopAssistantPane({
    super.key,
    required this.controller,
    this.onConfigureAi,
    this.viewportWidth,
    this.onOpenGame,
    this.onOpenRules,
  });

  final AppController controller;
  final VoidCallback? onConfigureAi;
  final double? viewportWidth;
  final ValueChanged<GameInfo>? onOpenGame;
  final ValueChanged<GameInfo>? onOpenRules;

  @override
  State<DesktopAssistantPane> createState() => _DesktopAssistantPaneState();
}

class _DesktopAssistantPaneState extends State<DesktopAssistantPane>
    with AssistantWorkspace<DesktopAssistantPane> {
  bool _showMessageTimes = false;
  Timer? _messageTimesTimer;
  bool _historyCollapsed = false;
  bool? _inspectorOverride;
  String? _inspectedMessageId;
  int? _inspectedSourceIndex;
  int _sourceRequest = 0;
  final _inspectorScroll = ScrollController();
  final _inspectorToggleFocus = FocusNode();
  final _inspectorFocus = FocusScopeNode();
  final _inspectorCloseFocus = FocusNode();
  final _historyToggleFocus = FocusNode();
  final _historyCloseFocus = FocusNode();

  @override
  AppController get controller => widget.controller;

  @override
  void dispose() {
    _inspectorScroll.dispose();
    _inspectorToggleFocus.dispose();
    _inspectorFocus.dispose();
    _inspectorCloseFocus.dispose();
    _historyToggleFocus.dispose();
    _historyCloseFocus.dispose();
    _messageTimesTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final conversation = controller.selectedConversation;
    if (conversation == null) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = widget.viewportWidth ?? constraints.maxWidth;
          final workbench = !DesktopResponsive.isNarrow(width);
          if (!workbench) {
            return AssistantBackdrop(
              controller: controller,
              builder: (_) =>
                  _DesktopAssistantEmptyPane(controller: controller),
            );
          }
          final palette = DesktopAssistantColors.palette(context);
          return Theme(
            data: DesktopAssistantColors.theme(context),
            child: ColoredBox(
              color: palette.pageBackground,
              child: AssistantBackdrop(
                controller: controller,
                builder: (_) =>
                    _DesktopAssistantEmptyPane(controller: controller),
              ),
            ),
          );
        },
      );
    }
    final messages = controller.messagesForContext(
      useGlobalMode: conversation.isGlobal,
    );
    final game = conversation.isGlobal
        ? (controller.globalUseCurrentGameKnowledge && controller.hasGames
              ? controller.selectedGame
              : null)
        : controller.games
              .where((game) => game.id == conversation.gameId)
              .firstOrNull;
    final latest = messages.reversed
        .where((message) => message.role == ChatRole.assistant)
        .firstOrNull;
    final inspected =
        messages.where((m) => m.id == _inspectedMessageId).firstOrNull ??
        latest;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = widget.viewportWidth ?? constraints.maxWidth;
        final workbench = !DesktopResponsive.isNarrow(width);
        final pinnedHistory = workbench && width >= 980;
        final showHistory = pinnedHistory && !_historyCollapsed;
        final pinnedInspector = workbench && width >= 1280;
        final showInspector =
            workbench &&
            (_inspectorOverride ??
                (pinnedInspector &&
                    (game != null ||
                        messages.any(
                          (message) =>
                              message.citations.isNotEmpty ||
                              message.evidence.isNotEmpty,
                        ))));
        final overlay = showInspector && !pinnedInspector;
        final inspectorWidth = math.min(300.0, constraints.maxWidth);
        final palette = workbench
            ? DesktopAssistantColors.palette(context)
            : AppPalette.of(context);

        return Theme(
          data: workbench
              ? DesktopAssistantColors.theme(context)
              : Theme.of(context),
          child: CallbackShortcuts(
            bindings: {
              if (workbench) ...{
                const SingleActivator(LogicalKeyboardKey.keyN, control: true):
                    createConversation,
                const SingleActivator(LogicalKeyboardKey.keyN, meta: true):
                    createConversation,
              },
              if (overlay)
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    _closeInspector(restoreFocus: true),
            },
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (overlay &&
                    !_inspectorFocus.hasFocus &&
                    event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.tab) {
                  _inspectorCloseFocus.requestFocus();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AssistantBackdrop(
                    controller: controller,
                    builder: (context) => ColoredBox(
                      color: workbench && !AssistantBackdrop.active(context)
                          ? palette.pageBackground
                          : Colors.transparent,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (pinnedHistory)
                            ExcludeFocus(
                              key: const ValueKey('assistant-history-slot'),
                              excluding: !showHistory,
                              child: Offstage(
                                offstage: !showHistory,
                                child: SizedBox(
                                  width: pinnedInspector ? 260 : 232,
                                  child: ConversationHistoryPanel(
                                    controller: controller,
                                    persistent: true,
                                    closeTriggerKey: showHistory
                                        ? const ValueKey(
                                            'assistant-conversations-trigger',
                                          )
                                        : null,
                                    closeFocusNode: _historyCloseFocus,
                                    onNewConversation: session.creating
                                        ? null
                                        : createConversation,
                                    onClose: () {
                                      final restoreFocus =
                                          _historyCloseFocus.hasFocus;
                                      setState(() => _historyCollapsed = true);
                                      if (restoreFocus) {
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                              if (mounted &&
                                                  _historyCollapsed) {
                                                _historyToggleFocus
                                                    .requestFocus();
                                              }
                                            });
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ),
                          Expanded(
                            key: const ValueKey('assistant-chat-slot'),
                            child: LayoutBuilder(
                              builder: (context, chatBox) => _chat(
                                context,
                                conversation: conversation,
                                game: game,
                                hasMessages: messages.isNotEmpty,
                                width: chatBox.maxWidth,
                                workbench: workbench,
                                pinnedHistory: pinnedHistory,
                                showHistory: showHistory,
                                showInspector: showInspector,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: showInspector && pinnedInspector
                                ? inspectorWidth
                                : 0,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (overlay)
                    TextFieldTapRegion(
                      child: BlockSemantics(
                        child: ModalBarrier(
                          color: Colors.black.withValues(alpha: .18),
                          dismissible: true,
                          semanticsLabel: controller.copy.localized(
                            '关闭规则依据',
                            'Close rule sources',
                          ),
                          onDismiss: _closeInspector,
                        ),
                      ),
                    ),
                  if (workbench)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: inspectorWidth,
                      child: ClipRect(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: showInspector ? 1 : 0),
                          duration: pinnedInspector
                              ? Duration.zero
                              : AppMotion.duration(context, AppMotion.panel),
                          curve: AppMotion.curve,
                          builder: (_, progress, child) => Offstage(
                            offstage: progress == 0 && !showInspector,
                            child: Transform.translate(
                              offset: Offset(
                                inspectorWidth * (1 - progress),
                                0,
                              ),
                              child: child,
                            ),
                          ),
                          child: ExcludeSemantics(
                            excluding: !showInspector,
                            child: ExcludeFocus(
                              excluding: !showInspector,
                              child: IgnorePointer(
                                ignoring: !showInspector,
                                child: FocusScope.withExternalFocusNode(
                                  focusScopeNode: _inspectorFocus,
                                  child: TextFieldTapRegion(
                                    child: _DesktopRuleSourcesPanel(
                                      closeFocus: _inspectorCloseFocus,
                                      controller: controller,
                                      game: game,
                                      message: inspected,
                                      scroll: _inspectorScroll,
                                      sourceIndex: _inspectedSourceIndex,
                                      sourceRequest: _sourceRequest,
                                      onClose: () =>
                                          _closeInspector(restoreFocus: true),
                                      onOpenRules: widget.onOpenRules,
                                      onOpenGame: widget.onOpenGame,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _chat(
    BuildContext context, {
    required AiConversation conversation,
    required GameInfo? game,
    required bool hasMessages,
    required double width,
    required bool workbench,
    required bool pinnedHistory,
    required bool showHistory,
    required bool showInspector,
  }) {
    final palette = AppPalette.of(context);
    final useGlobalMode = conversation.isGlobal;
    final contentInset = math.max(
      workbench ? 22.0 : 16.0,
      (width - (workbench ? 760 : 900)) / 2,
    );
    final actions = AssistantConversationActions(
      copy: controller.copy,
      title: conversation.title,
      creating: session.creating,
      desktop: workbench,
      onCreate: createConversation,
      onFind: hasMessages ? () => unawaited(findInConversation()) : null,
      onDelete: session.changing || conversation.isDraft
          ? null
          : () => unawaited(deleteConversation()),
    );
    final headerHeight = DesktopAssistantColors.headerHeight(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextFieldTapRegion(
          child: Container(
            height: workbench ? headerHeight : null,
            constraints: workbench ? null : const BoxConstraints(minHeight: 68),
            padding: workbench
                ? EdgeInsets.only(left: showHistory ? 16 : 10, right: 10)
                : const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.outline)),
            ),
            child: Row(
              children: [
                if (workbench) ...[
                  if (!showHistory) ...[
                    IconButton(
                      key: const ValueKey('assistant-conversations-trigger'),
                      focusNode: _historyToggleFocus,
                      style: _workbenchButtonStyle(),
                      tooltip: controller.copy.openConversations,
                      onPressed: pinnedHistory
                          ? () => setState(() => _historyCollapsed = false)
                          : () => showConversationDrawer(
                              context,
                              controller: controller,
                            ),
                      icon: AssistantVectorIcon(
                        glyph: AssistantVectorGlyph.menu,
                        size: 19,
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            conversation.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (width >= 420) ...[
                          const SizedBox(width: 9),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3.5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.primaryContainer,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Text(
                                game?.title ??
                                    (useGlobalMode
                                        ? controller.copy.localized(
                                            '通用',
                                            'General',
                                          )
                                        : controller.copy.localized(
                                            '桌游',
                                            'Game',
                                          )),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  actions,
                  IconButton(
                    key: const ValueKey('desktop-assistant-inspector-toggle'),
                    focusNode: _inspectorToggleFocus,
                    tooltip: showInspector
                        ? controller.copy.localized(
                            '关闭规则依据',
                            'Close rule sources',
                          )
                        : controller.copy.localized(
                            '打开规则依据',
                            'Open rule sources',
                          ),
                    isSelected: showInspector,
                    style: _workbenchButtonStyle(
                      selectedBackground: showInspector
                          ? palette.primaryContainer
                          : null,
                    ),
                    onPressed: showInspector
                        ? _closeInspector
                        : () => setState(() => _inspectorOverride = true),
                    icon: AssistantVectorIcon(
                      glyph: AssistantVectorGlyph.inspector,
                      size: 19,
                      color: palette.textSecondary,
                    ),
                    selectedIcon: AssistantVectorIcon(
                      glyph: AssistantVectorGlyph.inspector,
                      size: 19,
                      color: palette.textPrimary,
                    ),
                  ),
                ] else ...[
                  Expanded(
                    child: ConversationTitleButton(
                      title: conversation.title,
                      tooltip: controller.copy.openConversations,
                      onPressed: () => showConversationDrawer(
                        context,
                        controller: controller,
                      ),
                    ),
                  ),
                  actions,
                ],
              ],
            ),
          ),
        ),
        if (controller.usesIndexedRulesForContext(useGlobalMode: useGlobalMode))
          Padding(
            padding: EdgeInsets.fromLTRB(contentInset, 10, contentInset, 0),
            child: AssistantRuleSearchNotice(copy: controller.copy),
          ),
        Expanded(
          child: Stack(
            children: <Widget>[
              AnimatedBuilder(
                animation: controller.assistantContentChanges,
                builder: (context, _) {
                  final messages = controller.messagesForContext(
                    useGlobalMode: useGlobalMode,
                  );
                  final runEvents = controller.aiRunEventsForContext(
                    useGlobalMode: useGlobalMode,
                  );
                  final showRun =
                      runEvents.isNotEmpty ||
                      controller.isSendingForContext(
                        useGlobalMode: useGlobalMode,
                      );
                  final lastAssistantIndex = messages.lastIndexWhere(
                    (m) => m.role == ChatRole.assistant,
                  );
                  return AssistantConversationTransition(
                    identity: conversation.id,
                    onMetricsChanged: scrollFollow.handleMetricsNotification,
                    onScrollNotification: scrollFollow.handleScrollNotification,
                    compact: width < 760,
                    showWelcome: messages.isEmpty && !showRun,
                    welcome: LayoutBuilder(
                      builder: (context, box) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              contentInset,
                              28,
                              contentInset,
                              28,
                            ),
                            child: AssistantWelcome(
                              copy: controller.copy,
                              compact: box.maxHeight < 320,
                              gameTitle: game?.title,
                              onPrompt: usePrompt,
                            ),
                          ),
                        ),
                      ),
                    ),
                    messages: ListView.builder(
                      key: const ValueKey('assistant-message-list'),
                      controller: scrollController,
                      padding: EdgeInsets.fromLTRB(
                        contentInset,
                        30,
                        contentInset,
                        16,
                      ),
                      itemCount:
                          messages.length +
                          (showRun && lastAssistantIndex < 0 ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == messages.length) {
                          return AiRunActivity(
                            events: runEvents,
                            isRunning: controller.isSendingForContext(
                              useGlobalMode: useGlobalMode,
                            ),
                            palette: palette,
                            copy: controller.copy,
                            contextKey: conversation.id,
                            initialExpanded: controller.aiRunExpandedForContext(
                              useGlobalMode: useGlobalMode,
                            ),
                            onExpandedChanged: (bool expanded) =>
                                controller.setAiRunExpandedForContext(
                                  useGlobalMode: useGlobalMode,
                                  expanded: expanded,
                                ),
                          );
                        }
                        final message = messages[index];
                        return Column(
                          key: ValueKey('${conversation.id}:${message.id}'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (showRun && index == lastAssistantIndex)
                              AiRunActivity(
                                events: runEvents,
                                isRunning: controller.isSendingForContext(
                                  useGlobalMode: useGlobalMode,
                                ),
                                palette: palette,
                                copy: controller.copy,
                                contextKey: conversation.id,
                                initialExpanded: controller
                                    .aiRunExpandedForContext(
                                      useGlobalMode: useGlobalMode,
                                    ),
                                onExpandedChanged: (bool expanded) =>
                                    controller.setAiRunExpandedForContext(
                                      useGlobalMode: useGlobalMode,
                                      expanded: expanded,
                                    ),
                              ),
                            if (!(message.role == ChatRole.assistant &&
                                message.isStreaming &&
                                message.text.trim().isEmpty &&
                                showRun))
                              AssistantMessageEntrance(
                                key: ValueKey(
                                  '${conversation.id}:${message.id}',
                                ),
                                animate: knownMessages.add(message.id),
                                child: AnimatedContainer(
                                  duration: AppMotion.duration(context),
                                  decoration: BoxDecoration(
                                    color: searchHighlight == message.id
                                        ? palette.primaryContainer.withValues(
                                            alpha: .35,
                                          )
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: MessageBubble(
                                    key: messageKeys.putIfAbsent(
                                      message.id,
                                      GlobalKey.new,
                                    ),
                                    message: message,
                                    palette: palette,
                                    copy: controller.copy,
                                    showAssistantAvatar: false,
                                    showAssistantActionLabels: !workbench,
                                    hoverRevealActions: workbench,
                                    isLatest: index == lastAssistantIndex,
                                    onSourceTap: workbench
                                        ? () => _openInspector(message)
                                        : null,
                                    onReferenceTap: workbench
                                        ? (source) =>
                                              _openInspector(message, source)
                                        : null,
                                    maxWidth: workbench ? 760 : 780,
                                    desktopLayout: true,
                                    onSpeak:
                                        message.role == ChatRole.assistant &&
                                            controller.voiceReplyAvailable
                                        ? () => controller.speakMessage(
                                            message.text,
                                          )
                                        : null,
                                    speakTooltip: controller.copy.speakAgain,
                                    onCopy: () => _copyAnswer(message.text),
                                    copyTooltip: controller.copy.copyAnswer,
                                    onRetry: message.canRetry
                                        ? () => retry(message)
                                        : null,
                                    retryTooltip: controller.copy.retry,
                                    showTimestamp: _showMessageTimes,
                                    onTap: _toggleMessageTimes,
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  );
                },
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 14,
                child: Center(
                  child: AssistantScrollToBottomButton(
                    visible: scrollFollow.showJumpToBottom,
                    tooltip: scrollFollow.hasNewContent
                        ? '${controller.copy.desktopJumpToBottom} · ${controller.copy.aiNewMessages}'
                        : controller.copy.desktopJumpToBottom,
                    onPressed: scrollFollow.followLatest,
                  ),
                ),
              ),
            ],
          ),
        ),
        ConversationSaveNotice(controller: controller),
        Padding(
          padding: EdgeInsets.fromLTRB(contentInset, 9, contentInset, 18),
          child: AssistantComposer(
            key: composerKey,
            desktop: true,
            workbench: workbench,
            contextGameTitle: game?.title,
            controller: controller,
            textController: draftController,
            useGlobalMode: useGlobalMode,
            onSend: send,
            onMicTap: workbench && controller.speechAvailable
                ? toggleListening
                : null,
            onConfigureAi: widget.onConfigureAi,
          ),
        ),
      ],
    );
  }

  void _openInspector(ChatMessage message, [int? index]) {
    final hasSources =
        message.citations.isNotEmpty || message.evidence.isNotEmpty;
    setState(() {
      _inspectorOverride = true;
      _inspectedMessageId = message.id;
      _inspectedSourceIndex = hasSources ? (index ?? 0) : null;
      _sourceRequest++;
    });
  }

  void _closeInspector({bool restoreFocus = false}) {
    setState(() => _inspectorOverride = false);
    if (restoreFocus && _inspectorFocus.hasFocus) {
      _inspectorToggleFocus.requestFocus();
    }
  }

  @override
  void onConversationChanged() {
    _inspectorOverride = null;
    _inspectedMessageId = null;
    _inspectedSourceIndex = null;
    if (_inspectorScroll.hasClients) _inspectorScroll.jumpTo(0);
  }

  void _toggleMessageTimes() {
    _messageTimesTimer?.cancel();
    if (_showMessageTimes) {
      setState(() => _showMessageTimes = false);
      return;
    }
    setState(() => _showMessageTimes = true);
    _messageTimesTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showMessageTimes = false);
    });
  }

  Future<void> _copyAnswer(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(controller.copy.answerCopied)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            controller.copy.localized('复制失败，请重试', 'Could not copy. Try again.'),
          ),
        ),
      );
    }
  }

  @override
  void onSubmitting() {
    if (_inspectedMessageId != null || _inspectedSourceIndex != null) {
      setState(() {
        _inspectedMessageId = null;
        _inspectedSourceIndex = null;
      });
    }
  }
}

ButtonStyle _workbenchButtonStyle({Color? selectedBackground}) =>
    IconButton.styleFrom(
      minimumSize: const Size.square(36),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: selectedBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );

class _DesktopAssistantEmptyPane extends StatelessWidget {
  const _DesktopAssistantEmptyPane({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final AppCopy copy = controller.copy;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.forum_outlined, size: 42, color: palette.primary),
            const SizedBox(height: 14),
            Text(
              copy.desktopNoSession,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              copy.desktopNoSessionHint,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: palette.textSecondary),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => controller.openGlobalAssistant(),
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(copy.desktopOpenGlobalAssistant),
            ),
          ],
        ),
      ),
    );
  }
}
