import 'package:flutter/rendering.dart';
import 'dart:async';
import 'dart:convert';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantScrollFollowController,
        AssistantRecordingBanner,
        AssistantCitationLink,
        AssistantSearchEntry,
        showAssistantMessageSearchDialog;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/chat_message.dart';
import '../../../features/assistant/models/rule_document_title.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../features/assistant/services/citation_passage.dart';
import '../../../features/assistant/state/ai_config_provider.dart';
import '../../../features/assistant/state/ai_run_provider.dart';
import '../../../features/assistant/state/assistant_session_provider.dart';
import '../../../features/assistant/state/assistant_turn_diagnostics.dart';
import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/assistant/state/streaming_reply_provider.dart';
import '../../../features/assistant/state/voice_provider.dart';
import '../../../features/library/models/resolved_document.dart';
import '../../../features/library/models/structured_faq.dart';
import '../../../features/library/state/document_resolver_provider.dart';
import '../../../features/library/state/library_resources_provider.dart';
import '../app_modals.dart';
import '../documents/document_highlight_target.dart';
import 'assistant_presentation.dart';
import 'assistant_reference.dart';
import 'assistant_theme.dart';
import 'citation_reference_card.dart';
import 'rule_source_location.dart';

typedef AssistantDocumentReference = ({
  ResolvedDocument document,
  String title,
  DocumentHighlightTarget target,
});

