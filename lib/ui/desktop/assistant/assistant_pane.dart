part of '../business_panes.dart';

class DesktopAssistantPane extends ConsumerStatefulWidget {
  const DesktopAssistantPane({
    super.key,
    this.onConfigureAi,
    this.viewportWidth,
    this.onOpenGame,
    this.onOpenRules,
  });

  final VoidCallback? onConfigureAi;
  final double? viewportWidth;
  final ValueChanged<GameInfo>? onOpenGame;
  final ValueChanged<GameInfo>? onOpenRules;

  @override
  ConsumerState<DesktopAssistantPane> createState() =>
      _DesktopAssistantPaneState();
}

class _DesktopAssistantPaneState extends ConsumerState<DesktopAssistantPane>
    with AssistantWorkspace<DesktopAssistantPane> {
  bool _showMessageTimes = false;
  Timer? _messageTimesTimer;
  bool _historyCollapsed = false;
  bool? _inspectorOverride;
  AssistantDocumentReference? _preview;
  String? _previewGameId;
  int _previewRequest = 0;
  String? _inspectorOwner;
  @override
  void initState() {
    super.initState();
    _inspectorOwner = ref.read(activeAccountScopeProvider).scopeKey;
  }

  String? _lastConversation;
  void _focusEmptyConversation(AiConversation conversation) {
    if (_lastConversation == conversation.id) return;
    _lastConversation = conversation.id;
    if (!conversation.isDraft ||
        ref
            .read(conversationListProvider)
            .messagesForContext(useGlobalMode: conversation.isGlobal)
            .isNotEmpty) {
      return;
    }
    final owner = session;
    final version = owner.selectionVersion;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          session != owner ||
          !owner.isCurrent(version) ||
          ref.read(conversationListProvider).selectedConversationId !=
              conversation.id ||
          !conversation.isDraft ||
          ref.read(workspaceIdentityUnavailableProvider) ||
          ModalRoute.of(context)?.isCurrent == false ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      composerKey.currentState?.focusDraft();
    });
  }

  String? _inspectedMessageId;
  int? _inspectedSourceIndex;
  int _sourceRequest = 0;
  int _sourcePulseRequest = 0;
  final _inspectorScroll = ScrollController();
  final _previewPdfController = PdfViewerController();
  final _inspectorToggleFocus = FocusNode();
  final _inspectorFocus = FocusScopeNode();
  final _inspectorCloseFocus = FocusNode();
  final _historyToggleFocus = FocusNode();
  final _historyCloseFocus = FocusNode();
  final _historySearch = AssistantHistorySearchController();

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
    watchAssistantState();
    ref.watch(appLanguageProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(selectedGameProvider);
    ref.listen<GameInfo>(selectedGameProvider, (GameInfo? prev, GameInfo next) {
      if (prev?.id != next.id &&
          _preview != null &&
          _previewGameId != next.id &&
          mounted) {
        setState(() {
          _preview = null;
          _previewRequest++;
        });
      }
    });
    ref.watch(workspaceIdentityUnavailableProvider);

    final conversation = ref
        .read(conversationListProvider)
        .selectedConversation;
    if (ref.read(workspaceIdentityUnavailableProvider) ||
        conversation == null) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = widget.viewportWidth ?? constraints.maxWidth;
          final workbench = !DesktopResponsive.isNarrow(width);
          if (!workbench) {
            return AssistantBackdrop(builder: (_) => assistantLoading());
          }
          final palette = DesktopAssistantColors.palette(context);
          return Theme(
            data: DesktopAssistantColors.theme(context),
            child: ColoredBox(
              color: palette.pageBackground,
              child: AssistantBackdrop(builder: (_) => assistantLoading()),
            ),
          );
        },
      );
    }
    _focusEmptyConversation(conversation);
    final messages = ref
        .read(conversationListProvider)
        .messagesForContext(useGlobalMode: conversation.isGlobal);
    final game = conversation.isGlobal
        ? (ref.read(conversationListProvider).globalUseCurrentGameKnowledge &&
                  ref.read(catalogSnapshotProvider).isNotEmpty
              ? ref.read(selectedGameProvider)
              : null)
        : ref
              .read(catalogSnapshotProvider)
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
        final layout = AssistantChatLayout(width, desktop: workbench);
        final pinnedHistory = layout.canDockHistory;
        final showHistory = pinnedHistory && !_historyCollapsed;
        final canPreview = workbench && constraints.maxWidth >= 960;
        final preview =
            canPreview && _previewGameId == ref.read(selectedGameProvider).id
            ? _preview
            : null;
        final pinnedInspector = layout.canDockReferences || preview != null;
        final showInspector =
            workbench &&
            (preview != null ||
                (_inspectorOverride ??
                    (pinnedInspector &&
                        (game != null ||
                            messages.any(
                              (message) =>
                                  message.citations.isNotEmpty ||
                                  message.evidence.isNotEmpty,
                            )))));
        final overlay = showInspector && !pinnedInspector;
        final inspectorWidth = math.min(
          preview == null
              ? AssistantChatLayout.referenceWidth
              : math.min(460.0, constraints.maxWidth * .38),
          constraints.maxWidth,
        );
        final palette = workbench
            ? DesktopAssistantColors.palette(context)
            : AppPalette.of(context);

        final bool isSending = ref
            .read(aiRunControllerProvider)
            .isSendingForContext(useGlobalMode: conversation.isGlobal);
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
              if (messages.isNotEmpty) ...{
                const SingleActivator(
                  LogicalKeyboardKey.keyF,
                  control: true,
                ): () =>
                    unawaited(findInConversation()),
                const SingleActivator(
                  LogicalKeyboardKey.keyF,
                  meta: true,
                ): () =>
                    unawaited(findInConversation()),
              },
              if (overlay || preview != null)
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    _closeInspector(restoreFocus: true)
              else ...{
                if (showHistory)
                  _historySearch.escape: _historySearch.closeSearch,
                if (isSending)
                  const SingleActivator(LogicalKeyboardKey.escape): () =>
                      unawaited(
                        session.cancel(useGlobalMode: conversation.isGlobal),
                      ),
              },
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
                    builder: (context) => ColoredBox(
                      color: workbench && !AssistantBackdrop.active(context)
                          ? palette.pageBackground
                          : Colors.transparent,
                      child: AssistantChatFrame(
                        layout: layout,
                        showHistory: showHistory,
                        history: ConversationHistoryPanel(
                          persistent: true,
                          closeTriggerKey: showHistory
                              ? const ValueKey(
                                  'assistant-conversations-trigger',
                                )
                              : null,
                          closeFocusNode: _historyCloseFocus,
                          searchController: _historySearch,
                          onNewConversation: session.creating
                              ? null
                              : createConversation,
                          onClose: () {
                            final restoreFocus = _historyCloseFocus.hasFocus;
                            setState(() => _historyCollapsed = true);
                            if (restoreFocus) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted && _historyCollapsed) {
                                  _historyToggleFocus.requestFocus();
                                }
                              });
                            }
                          },
                        ),
                        chat: LayoutBuilder(
                          builder: (context, chatBox) => _chat(
                            context,
                            conversation: conversation,
                            game: game,
                            hasMessages: messages.isNotEmpty,
                            width: chatBox.maxWidth,
                            workbench: workbench,
                            canPreview: canPreview,
                            pinnedHistory: pinnedHistory,
                            showHistory: showHistory,
                            showInspector: showInspector,
                            showLoadingInChat:
                                openingReference &&
                                !(workbench &&
                                    showInspector &&
                                    preview == null),
                          ),
                        ),
                        trailing: SizedBox(
                          width: showInspector && pinnedInspector
                              ? inspectorWidth
                              : 0,
                        ),
                      ),
                    ),
                  ),
                  if (overlay)
                    TextFieldTapRegion(
                      child: BlockSemantics(
                        child: ModalBarrier(
                          color: Colors.black.withValues(alpha: .18),
                          dismissible: true,
                          semanticsLabel: ref
                              .read(appSettingsProvider.notifier)
                              .copy
                              .localized('关闭规则依据', 'Close rule sources'),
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
                                    child: preview != null
                                        ? _buildDocumentPreview(
                                            context,
                                            preview,
                                          )
                                        : _DesktopRuleSourcesPanel(
                                            openReference: (i) {
                                              if (inspected != null) {
                                                _openReference(
                                                  inspected,
                                                  i,
                                                  canPreview: canPreview,
                                                );
                                              }
                                            },
                                            closeFocus: _inspectorCloseFocus,

                                            game: game,
                                            message: inspected,
                                            scroll: _inspectorScroll,
                                            sourceIndex: _inspectedSourceIndex,
                                            sourceRequest: _sourceRequest,
                                            sourcePulseRequest:
                                                _sourcePulseRequest,
                                            loadingBanner: openingReference
                                                ? referenceLoadingBanner(
                                                    context,
                                                    palette: palette,
                                                    copy: ref
                                                        .read(
                                                          appSettingsProvider
                                                              .notifier,
                                                        )
                                                        .copy,
                                                    docked: true,
                                                  )
                                                : null,
                                            onClose: () => _closeInspector(
                                              restoreFocus: true,
                                            ),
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
    required bool canPreview,
    required bool pinnedHistory,
    required bool showHistory,
    required bool showInspector,
    required bool showLoadingInChat,
  }) {
    final palette = AppPalette.of(context);
    final useGlobalMode = conversation.isGlobal;
    final contentInset = math.max(
      workbench ? 22.0 : 16.0,
      (width - (workbench ? 760 : 900)) / 2,
    );
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final actions = AssistantConversationActions(
      appearance: palette.assistantAppearance,
      copy: copy.assistantCopy,
      title: conversation.title,
      creating: session.creating,
      desktop: workbench,
      onCreate: createConversation,
      onFind: hasMessages ? () => unawaited(findInConversation()) : null,
      extraMenuItems: autoReadMenuItems(copy),
      onExtraMenuSelected: handleExtraConversationMenu,
      onDelete: session.changing || conversation.isDraft
          ? null
          : () => unawaited(deleteConversation()),
    );
    final headerHeight = assistantDesktopHeaderHeight(context);
    final scope =
        game?.title ??
        (useGlobalMode
            ? copy.conversationGeneral
            : copy.localized('桌游', 'Game'));
    final mode = copy.modeLabel(
      ref
          .read(conversationListProvider)
          .chatAnswerMode(useGlobalMode: useGlobalMode)
          .code,
    );
    final badge = '$scope · $mode';
    return AssistantChatBody(
      header: [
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
                      style: assistantDesktopToolbarStyle(context),
                      tooltip: ref
                          .read(appSettingsProvider.notifier)
                          .copy
                          .openConversations,
                      onPressed: pinnedHistory
                          ? () => setState(() => _historyCollapsed = false)
                          : () => showConversationDrawer(context),
                      icon: AssistantVectorIcon(
                        glyph: AssistantVectorGlyph.menu,
                        size: 19,
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Builder(
                      builder: (anchor) => AssistantHeaderTitle(
                        desktop: true,
                        title: conversation.title,
                        badge: badge,
                        compact: width < 420,
                        tooltip: '${copy.assistantContextTitle} · $badge',
                        appearance: palette.assistantAppearance,
                        onTap: () => showBoardAnswerSettings(
                          anchor,
                          draftController: draftController,
                          useGlobalMode: useGlobalMode,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  actions,
                  IconButton(
                    key: const ValueKey('desktop-assistant-inspector-toggle'),
                    focusNode: _inspectorToggleFocus,
                    tooltip: showInspector
                        ? ref
                              .read(appSettingsProvider.notifier)
                              .copy
                              .localized('关闭规则依据', 'Close rule sources')
                        : ref
                              .read(appSettingsProvider.notifier)
                              .copy
                              .localized('打开规则依据', 'Open rule sources'),
                    isSelected: showInspector,
                    style: assistantDesktopToolbarStyle(
                      context,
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
                    child: AssistantHistoryButton(
                      appearance: palette.assistantAppearance,
                      title: conversation.title,
                      tooltip: ref
                          .read(appSettingsProvider.notifier)
                          .copy
                          .openConversations,
                      onPressed: () => showConversationDrawer(context),
                    ),
                  ),
                  actions,
                ],
              ],
            ),
          ),
        ),
      ],
      transcript: [
        Consumer(
          builder: (context, ref, _) {
            final messages = ref.watch(
              conversationMessagesProvider(conversation.id),
            );
            final run = watchTranscript(ref, conversation.id);
            final runEvents = run.events;
            final showRun =
                run.isSending || runEvents.isNotEmpty || run.runStatus != null;
            final showTrailingRun = shouldShowTrailingRunActivity(
              messages: messages,
              run: run,
            );
            final lastAssistantIndex = messages.lastIndexWhere(
              (m) => m.role == ChatRole.assistant,
            );
            final runController = ref.read(aiRunControllerProvider);
            final clock = ref.read(assistantClockProvider);
            final copy = ref.read(appSettingsProvider.notifier).copy;
            return AssistantConversationTransition(
              positioning: scrollFollow.isPositioning,
              identity: conversation.id,
              onMetricsNotification: scrollFollow.handleMetricsNotification,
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
                        copy: copy,
                        compact: box.maxHeight < 320,
                        gameTitle: game?.title,
                        onPrompt: usePrompt,
                      ),
                    ),
                  ),
                ),
              ),
              messages: ListView.builder(
                key: ValueKey('assistant-message-list-${conversation.id}'),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                controller: scrollController,
                padding: EdgeInsets.fromLTRB(
                  contentInset,
                  30,
                  contentInset,
                  16,
                ),
                itemCount: messages.length + (showTrailingRun ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index == messages.length) {
                    final ChatMessage? orphanedUser =
                        !run.isSending &&
                            run.runStatus == AiRunStatus.cancelled &&
                            messages.isNotEmpty &&
                            messages.last.role == ChatRole.user
                        ? messages.last
                        : null;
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
                      onRetry: orphanedUser == null
                          ? null
                          : () => unawaited(retryOrphanedUser(orphanedUser)),
                      clock: clock,
                      palette: palette,
                      copy: copy,
                      contextKey: conversation.id,
                      initialExpanded: run.runExpanded,
                      onExpandedChanged: (bool expanded) =>
                          runController.setAiRunExpandedForContext(
                            useGlobalMode: useGlobalMode,
                            expanded: expanded,
                          ),
                    );
                  }
                  final message = messages[index];
                  final Widget? activity = buildMessageRunActivity(
                    messages: messages,
                    index: index,
                    conversationId: conversation.id,
                    run: run,
                    palette: palette,
                    copy: copy,
                    clock: clock,
                    expandedForMessage: (String messageId) => runController
                        .aiRunExpandedForMessage(conversation.id, messageId),
                    onExpandedForMessage: (String messageId, bool expanded) =>
                        runController.setAiRunExpandedForMessage(
                          conversationId: conversation.id,
                          messageId: messageId,
                          expanded: expanded,
                        ),
                    onRetry: message.canRetry ? () => retry(message) : null,
                  );
                  return Column(
                    key: ValueKey('${conversation.id}:${message.id}'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?activity,
                      assistantMessageRow(
                        conversationId: conversation.id,
                        message: message,
                        showRun: activity != null || showRun,
                        builder: (message) => AssistantMessageEntrance(
                          key: ValueKey('${conversation.id}:${message.id}'),
                          animate: knownMessages.add(message.id),
                          highlightColor: searchHighlight == message.id
                              ? palette.primaryContainer.withValues(alpha: .35)
                              : null,
                          child: MessageBubble(
                            key: messageKeys.putIfAbsent(
                              message.id,
                              GlobalKey.new,
                            ),
                            message: message,
                            palette: palette,
                            copy: ref.read(appSettingsProvider.notifier).copy,
                            showAssistantAvatar: false,
                            showAssistantActionLabels: !workbench,
                            hoverRevealActions: workbench,
                            isLatest: index == lastAssistantIndex,
                            onSourceTap: workbench
                                ? () => _openInspector(message)
                                : (message.citations.isNotEmpty ||
                                      message.evidence.isNotEmpty)
                                ? () => unawaited(
                                    openAssistantReferencesSheet(message),
                                  )
                                : null,
                            onReferenceTap: (source) => workbench
                                ? _openInspector(message, source)
                                : unawaited(
                                    openAssistantReferencesSheet(
                                      message,
                                      initialIndex: source,
                                    ),
                                  ),
                            maxWidth: workbench ? 760 : 780,
                            desktopLayout: workbench,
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
                            onCopy: () => _copyAnswer(
                              message.role == ChatRole.user
                                  ? message.text
                                  : sanitizeAssistantCitationText(message.text),
                            ),
                            copyTooltip: message.role == ChatRole.user
                                ? copy.localized('复制', 'Copy')
                                : copy.copyAnswer,
                            onEdit:
                                message.role == ChatRole.user && !run.isSending
                                ? () => unawaited(editMessage(message))
                                : null,
                            editTooltip: copy.localized(
                              '编辑并重发',
                              'Edit & resend',
                            ),
                            onRegenerate:
                                index == messages.length - 1 &&
                                    message.role == ChatRole.assistant &&
                                    message.isComplete &&
                                    !run.isSending
                                ? () => unawaited(regenerate(message))
                                : null,
                            regenerateTooltip: copy.localized(
                              '重新生成',
                              'Regenerate',
                            ),
                            onRetry: message.canRetry
                                ? () => retry(message)
                                : null,
                            retryTooltip: ref
                                .read(appSettingsProvider.notifier)
                                .copy
                                .retry,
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
        if (showLoadingInChat)
          Positioned(
            top: 8,
            left: 16,
            right: 16,
            child: referenceLoadingBanner(
              context,
              palette: palette,
              copy: ref.read(appSettingsProvider.notifier).copy,
              compact: workbench,
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 14,
          child: Center(
            child: AssistantScrollToBottomButton(
              appearance: palette.assistantAppearance,
              visible: scrollFollow.showJumpToBottom,
              tooltip: scrollFollow.hasNewContent
                  ? '${ref.read(appSettingsProvider.notifier).copy.desktopJumpToBottom} · ${ref.read(appSettingsProvider.notifier).copy.aiNewMessages}'
                  : ref
                        .read(appSettingsProvider.notifier)
                        .copy
                        .desktopJumpToBottom,
              onPressed: scrollFollow.followLatest,
            ),
          ),
        ),
      ],
      footer: [
        ConversationSaveNotice(),
        if (ref.read(voiceControllerProvider).isListening)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: contentInset),
            child: recordingBanner(context, desktop: true),
          ),
        if (speechPlaybackBar(
              context,
              palette: palette,
              copy: copy,
              desktop: workbench,
            )
            case final Widget bar)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: contentInset),
            child: bar,
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(contentInset, 9, contentInset, 18),
          child: AssistantComposer(
            key: composerKey,
            desktop: true,
            workbench: workbench,
            contextGameTitle: game?.title,

            textController: draftController,
            useGlobalMode: useGlobalMode,
            onSend: send,
            onArrowUpWhenEmpty: () => unawaited(editLastUserMessage()),
            onMicTap:
                workbench && ref.read(voiceControllerProvider).speechAvailable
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
    cancelOpeningReference();
    setState(() {
      _inspectorOverride = true;
      _preview = null;
      _previewRequest++;
      _inspectedMessageId = message.id;
      _inspectedSourceIndex = hasSources ? index : null;
      _sourceRequest++;
      _sourcePulseRequest = index != null && hasSources ? _sourceRequest : 0;
    });
  }

  void _openReference(
    ChatMessage message,
    int index, {
    required bool canPreview,
  }) {
    if (openingReference) return;
    final game = ref.read(selectedGameProvider).id;
    final request = ++_previewRequest;
    unawaited(
      openAssistantReference(
        message,
        index,
        preview: canPreview
            ? (reference) {
                if (request != _previewRequest ||
                    game != ref.read(selectedGameProvider).id) {
                  return true;
                }
                if ((reference.document.renderType !=
                            DocumentRenderType.markdown &&
                        reference.document.renderType !=
                            DocumentRenderType.pdf) ||
                    (context.size?.width ?? 0) < 960) {
                  return false;
                }
                setState(() {
                  _preview = reference;
                  _previewGameId = game;
                  _inspectorOverride = true;
                  _inspectedMessageId = message.id;
                });
                return true;
              }
            : null,
      ),
    );
  }

  Widget _buildDocumentPreview(
    BuildContext context,
    AssistantDocumentReference reference,
  ) {
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final appearance = AppPalette.of(context).assistantAppearance;
    final toolbarStyle = assistantDesktopToolbarStyle(context);
    final isPdf = reference.document.renderType == DocumentRenderType.pdf;
    void exitPreview() => setState(() {
      _preview = null;
      _previewRequest++;
    });
    return Material(
      key: const ValueKey('assistant-rule-document-preview'),
      color: appearance.referenceSurface ?? appearance.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: appearance.outline)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: assistantDesktopHeaderHeight(context),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: appearance.outline)),
              ),
              child: Row(
                children: [
                  IconButton(
                    key: const ValueKey('assistant-preview-back'),
                    tooltip: copy.localized('返回', 'Back'),
                    onPressed: exitPreview,
                    style: toolbarStyle,
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(
                      reference.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: appearance.text,
                      ),
                    ),
                  ),
                  if (isPdf) ...[
                    IconButton(
                      tooltip: copy.localized('缩小', 'Zoom out'),
                      onPressed: () {
                        if (_previewPdfController.isReady) {
                          unawaited(_previewPdfController.zoomDown());
                        }
                      },
                      style: toolbarStyle,
                      icon: const Icon(Icons.remove_rounded, size: 18),
                    ),
                    IconButton(
                      tooltip: copy.localized('放大', 'Zoom in'),
                      onPressed: () {
                        if (_previewPdfController.isReady) {
                          unawaited(_previewPdfController.zoomUp());
                        }
                      },
                      style: toolbarStyle,
                      icon: const Icon(Icons.add_rounded, size: 18),
                    ),
                  ],
                  IconButton(
                    tooltip: copy.localized('全屏打开', 'Open full screen'),
                    onPressed: () =>
                        unawaited(_openFullScreenPreview(reference)),
                    style: toolbarStyle,
                    icon: const Icon(Icons.open_in_full_rounded, size: 17),
                  ),
                  IconButton(
                    key: const ValueKey('assistant-reference-close'),
                    focusNode: _inspectorCloseFocus,
                    tooltip: copy.localized('关闭规则依据', 'Close rule sources'),
                    onPressed: () => _closeInspector(restoreFocus: true),
                    style: toolbarStyle,
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
            ),
            Expanded(
              child: switch (reference.document.renderType) {
                DocumentRenderType.pdf => PdfDocumentBody(
                  remotePath: reference.document.remotePath,
                  verifiedBytes: reference.document.verifiedBytes,
                  title: reference.title,
                  initialPage: (reference.target.page ?? 1).clamp(
                    1,
                    0x7fffffff,
                  ),
                  target: reference.target,
                  inline: true,
                  controller: _previewPdfController,
                  onBack: exitPreview,
                ),
                DocumentRenderType.faqJson => StructuredFaqBody(
                  remotePath: reference.document.remotePath,
                  verifiedFaq: reference.document.verifiedFaq,
                  verifiedBytes: reference.document.verifiedBytes,
                  sha256: reference.document.sha256,
                  title: reference.title,
                  target: reference.target,
                  inline: true,
                  onBack: exitPreview,
                ),
                _ => MarkdownDocumentBody(
                  verifiedBytes: reference.document.verifiedBytes,
                  remotePath: reference.document.remotePath,
                  title: reference.title,
                  target: reference.target,
                  inline: true,
                  onBack: exitPreview,
                ),
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openFullScreenPreview(
    AssistantDocumentReference reference,
  ) async {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final exit = await DocumentViewerLauncher.open(
      context,
      document: reference.document,
      title: reference.title,
      target: reference.target,
      canCollapse: true,
    );
    if (!mounted || !identical(_preview, reference)) return;
    if (exit != DocumentViewerExit.collapse) {
      setState(() {
        _preview = null;
        _previewRequest++;
      });
    }
  }

  void _closeInspector({bool restoreFocus = false}) {
    setState(() {
      _preview = null;
      _previewRequest++;
      _sourcePulseRequest = 0;
      _inspectorOverride = false;
    });
    if (restoreFocus && _inspectorFocus.hasFocus) {
      _inspectorToggleFocus.requestFocus();
    }
  }

  @override
  void onConversationChanged() {
    _preview = null;
    _previewRequest++;
    _lastConversation = null;
    if (_inspectorOwner != ref.read(activeAccountScopeProvider).scopeKey ||
        _inspectorOverride != false) {
      _inspectorOverride = null;
    }
    _inspectorOwner = ref.read(activeAccountScopeProvider).scopeKey;
    _inspectedMessageId = null;
    _inspectedSourceIndex = null;
    _sourcePulseRequest = 0;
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ref.read(appSettingsProvider.notifier).copy.answerCopied,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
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
