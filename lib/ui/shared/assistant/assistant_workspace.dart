import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../../app/state/app_controller.dart';
import '../../../app/state/assistant_session_controller.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/chat_message.dart';
import '../app_modals.dart';
import 'assistant_presentation.dart';
import 'conversation_search_dialog.dart';
import 'assistant_scroll_follow_controller.dart';

/// Shared binding for desktop, mobile and both spatial layouts. Only handles
/// that belong to a mounted widget live here. Never save state on disposal:
/// the next layout can already be mounted by then.
mixin AssistantWorkspace<T extends StatefulWidget> on State<T> {
  AppController get controller;
  bool get useGlobalMode => controller.selectedConversationIsGlobal;
  String? get initialDraft => null;
  void onConversationChanged() {}
  void onSubmitting() {}
  final composerKey = GlobalKey<AssistantComposerState>();
  AssistantSessionController get session => _app.assistantSession;
  String? get searchHighlight => session.highlight?.id;
  ({String id, int serial})? _shown;
  bool _changing = false;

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
      onScrolled: _scheduleReadingUpdate,
      anchorOffset: () {
        final reading = _view.reading;
        return reading?.messageId == null ? null : _anchorOffset(reading!);
      },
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
    _scheduled = null;
    draftController.value = _view.draft;
    messageKeys.clear();
    knownMessages
      ..clear()
      ..addAll(
        controller
            .messagesForContext(useGlobalMode: useGlobalMode)
            .map((m) => m.id),
      );
    final reading = _view.reading;
    scrollFollow.restore(
      offset: reading?.offset,
      hasNewContent: reading?.hasNewContent ?? false,
    );
    _updateContent();
  }

  void _appChanged() {
    _updateContent();
    setState(() {});
  }

  void _updateContent() {
    final global = useGlobalMode;
    scrollFollow.updateContent(
      messages: controller.messagesForContext(useGlobalMode: global),
      events: controller.aiRunEventsForContext(useGlobalMode: global),
      isRunning: controller.isSendingForContext(useGlobalMode: global),
    );
  }

  void _followChanged() {
    final reading = _view.reading;
    if (scrollFollow.isFollowing) {
      _view.reading = null;
    } else if (reading != null &&
        reading.hasNewContent != scrollFollow.hasNewContent) {
      _view.reading = (
        offset: reading.offset,
        messageId: reading.messageId,
        fraction: reading.fraction,
        hasNewContent: scrollFollow.hasNewContent,
      );
    }
    setState(() {});
  }

  // Read geometry after layout, at most once per frame. Keep a point inside
  // the message near the upper third, clear of the floating mobile header.
  AssistantConversationView? _scheduled;
  void _scheduleReadingUpdate() {
    final view = _view;
    if (_scheduled == view) return;
    _scheduled = view;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scheduled != view || view != _view) return;
      _scheduled = null;
      if (!scrollController.hasClients) return;
      if (scrollFollow.isFollowing) {
        view.reading = null;
        return;
      }
      final position = scrollController.position;
      final point = position.pixels + position.viewportDimension / 3;
      String? id;
      var fraction = 0.0;
      var distance = double.infinity;
      for (final entry in _bounds().entries) {
        final box = entry.value;
        final y = point.clamp(box.top, box.bottom);
        if ((point - y).abs() >= distance) continue;
        distance = (point - y).abs();
        id = entry.key;
        fraction = (y - box.top) / box.height;
      }
      view.reading = (
        offset: position.pixels,
        messageId: id,
        fraction: fraction,
        hasNewContent: scrollFollow.hasNewContent,
      );
    });
  }

  Map<String, Rect> _bounds() {
    final result = <String, Rect>{};
    for (final entry in messageKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is! RenderBox ||
          !box.attached ||
          !box.hasSize ||
          box.size.height <= 0) {
        continue;
      }
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null) continue;
      final top = viewport.getOffsetToReveal(box, 0).offset;
      result[entry.key] = Offset(0, top) & box.size;
    }
    return result;
  }

  double? _anchorOffset(AssistantReadingPosition reading) {
    final bounds = _bounds();
    final target = bounds[reading.messageId];
    if (target != null) {
      return target.top +
          target.height * reading.fraction -
          scrollController.position.viewportDimension / 3;
    }
    // Lazy list: estimate the next jump from the mounted rows, then refine
    // using the actual extent once the requested message has been laid out.
    final messages = controller.messagesForContext(
      useGlobalMode: useGlobalMode,
    );
    final index = messages.indexWhere((m) => m.id == reading.messageId);
    if (index < 0 || bounds.isEmpty) return null;
    final first = messages.indexWhere((m) => bounds.containsKey(m.id));
    final last = messages.lastIndexWhere((m) => bounds.containsKey(m.id));
    if (first < 0) return null;
    final top = bounds[messages[first].id]!.top;
    final bottom = bounds[messages[last].id]!.bottom;
    return top + (index - first) * (bottom - top) / (last - first + 1);
  }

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
      if (mounted && created && owner == session) {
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
    if (controller.hasSelectedAiModel &&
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
    final target = await showAppDialog<String>(
      context: context,
      builder: (_) => ConversationSearchDialog(
        messages: List.of(messages),
        copy: controller.copy,
      ),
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

  Future<void> _jumpAndLayout(double offset) {
    scrollController.jumpTo(offset);
    // We may already be in a post-frame callback. endOfFrame alone does
    // not request another frame if the scroll offset is unchanged.
    WidgetsBinding.instance.ensureVisualUpdate();
    return WidgetsBinding.instance.endOfFrame;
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
    scrollFollow.pauseFollowing();
    if (messageKeys[messageId]?.currentContext == null &&
        scrollController.position.pixels != 0) {
      await _jumpAndLayout(0);
    }
    // The list is lazy. Step by less than a viewport so no rows are skipped.
    for (var step = 0; step < 500; step++) {
      if (!active()) return;
      final targetContext = messageKeys[messageId]?.currentContext;
      if (targetContext != null && targetContext.mounted && mounted) {
        await Scrollable.ensureVisible(
          targetContext,
          alignment: .2,
          duration: AppMotion.duration(context, AppMotion.content),
          curve: AppMotion.curve,
        );
        if (active()) owner.finishReveal(request.serial, found: true);
        return;
      }
      final position = scrollController.position;
      final next = (position.pixels + position.viewportDimension * .8).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if (next <= position.pixels) break;
      await _jumpAndLayout(next);
    }
    if (mounted && active()) {
      owner.finishReveal(request.serial, found: false);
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