/// Shared binding for desktop, mobile and both spatial layouts. Only handles
/// that belong to a mounted widget live here. Never save state on disposal:
/// the next layout can already be mounted by then.
mixin AssistantWorkspace<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  ProviderContainer get assistantContainer =>
      ProviderScope.containerOf(context, listen: false);
  Future<void> presentDocument(AssistantDocumentReference reference);
  Conversations get _history =>
      assistantContainer.read(conversationListProvider);
  AiRunController get _runs => assistantContainer.read(aiRunControllerProvider);
  AiConfig get _ai => assistantContainer.read(aiConfigProvider.notifier);

  bool get useGlobalMode =>
      _history.selectedConversationId == null ||
      _history.selectedConversationIsGlobal;
  String? get initialDraft => null;
  void onConversationChanged() {}
  void onSubmitting() {}
  final composerKey = GlobalKey<AssistantComposerState>();
  late AssistantSessionController session;
  String? get searchHighlight => session.highlight?.id;
  ({String id, int serial})? _shown;
  bool _changing = false;
  bool _ensureScheduled = false;
  int _lastSpeechErrorSerial = 0;

  // Also handles restored destinations and the first frame after an account
  // switch. The workspace can be disposed or rebound before the callback.
  Widget assistantLoading() {
    final owner = assistantContainer;
    final switching = owner.read(workspaceIdentityUnavailableProvider);
    if (!switching && !_ensureScheduled) {
      _ensureScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ensureScheduled = false;
        if (mounted) _history.ensureAssistantSession();
      });
    }
    return Center(
      child: CircularProgressIndicator(
        semanticsLabel: switching
            ? _history.copy.localized('正在切换账号会话', 'Switching accounts')
            : _history.copy.localized('正在打开助手', 'Opening assistant'),
      ),
    );
  }

  final draftController = TextEditingController();
  final scrollController = ScrollController(keepScrollOffset: false);
  final messageKeys = <String, GlobalKey>{};
  final knownMessages = <String>{};
  late final AssistantScrollFollowController scrollFollow;
  late ProviderContainer _app;
  late AssistantConversationView _view;

  @override
  void initState() {
    super.initState();
    scrollFollow = AssistantScrollFollowController(
      scrollController: scrollController,
      animationDuration: () => AppMotion.duration(context, AppMotion.content),
      messageKeys: messageKeys,
      messageIds: () => _history
          .messagesForContext(useGlobalMode: useGlobalMode)
          .map((m) => m.id),
    );
    _bind();
    scrollFollow.addListener(_followChanged);
    draftController.addListener(_edit);
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_app != assistantContainer) {
      _unbind();
      _bind();
      onConversationChanged();
    }
  }

  void _bind() {
    _app = assistantContainer;
    session = _app.read(assistantSessionProvider);
    session.attach();
    _shown = null;
    _changing = session.changing;
    _view = session.current;
    final seed = initialDraft;
    if (seed != null && _view.draft == TextEditingValue.empty) {
      session.edit(_view, TextEditingValue(text: seed));
    }
    _restore();
    _syncHighlight();
    session.addListener(_sessionChanged);
    session.draftChanges.addListener(_syncDraft);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_ai.ensureAiModelsLoaded());
    });
  }

  void _unbind() {
    session.removeListener(_sessionChanged);
    session.draftChanges.removeListener(_syncDraft);
    session.detach();
  }

  @override
  void dispose() {
    if (_referenceAbort?.isCompleted == false) {
      _referenceAbort!.complete();
    }
    _unbind();
    draftController.dispose();
    scrollFollow.dispose();
    scrollController.dispose();
    super.dispose();
  }

  void _edit() => session.edit(_view, draftController.value);

  void _sessionChanged() {
    if (_shown != session.highlight || _changing != session.changing) {
      _changing = session.changing;
      _syncHighlight();
      setState(() {});
    }
    final current = session.current;
    if (current != _view) {
      onConversationChanged();
      _view = current;
      _restore();
    }
  }

  void _syncDraft() {
    if (_view == session.current &&
        draftController.value.copyWith(composing: TextRange.empty) !=
            _view.draft) {
      draftController.value = _view.draft;
    }
  }

  void _restore() {
    draftController.value = _view.draft;
    messageKeys.clear();
    knownMessages
      ..clear()
      ..addAll(
        _history
            .messagesForContext(useGlobalMode: useGlobalMode)
            .map((m) => m.id),
      );
    scrollFollow.restore(_view);
    _updateContent();
  }

  void watchAssistantState() {
    ref.watch(conversationListProvider);
    ref.watch(aiRunControllerProvider);
    final voice = ref.watch(voiceControllerProvider);
    ref.watch(aiConfigProvider);
    ref.listen(conversationListProvider, (_, _) => _updateContent());
    ref.listen(aiRunControllerProvider, (_, _) => _updateContent());
    ref.listen(
      aiConfigProvider,
      (_, _) => unawaited(_ai.ensureAiModelsLoaded()),
    );
    final ({int serial, String message})? err = voice.latestSpeechError;
    if (err != null && err.serial != _lastSpeechErrorSerial) {
      _lastSpeechErrorSerial = err.serial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notice(err.message);
      });
    }
  }

  // Keep unread tracking active when the lazy list unmounts the last row.
  // Only the bubble watches text for rendering.
  AiRunView watchTranscript(WidgetRef ref, String id) {
    ref.listen(aiRunStateProvider(id), (_, _) => _updateContent());
    ref.listen(streamingReplyProvider(id), (_, _) => _updateContent());
    return ref.watch(aiRunStateProvider(id));
  }

  void _updateContent() {
    final global = useGlobalMode;
    final messages = _history.messagesForContext(useGlobalMode: global);
    final events = _runs.aiRunEventsForContext(useGlobalMode: global);
    final last = messages.lastOrNull;
    scrollFollow.updateContent(
      count: messages.length,
      lastId: last?.id,
      lastText: last?.text,
      activity: (events.length, events.lastOrNull),
      isRunning: _runs.isSendingForContext(useGlobalMode: global),
    );
    _scheduleTargetMessageVisibilityProbe(global);
  }

  void _scheduleTargetMessageVisibilityProbe(bool global) {
    final String conversationId = _history.conversationKeyForContext(
      useGlobalMode: global,
    );
    final String? targetId = _runs.snapshot(conversationId).assistantMessageId;
    if (targetId == null || targetId.isEmpty) return;
    final diagnostics = assistantContainer.read(
      assistantTurnDiagnosticsProvider,
    );
    final existing = diagnostics.traceForMessage(targetId);
    if (existing == null || existing.firstVisibleInViewportMs != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? targetContext = messageKeys[targetId]?.currentContext;
      if (targetContext == null || !targetContext.mounted) return;
      final RenderObject? box = targetContext.findRenderObject();
      if (box is! RenderBox || !box.hasSize || box.size.height <= 0) return;
      final RenderObject? rootBox = context.findRenderObject();
      bool visibleInViewport = true;
      if (rootBox is RenderBox && rootBox.hasSize) {
        final Offset topLeft = box.localToGlobal(Offset.zero);
        final Rect targetRect = topLeft & box.size;
        final Offset rootTopLeft = rootBox.localToGlobal(Offset.zero);
        final Rect viewportRect = rootTopLeft & rootBox.size;
        visibleInViewport = targetRect.overlaps(viewportRect);
      }
      diagnostics.recordMessageLaidOut(
        targetId,
        visibleInViewport: visibleInViewport,
        scrollFollowing: scrollFollow.isFollowing,
      );
    });
  }

  void _followChanged() => setState(() {});

  Future<void> usePrompt(String prompt) async {
    session.edit(
      _view,
      TextEditingValue(
        text: prompt,
        selection: TextSelection.collapsed(offset: prompt.length),
      ),
    );
    composerKey.currentState?.focusDraft();
  }

  Future<void> createConversation() async {
    final owner = session;
    final version = owner.selectionVersion;
    try {
      final created = await owner.createConversation(
        useGlobalMode: useGlobalMode,
      );
      if (!mounted || !created || owner != session) return;
      if (composerKey.currentWidget case AssistantComposer(desktop: true)) {
        composerKey.currentState?.focusDraft();
      }
    } catch (_) {
      if (mounted && owner.isCurrent(version)) {
        _notice(_history.copy.conversationSaveFailed);
      }
    }
  }

  Future<void> send() => _submit();
  Future<void> retry(ChatMessage message) => _submit(message);

  Future<void> regenerate(ChatMessage message) async {
    final owner = session;
    final version = owner.selectionVersion;
    if (_ai.hasSelectedAiModel &&
        !_runs.isSendingForContext(useGlobalMode: useGlobalMode)) {
      onSubmitting();
      scrollFollow.followLatest(animated: false);
    }
    final notice = await owner.regenerate(
      message,
      useGlobalMode: useGlobalMode,
    );
    if (mounted &&
        owner == session &&
        owner.isCurrent(version) &&
        notice != null) {
      _notice(notice);
    }
  }

  Future<void> retryOrphanedUser(ChatMessage userMessage) async {
    final owner = session;
    final version = owner.selectionVersion;
    if (_ai.hasSelectedAiModel &&
        !_runs.isSendingForContext(useGlobalMode: useGlobalMode)) {
      onSubmitting();
      scrollFollow.followLatest(animated: false);
    }
    final notice = await owner.retryOrphanedUser(
      userMessage,
      useGlobalMode: useGlobalMode,
    );
    if (mounted &&
        owner == session &&
        owner.isCurrent(version) &&
        notice != null) {
      _notice(notice);
    }
  }

  Future<void> editMessage(ChatMessage userMessage) async {
    if (userMessage.role != ChatRole.user ||
        _runs.isSendingForContext(useGlobalMode: useGlobalMode)) {
      return;
    }
    final owner = session;
    final version = owner.selectionVersion;
    final copy = _history.copy;
    final controller = TextEditingController(text: userMessage.text);
    final messages = _history.messagesForContext(useGlobalMode: useGlobalMode);
    final index = messages.indexWhere((m) => m.id == userMessage.id);
    final bool hasFollowing = index >= 0 && index < messages.length - 1;
    final String? edited = await showAppDialog<String>(
      context: context,
      animationStyle: AppMotion.menuStyle(context),
      builder: (BuildContext dialogContext) =>
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (BuildContext _, TextEditingValue value, Widget? _) {
              final bool canSubmit = value.text.trim().isNotEmpty;
              return AlertDialog(
                title: Text(copy.localized('编辑并重发', 'Edit & resend')),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TextField(
                      key: const ValueKey('assistant-edit-message-input'),
                      controller: controller,
                      autofocus: true,
                      minLines: 2,
                      maxLines: 6,
                      decoration: InputDecoration(
                        hintText: copy.localized('修改你的问题', 'Edit your message'),
                      ),
                    ),
                    if (hasFollowing) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        copy.localized(
                          '重发后将替换此消息之后的对话内容。',
                          'Resending will replace messages after this one.',
                        ),
                        style: Theme.of(dialogContext).textTheme.bodySmall
                            ?.copyWith(
                              color: AppPalette.of(dialogContext).textSecondary,
                            ),
                      ),
                    ],
                  ],
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text(copy.localized('取消', 'Cancel')),
                  ),
                  FilledButton(
                    key: const ValueKey('assistant-confirm-edit-resend'),
                    onPressed: canSubmit
                        ? () =>
                              Navigator.of(dialogContext).pop(value.text.trim())
                        : null,
                    child: Text(copy.localized('发送', 'Send')),
                  ),
                ],
              );
            },
          ),
    );
    controller.dispose();
    if (edited == null ||
        edited.isEmpty ||
        !mounted ||
        owner != session ||
        !owner.isCurrent(version)) {
      return;
    }
    if (_ai.hasSelectedAiModel &&
        !_runs.isSendingForContext(useGlobalMode: useGlobalMode)) {
      onSubmitting();
      scrollFollow.followLatest(animated: false);
    }
    final notice = await owner.editAndResend(
      userMessage,
      edited,
      useGlobalMode: useGlobalMode,
    );
    if (mounted &&
        owner == session &&
        owner.isCurrent(version) &&
        notice != null) {
      _notice(notice);
    }
  }

  Future<void> editLastUserMessage() async {
    if (_runs.isSendingForContext(useGlobalMode: useGlobalMode)) return;
    final messages = _history.messagesForContext(useGlobalMode: useGlobalMode);
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i].role == ChatRole.user) {
        await editMessage(messages[i]);
        return;
      }
    }
  }

  List<PopupMenuEntry<String>> autoReadMenuItems(AppCopy copy) {
    final voice = assistantContainer.read(voiceControllerProvider);
    if (!voice.voiceReplyAvailable) return const <PopupMenuEntry<String>>[];
    return <PopupMenuEntry<String>>[
      CheckedPopupMenuItem<String>(
        key: const ValueKey('assistant-menu-auto-read'),
        value: 'toggle_auto_read',
        checked: voice.voiceReplyEnabled,
        child: Text(copy.localized('自动朗读回答', 'Auto-read replies')),
      ),
    ];
  }

  void handleExtraConversationMenu(String value) {
    if (value == 'toggle_auto_read') {
      final voice = assistantContainer.read(voiceControllerProvider);
      unawaited(voice.setVoiceReplyEnabled(!voice.voiceReplyEnabled));
    }
  }

  Widget? speechPlaybackBar(
    BuildContext context, {
    required AppPalette palette,
    required AppCopy copy,
    bool desktop = false,
  }) {
    final voice = assistantContainer.read(voiceControllerProvider);
    if (!voice.isPlayingVoice) return null;
    final String speedLabel = voice.speechSpeedMultiplier == 1.0
        ? '1×'
        : '${voice.speechSpeedMultiplier.toStringAsFixed(voice.speechSpeedMultiplier * 100 % 25 == 0 && voice.speechSpeedMultiplier != 1.5 ? 2 : 1)}×';
    final double minTarget = desktop ? 32 : 44;
    return Container(
      key: const ValueKey('assistant-speech-bar'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: palette.surfaceContainer.withValues(alpha: 0.92),
        border: Border.all(color: palette.outline.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            key: const ValueKey('assistant-speech-pause-toggle'),
            tooltip: voice.isSpeechPaused
                ? copy.localized('继续朗读', 'Resume speaking')
                : copy.localized('暂停朗读', 'Pause speaking'),
            constraints: BoxConstraints.tightFor(
              width: minTarget,
              height: minTarget,
            ),
            padding: EdgeInsets.zero,
            icon: Icon(
              voice.isSpeechPaused
                  ? Icons.play_arrow_rounded
                  : Icons.pause_rounded,
              size: 18,
              color: palette.textPrimary,
            ),
            onPressed: () => unawaited(voice.togglePauseSpeaking()),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: voice.speechProgress.clamp(0.0, 1.0),
                minHeight: 3,
                backgroundColor: palette.outline.withValues(alpha: 0.35),
                valueColor: AlwaysStoppedAnimation<Color>(palette.textPrimary),
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const ValueKey('assistant-speech-speed'),
            onPressed: () => unawaited(voice.cycleSpeechSpeed()),
            style: TextButton.styleFrom(
              foregroundColor: palette.textPrimary,
              minimumSize: Size(desktop ? 40 : 44, minTarget),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              tapTargetSize: desktop
                  ? MaterialTapTargetSize.shrinkWrap
                  : MaterialTapTargetSize.padded,
            ),
            child: Text(
              speedLabel,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('assistant-speech-stop'),
            tooltip: copy.localized('关闭朗读', 'Close playback'),
            constraints: BoxConstraints.tightFor(
              width: minTarget,
              height: minTarget,
            ),
            padding: EdgeInsets.zero,
            icon: Icon(
              Icons.close_rounded,
              size: 17,
              color: palette.textSecondary,
            ),
            onPressed: () => unawaited(voice.stopSpeaking()),
          ),
        ],
      ),
    );
  }

  Future<void> _submit([ChatMessage? retry]) async {
    final owner = session;
    final version = owner.selectionVersion;
    if (_ai.hasSelectedAiModel &&
        !_runs.isSendingForContext(useGlobalMode: useGlobalMode)) {
      onSubmitting();
      scrollFollow.followLatest(animated: false);
    }
    final notice = await owner.submit(
      useGlobalMode: useGlobalMode,
      retry: retry,
    );
    if (mounted &&
        owner == session &&
        owner.isCurrent(version) &&
        notice != null) {
      _notice(notice);
    }
  }

  Widget recordingBanner(BuildContext context, {required bool desktop}) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: draftController,
        builder: (context, value, _) => Consumer(
          builder: (context, ref, _) => AssistantRecordingBanner(
            desktop: desktop,
            level: ref.watch(speechLevelProvider),
            copy: _history.copy.assistantCopy,
            appearance: AppPalette.of(context).assistantAppearance,
            hint: _history.copy.assistantRecordingHint,
            transcript: value.text,
            onStop: toggleListening,
          ),
        ),
      );

  Future<void> toggleListening() async {
    final owner = session;
    final version = owner.selectionVersion;
    try {
      final notice = await owner.toggleDictation();
      if (mounted &&
          owner == session &&
          owner.isCurrent(version) &&
          notice != null) {
        _notice(notice);
      }
    } catch (_) {
      if (mounted && owner == session && owner.isCurrent(version)) {
        _notice(
          _history.copy.localized(
            '听写操作失败，请重试。',
            'Dictation failed. Try again.',
          ),
        );
      }
    }
  }

  void _notice(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> findInConversation() async {
    final owner = session;
    final version = owner.selectionVersion;
    final messages = _history.messagesForContext(useGlobalMode: useGlobalMode);
    if (messages.isEmpty) return;
    final copy = _history.copy;
    final target = await showAssistantMessageSearchDialog(
      context,
      copy: copy.assistantCopy,
      present: (builder) =>
          showAppDialog<String>(context: context, builder: builder),
      entries: [
        for (final message in messages)
          AssistantSearchEntry(
            id: message.id,
            excerpt: message.text,
            label: message.role == ChatRole.user
                ? copy.localized('我', 'You')
                : copy.localized('助手', 'Assistant'),
          ),
      ],
    );
    if (mounted && session == owner && owner.isCurrent(version)) {
      owner.revealMessage(target);
    }
  }

  void _syncHighlight() {
    final request = session.highlight;
    if (_shown == request) return;
    _shown = request;
    if (request == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _shown == request) unawaited(_locate(request));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _locate(({String id, int serial}) request) async {
    final owner = session;
    final messageId = request.id;
    bool active() =>
        mounted &&
        owner == session &&
        owner.highlight == request &&
        scrollController.hasClients;
    if (!active()) return;
    final found = await scrollFollow.reveal(
      messageId,
      current: active,
      duration: AppMotion.duration(context, AppMotion.content),
      curve: AppMotion.curve,
    );
    if (!mounted || !active()) return;
    owner.finishReveal(request.serial, found: found);
    if (!found) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _history.copy.localized(
              '暂时无法定位消息',
              'Could not locate this message',
            ),
          ),
        ),
      );
    }
  }

  bool openingReference = false;
  double? referenceProgress;
  ({int received, int? total})? referenceDownloadBytes;
  Completer<void>? _referenceAbort;

  void cancelOpeningReference() {
    final abort = _referenceAbort;
    if (abort != null && !abort.isCompleted) {
      abort.complete();
    }
  }

  Future<void> openAssistantReferencesSheet(
    ChatMessage message, {
    int? initialIndex,
  }) async {
    final references = assistantReferenceEntries(
      message.citations,
      message.evidence,
    );
    if (references.isEmpty || !mounted) return;
    final resources = assistantContainer
        .read(libraryResourcesProvider.notifier)
        .libraryResources;
    await showCitationReferencesSheet(
      context,
      references: references,
      palette: AppPalette.of(context),
      copy: _history.copy,
      resolveTitle: (citation) {
        final rawPath = citation.path?.trim().replaceAll('\\', '/');
        final resource = findAssistantReferenceResource(
          resources,
          path: rawPath,
          sourceId: citation.resourceId ?? citation.sourceId,
        );
        return resolveRuleCitationTitle(
          citation,
          _history.copy,
          fallbackPath: rawPath ?? resource?.remotePath,
          resourceTitle: resource?.title,
        );
      },
      onOpenReference: (index) =>
          unawaited(openAssistantReference(message, index)),
      initialIndex: initialIndex,
    );
  }

  String _formatByteProgress(int received, int? total) {
    String fmt(int bytes) {
      if (bytes >= 1024 * 1024) {
        return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
      }
      if (bytes >= 1024) {
        return '${(bytes / 1024).round()} KB';
      }
      return '$bytes B';
    }

    if (total != null && total > 0) {
      return '${fmt(received)} / ${fmt(total)}';
    }
    return fmt(received);
  }

  Widget referenceLoadingBanner(
    BuildContext context, {
    required AppPalette palette,
    required AppCopy copy,
    bool docked = false,
    bool compact = true,
  }) {
    final progress = referenceProgress;
    final stats = referenceDownloadBytes;
    final String label = stats != null && stats.received > 0
        ? '${copy.localized('正在下载规则资料', 'Downloading source')} · ${_formatByteProgress(stats.received, stats.total)}'
        : copy.localized('正在打开规则资料', 'Opening source');
    final Widget body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            TextButton(
              onPressed: cancelOpeningReference,
              style: TextButton.styleFrom(
                foregroundColor: palette.textSecondary,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size(compact ? 0 : 48, compact ? 28 : 48),
                tapTargetSize: compact
                    ? MaterialTapTargetSize.shrinkWrap
                    : MaterialTapTargetSize.padded,
              ),
              child: Text(
                copy.localized('取消', 'Cancel'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 3,
            semanticsLabel: label,
          ),
        ),
      ],
    );
    if (docked) {
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 10),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border(bottom: BorderSide(color: palette.outline)),
        ),
        child: body,
      );
    }
    return Material(
      color: palette.surface.withValues(alpha: 0.96),
      elevation: 1,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 8),
        decoration: BoxDecoration(
          border: Border.all(color: palette.outline),
          borderRadius: BorderRadius.circular(10),
        ),
        child: body,
      ),
    );
  }

  void _clearReferenceLoading() {
    _referenceAbort = null;
    openingReference = false;
    referenceProgress = null;
    referenceDownloadBytes = null;
  }

  Future<void> openAssistantReference(
    ChatMessage message,
    int index, {
    bool Function(AssistantDocumentReference reference)? preview,
  }) async {
    if (openingReference ||
        index < 0 ||
        index >= message.citations.length + message.evidence.length) {
      return;
    }
    final owner = assistantContainer;
    final conversation = _history.selectedConversationId;
    final identity = _history.identityUserId;
    bool current() =>
        mounted &&
        owner == assistantContainer &&
        _history.selectedConversationId == conversation &&
        _history.identityUserId == identity &&
        !_history.switching;
    final citation = index < message.citations.length
        ? message.citations[index]
        : null;
    final evidence = citation == null
        ? message.evidence[index - message.citations.length]
        : null;
    final abort = Completer<void>();
    setState(() {
      _referenceAbort = abort;
      openingReference = true;
      referenceProgress = null;
      referenceDownloadBytes = null;
    });
    try {
      await session.stopDictation();
      if (!mounted || !current() || abort.isCompleted) return;
      final resource = findAssistantReferenceResource(
        assistantContainer
            .read(libraryResourcesProvider.notifier)
            .libraryResources,
        path: citation?.path ?? evidence?.sourcePath,
        sourceId: citation?.resourceId ?? citation?.sourceId,
      );
      final uri = AssistantCitationLink.parse(
        citation?.permalink ?? citation?.url,
      );
      final bool structuredFaq = citation?.isStructuredFaqCitation ?? false;
      if (citation != null && citation.isIndexedPassage) {
        final game = _history.selectedConversation?.gameId;
        if (game != null) {
          final passage = await resolveCitationPassage(
            remote: assistantContainer
                .read(documentResolverProvider)
                .source
                .remote,
            editionId: game,
            citation: citation,
            companionExpansions: message.citations
                .map((item) => item.expansionId)
                .whereType<String>(),
            abort: abort,
          );
          if (!mounted || !current() || abort.isCompleted) return;
          if (passage != null) {
            setState(_clearReferenceLoading);
            await _showPassage(citation, passage, current);
            return;
          }
        }
      }
      if (!structuredFaq &&
          (citation?.permalink != null ||
              citation?.sourceType == 'web_search' ||
              citation?.sourceType == 'web' ||
              (resource == null &&
                  uri != null &&
                  citation?.resourceId == null))) {
        if (uri == null) throw StateError('Invalid source URL');
        await _openReferenceLink(uri, current);
        return;
      }
      final resolver = assistantContainer.read(documentResolverProvider);
      final ResolvedDocument? document;
      if (citation?.resourceId != null) {
        final item = citation!;
        final revision = item.publicationRevision;
        final digest = item.fileSha256;
        if (revision == null || digest == null) {
          throw const FormatException('invalid_reference');
        }
        final throttle = Stopwatch()..start();
        var hasReported = false;
        final bytes = await resolver.source.remote.publishedBytes(
          item.resourceId!,
          revision,
          digest,
          abort: abort,
          onProgress: (received, total) {
            if (!mounted || abort.isCompleted || !current()) return;
            if (hasReported &&
                throttle.elapsedMilliseconds < 80 &&
                (total == null || received < total)) {
              return;
            }
            hasReported = true;
            throttle.reset();
            setState(() {
              referenceDownloadBytes = (received: received, total: total);
              referenceProgress = total != null && total > 0
                  ? (received / total).clamp(0.0, 1.0)
                  : null;
            });
          },
        );
        final ({DocumentRenderType type, String ext}) detected = structuredFaq
            ? (type: DocumentRenderType.faqJson, ext: 'json')
            : sniffPublishedDocumentType(
                bytes,
                pathHint: item.path,
                documentTypeHint: item.documentType,
              );
        StructuredFaqDocument? faq;
        if (detected.type == DocumentRenderType.faqJson) {
          faq = StructuredFaqDocument.tryParseBytes(bytes);
          if (faq == null ||
              item.resourceId !=
                  '${faq.gameId}:derived:faq${item.expansionId == null ? '' : ':${item.expansionId}'}' ||
              (item.faqItemId != null &&
                  !faq.items.any((entry) => entry.id == item.faqItemId))) {
            throw const FormatException('invalid_structured_faq');
          }
        }
        document = ResolvedDocument(
          remotePath: 'publication/$revision/$digest.${detected.ext}',
          verifiedBytes: bytes,
          verifiedFaq: faq,
          renderType: detected.type,
          label: item.title ?? item.sourceId,
          sha256: digest,
        );
      } else {
        if (resource == null || citation?.evidenceId != null) {
          throw StateError('Source unavailable');
        }
        document = await resolver.resolveLibraryResource(resource);
      }
      if (!current() || abort.isCompleted) return;
      if (document == null) throw StateError('Source unavailable');
      String? nonEmpty(String? value) {
        final trimmed = value?.trim();
        return trimmed == null || trimmed.isEmpty ? null : trimmed;
      }

      final targetSection = document.renderType == DocumentRenderType.pdf
          ? (nonEmpty(citation?.title) ??
                nonEmpty(citation?.section) ??
                evidence?.section)
          : (nonEmpty(citation?.section) ??
                nonEmpty(citation?.title) ??
                evidence?.section);
      final reference = (
        document: document,
        title: ruleDocumentTitle(
          document.remotePath,
          title: document.label,
          language: _history.language,
        ),
        target: DocumentHighlightTarget(
          page: citation?.page,
          section: targetSection,
          lineStart: citation?.lineStart ?? evidence?.lineStart,
          lineEnd: citation?.lineEnd ?? evidence?.lineEnd,
          quote: citation?.excerptMatch ?? citation?.quote ?? evidence?.excerpt,
          rects: citation?.rects ?? const <PdfHighlightRect>[],
          anchorText: citation?.anchorText,
          faqItemId: citation?.faqItemId,
        ),
      );
      setState(_clearReferenceLoading);
      if (preview?.call(reference) == true || !mounted) return;
      await presentDocument(reference);
    } catch (_) {
      if (abort.isCompleted) return;
      if (!mounted || !current()) return;
      setState(_clearReferenceLoading);
      if (citation != null &&
          (citation.isIndexedPassage ||
              citation.hasExcerpt ||
              citation.quote != null)) {
        await _showPassage(citation, null, current);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _history.copy.localized(
                '无法打开规则资料，请重试。',
                'Could not open the source. Try again.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted && _referenceAbort == abort) {
        setState(_clearReferenceLoading);
      }
    }
  }

  Future<void> _showPassage(
    RuleCitation citation,
    CitationPassage? passage,
    bool Function() current,
  ) async {
    final copy = _history.copy;
    final uri = AssistantCitationLink.parse(citation.permalink ?? citation.url);
    final title =
        passage?.title ??
        citation.displaySectionTitle ??
        citation.title ??
        citation.sourceId;
    final location = formatRuleSourceLocation(
      citation,
      copy,
      title: title,
      compact: true,
    );
    final excerpt = [
      citation.excerptFull,
      [
        citation.excerptBefore,
        citation.excerptMatch,
        citation.excerptAfter,
      ].whereType<String>().join(),
      citation.quote,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).firstOrNull;
    final text = (passage?.content ?? excerpt)
        ?.replaceAll('**问**', '问')
        .replaceAll('**答**', '答');
    final match = text == null ? null : citationHighlight(text, citation);
    final open = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (location != null)
              Text(location, style: Theme.of(dialog).textTheme.bodySmall),
            const SizedBox(height: 14),
            Text(
              passage != null
                  ? copy.localized('规则库整理内容', 'Published rule passage')
                  : copy.localized(
                      '暂时无法读取该版本的原文',
                      'This edition is currently unavailable',
                    ),
              style: Theme.of(dialog).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            if (text != null && match != null)
              CitationHighlightText(text, match)
            else if (text != null)
              SelectableText(text)
            else
              Text(
                copy.localized(
                  '该引用没有可用摘录，请检查资料版本或稍后重试。',
                  'No excerpt is available. Check the edition or try again later.',
                ),
              ),
          ],
        ),
        actions: [
          if (uri != null)
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy.localized('打开来源网页', 'Open source website')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy.localized('关闭', 'Close')),
          ),
        ],
      ),
    );
    if (open == true && uri != null && mounted && current()) {
      await _openReferenceLink(uri, current);
    }
  }

  Future<void> _openReferenceLink(Uri uri, bool Function() current) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // A system browser handler may be unavailable.
    }
    if (!mounted || !current()) return;
    final copy = _history.copy;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(copy.localized('无法打开链接', 'Could not open link')),
        action: SnackBarAction(
          label: copy.localized('复制链接', 'Copy link'),
          onPressed: () =>
              unawaited(Clipboard.setData(ClipboardData(text: uri.toString()))),
        ),
      ),
    );
  }

  Future<void> deleteConversation() async {
    final owner = session;
    if (owner.changing) return;
    final version = owner.selectionVersion;
    final conversation = _history.selectedConversation;
    if (conversation == null) return;
    final copy = _history.copy;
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
        owner != session ||
        !owner.isCurrent(version)) {
      return;
    }
    try {
      await owner.deleteConversation(conversation.id);
    } catch (_) {
      if (mounted && owner.isCurrent(version)) {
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
    }
  }
}

