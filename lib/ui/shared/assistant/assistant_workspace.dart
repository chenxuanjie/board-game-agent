import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../../app/state/app_controller.dart';
import '../../../app/state/assistant_session_controller.dart';
import '../../../core/theme/app_motion.dart';
import 'assistant_dictation_session.dart';
import 'assistant_scroll_follow_controller.dart';

/// Shared binding for desktop, mobile and both spatial layouts. Only handles
/// that belong to a mounted widget live here. Never save state on disposal:
/// the next layout can already be mounted by then.
mixin AssistantWorkspace<T extends StatefulWidget> on State<T> {
  AppController get controller;
  bool get useGlobalMode => controller.selectedConversationIsGlobal;
  String? get initialDraft => null;
  void onConversationChanged();

  final draftController = TextEditingController();
  final scrollController = ScrollController(keepScrollOffset: false);
  final messageKeys = <String, GlobalKey>{};
  final knownMessages = <String>{};
  late final AssistantScrollFollowController scrollFollow;
  late AssistantDictationSession dictation;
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
    dictation = AssistantDictationSession(
      controller: _app,
      draft: draftController,
    );
    _view = _app.assistantSession.current;
    final seed = initialDraft;
    if (seed != null && _view.draft == TextEditingValue.empty) {
      _app.assistantSession.edit(_view, TextEditingValue(text: seed));
    }
    _restore();
    _app.assistantSession.addListener(_sessionChanged);
    _app.addListener(_appChanged);
    _app.assistantContentChanges.addListener(_updateContent);
  }

  void _unbind() {
    _app.assistantSession.removeListener(_sessionChanged);
    _app.removeListener(_appChanged);
    _app.assistantContentChanges.removeListener(_updateContent);
    dictation.dispose();
  }

  @override
  void dispose() {
    _unbind();
    draftController.dispose();
    scrollFollow.dispose();
    scrollController.dispose();
    super.dispose();
  }

  void _edit() => _app.assistantSession.edit(_view, draftController.value);

  void _sessionChanged() {
    final current = _app.assistantSession.current;
    if (current != _view) {
      onConversationChanged();
      _view = current;
      _restore();
    } else if (draftController.value.copyWith(composing: TextRange.empty) !=
        current.draft) {
      draftController.value = current.draft;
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
}
