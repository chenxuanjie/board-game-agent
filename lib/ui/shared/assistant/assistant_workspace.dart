import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantScrollFollowController,
        AssistantRecordingBanner,
        AssistantCitationLink,
        AssistantSearchEntry,
        showAssistantMessageSearchDialog;

import '../../../app/state/app_controller.dart';
import '../../../app/state/assistant_session_controller.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/chat_message.dart';
import '../../../features/assistant/models/rule_document_title.dart';
import '../../../features/library/models/resolved_document.dart';
import '../app_modals.dart';
import 'assistant_presentation.dart';
import 'assistant_theme.dart';
import 'assistant_reference.dart';
import '../documents/document_viewer_launcher.dart';

typedef AssistantDocumentReference = ({
  ResolvedDocument document,
  String title,
  DocumentHighlightTarget target,
});

/// Shared binding for desktop, mobile and both spatial layouts. Only handles
/// that belong to a mounted widget live here. Never save state on disposal:
/// the next layout can already be mounted by then.
mixin AssistantWorkspace<T extends StatefulWidget> on State<T> {
  AppController get controller;
  bool get useGlobalMode =>
      controller.selectedConversationId == null ||
      controller.selectedConversationIsGlobal;
  String? get initialDraft => null;
  void onConversationChanged() {}
  void onSubmitting() {}
  final composerKey = GlobalKey<AssistantComposerState>();
  AssistantSessionController get session => _app.assistantSession;
  String? get searchHighlight => session.highlight?.id;
  ({String id, int serial})? _shown;
  bool _changing = false;
  bool _ensureScheduled = false;

  // Also handles restored destinations and the first frame after an account
  // switch. The workspace can be disposed or rebound before the callback.
  Widget assistantLoading() {
    final owner = controller;
    final switching = owner.isSwitchingIdentityScope;
    if (!switching && !_ensureScheduled) {
      _ensureScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ensureScheduled = false;
        if (mounted) controller.ensureAssistantSession();
      });
    }
    return Center(
      child: CircularProgressIndicator(
        semanticsLabel: switching
            ? owner.copy.localized('正在切换账号会话', 'Switching accounts')
            : owner.copy.localized('正在打开助手', 'Opening assistant'),
      ),
    );
  }

  final draftController = TextEditingController();
  final scrollController = ScrollController(keepScrollOffset: false);
  final messageKeys = <String, GlobalKey>{};
  final knownMessages = <String>{};
  late final AssistantScrollFollowController scrollFollow;
  late AppController _app;
  late AssistantConversationView _view;

  @override
  void initState() {
    super.initState();
    scrollFollow = AssistantScrollFollowController(
      scrollController: scrollController,
      animationDuration: () => AppMotion.duration(context, AppMotion.content),
      messageKeys: messageKeys,
      messageIds: () => controller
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
    if (_app != controller) {
      _unbind();
      _bind();
      onConversationChanged();
    }
  }

  void _bind() {
    _app = controller;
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
    _app.addListener(_appChanged);
    _app.assistantContentChanges.addListener(_updateContent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(controller.ai.ensureAiModelsLoaded());
    });
  }

  void _unbind() {
    session.removeListener(_sessionChanged);
    session.draftChanges.removeListener(_syncDraft);
    _app.removeListener(_appChanged);
    _app.assistantContentChanges.removeListener(_updateContent);
    session.detach();
  }

  @override
  void dispose() {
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
        controller
            .messagesForContext(useGlobalMode: useGlobalMode)
            .map((m) => m.id),
      );
    scrollFollow.restore(_view);
    _updateContent();
  }

  void _appChanged() {
    unawaited(controller.ai.ensureAiModelsLoaded());
    _updateContent();
    setState(() {});
  }

  void _updateContent() {
    final global = useGlobalMode;
    final messages = controller.messagesForContext(useGlobalMode: global);
    final events = controller.aiRunEventsForContext(useGlobalMode: global);
    final last = messages.lastOrNull;
    scrollFollow.updateContent(
      count: messages.length,
      lastId: last?.id,
      lastText: last?.text,
      activity: (events.length, events.lastOrNull),
      isRunning: controller.isSendingForContext(useGlobalMode: global),
    );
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
        _notice(controller.copy.conversationSaveFailed);
      }
    }
  }

  Future<void> send() => _submit();
  Future<void> retry(ChatMessage message) => _submit(message);

  Future<void> _submit([ChatMessage? retry]) async {
    final owner = session;
    final version = owner.selectionVersion;
    if (controller.ai.hasSelectedAiModel &&
        !controller.isSendingForContext(useGlobalMode: useGlobalMode)) {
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
        builder: (context, value, _) => ValueListenableBuilder<double>(
          valueListenable: controller.speechLevelListenable,
          builder: (context, level, _) => AssistantRecordingBanner(
            desktop: desktop,
            level: level,
            copy: controller.copy.assistantCopy,
            appearance: AppPalette.of(context).assistantAppearance,
            hint: controller.copy.assistantRecordingHint,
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
          controller.copy.localized(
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
    final messages = controller.messagesForContext(
      useGlobalMode: useGlobalMode,
    );
    if (messages.isEmpty) return;
    final copy = controller.copy;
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
            controller.copy.localized(
              '暂时无法定位消息',
              'Could not locate this message',
            ),
          ),
        ),
      );
    }
  }

  bool openingReference = false;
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
    final owner = controller;
    final conversation = controller.selectedConversationId;
    final identity = controller.identityUserId;
    bool current() =>
        mounted &&
        owner == controller &&
        controller.selectedConversationId == conversation &&
        controller.identityUserId == identity &&
        !controller.isSwitchingIdentityScope;
    final citation = index < message.citations.length
        ? message.citations[index]
        : null;
    final evidence = citation == null
        ? message.evidence[index - message.citations.length]
        : null;
    setState(() => openingReference = true);
    try {
      await session.stopDictation();
      if (!mounted || !current()) return;
      final resource = findAssistantReferenceResource(
        controller.resources.libraryResources,
        path: citation?.path ?? evidence?.sourcePath,
        sourceId: citation?.sourceId,
      );
      final uri = AssistantCitationLink.parse(citation?.url);
      if (citation?.sourceType == 'web' || (resource == null && uri != null)) {
        if (uri == null) throw StateError('Invalid source URL');
        await _openReferenceLink(uri, current);
        return;
      }
      if (resource == null) throw StateError('Source unavailable');
      final document = await controller.documents.resolveLibraryResource(
        resource,
      );
      if (!current()) return;
      if (document == null) throw StateError('Source unavailable');
      final reference = (
        document: document,
        title: ruleDocumentTitle(
          resource.remotePath,
          title: resource.title,
          language: controller.language,
        ),
        target: DocumentHighlightTarget(
          page: citation?.page,
          section: citation?.section ?? evidence?.section,
          lineStart: citation?.lineStart ?? evidence?.lineStart,
          lineEnd: citation?.lineEnd ?? evidence?.lineEnd,
          quote: citation?.quote ?? evidence?.excerpt,
        ),
      );
      setState(() => openingReference = false);
      if (preview?.call(reference) == true || !mounted) return;
      await DocumentViewerLauncher.open(
        context,
        controller: controller,
        document: reference.document,
        title: reference.title,
        target: reference.target,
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
      if (mounted && openingReference) {
        setState(() => openingReference = false);
      }
    }
  }

  Future<void> _openReferenceLink(Uri uri, bool Function() current) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // A system browser handler may be unavailable.
    }
    if (!mounted || !current()) return;
    final copy = controller.copy;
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
    final conversation = controller.selectedConversation;
    if (conversation == null) return;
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