({DocumentRenderType type, String ext}) sniffPublishedDocumentType(
  List<int> bytes, {
  String? pathHint,
  String? documentTypeHint,
}) {
  if (bytes.length >= 5 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46 &&
      bytes[4] == 0x2D) {
    return (type: DocumentRenderType.pdf, ext: 'pdf');
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return (type: DocumentRenderType.image, ext: 'png');
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return (type: DocumentRenderType.image, ext: 'jpg');
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38) {
    return (type: DocumentRenderType.image, ext: 'gif');
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return (type: DocumentRenderType.image, ext: 'webp');
  }
  if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
    return (type: DocumentRenderType.image, ext: 'bmp');
  }
  final String normalizedDocType = (documentTypeHint ?? '')
      .toLowerCase()
      .trim();
  final String normalizedHint = (pathHint ?? '').toLowerCase().trim();
  if (normalizedDocType == 'faq' &&
      (normalizedHint.endsWith('.json') || looksLikeStructuredFaqJson(bytes))) {
    return (type: DocumentRenderType.faqJson, ext: 'json');
  }
  if (looksLikeStructuredFaqJson(bytes)) {
    return (type: DocumentRenderType.faqJson, ext: 'json');
  }
  final String head = utf8
      .decode(bytes.take(256).toList(growable: false), allowMalformed: true)
      .trimLeft()
      .toLowerCase();
  if (head.startsWith('<!doctype html') ||
      head.startsWith('<html') ||
      head.startsWith('<head') ||
      head.startsWith('<body')) {
    return (type: DocumentRenderType.html, ext: 'html');
  }
  if (normalizedHint.endsWith('.txt')) {
    return (type: DocumentRenderType.text, ext: 'txt');
  }
  if (normalizedHint.endsWith('.html') || normalizedHint.endsWith('.htm')) {
    return (type: DocumentRenderType.html, ext: 'html');
  }
  return (type: DocumentRenderType.markdown, ext: 'md');
}

/// Keep the subscription on the live row, including its initially empty
/// placeholder. Historical rows never subscribe or replay their entrance.
Widget assistantMessageRow({
  required String conversationId,
  required ChatMessage message,
  required bool showRun,

  required Widget Function(ChatMessage) builder,
}) {
  if (!message.isStreaming) return builder(message);
  return Consumer(
    builder: (context, ref, _) {
      final provider = streamingReplyProvider(conversationId);

      final current = ref.watch(provider);
      final draft = current?.id == message.id ? current! : message;
      if (draft.text.trim().isEmpty && showRun) return const SizedBox.shrink();
      return builder(draft);
    },
  );
}

TextRange? citationHighlight(String text, RuleCitation citation) {
  for (final candidate in [citation.excerptMatch, citation.quote]) {
    final value = candidate?.trim();
    if (value == null || value.isEmpty) continue;
    final exact = text.indexOf(value);
    if (exact >= 0) return TextRange(start: exact, end: exact + value.length);
    final pattern = value.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+');
    final found = RegExp(pattern, caseSensitive: false).firstMatch(text);
    if (found != null) return TextRange(start: found.start, end: found.end);
  }
  return null;
}

class CitationHighlightText extends StatefulWidget {
  const CitationHighlightText(this.text, this.range, {super.key});
  final String text;
  final TextRange range;
  @override
  State<CitationHighlightText> createState() => _CitationHighlightTextState();
}

class _CitationHighlightTextState extends State<CitationHighlightText> {
  final _paragraph = GlobalKey();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final render = _paragraph.currentContext?.findRenderObject();
      if (render is! RenderParagraph || !render.hasSize) return;
      final boxes = render.getBoxesForSelection(
        TextSelection(
          baseOffset: widget.range.start,
          extentOffset: widget.range.end,
        ),
      );
      if (boxes.isEmpty) return;
      final position = Scrollable.maybeOf(context)?.position;
      final viewport = RenderAbstractViewport.maybeOf(render);
      if (position == null ||
          viewport == null ||
          !position.hasContentDimensions) {
        return;
      }
      final target = viewport
          .getOffsetToReveal(render, .25, rect: boxes.first.toRect())
          .offset;
      position.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final range = widget.range;
    return SelectionArea(
      child: Builder(
        builder: (context) => RichText(
          key: _paragraph,
          selectionRegistrar: SelectionContainer.maybeOf(context),
          selectionColor:
              DefaultSelectionStyle.of(context).selectionColor ??
              colors.primaryContainer,
          textScaler: MediaQuery.textScalerOf(context),
          text: TextSpan(
            style: DefaultTextStyle.of(context).style,
            children: [
              TextSpan(text: range.textBefore(widget.text)),
              TextSpan(
                text: range.textInside(widget.text),
                style: TextStyle(
                  backgroundColor: colors.primaryContainer,
                  color: colors.onPrimaryContainer,
                  fontWeight: FontWeight.bold,
                ),
              ),
              TextSpan(text: range.textAfter(widget.text)),
            ],
          ),
        ),
      ),
    );
  }
}
