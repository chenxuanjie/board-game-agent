import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../../../features/assistant/models/ai_run.dart';
import '../../../features/assistant/models/chat_message.dart';

/// Coordinates automatic scrolling without taking over a user's drag or wheel.
class AssistantScrollFollowController extends ChangeNotifier {
  AssistantScrollFollowController({
    required this.scrollController,
    required this.animationDuration,
    this.onScrolled,
    this.anchorOffset,
  }) {
    scrollController.addListener(_positionChanged);
  }

  final ScrollController scrollController;
  final Duration Function() animationDuration;
  final VoidCallback? onScrolled;
  final double? Function()? anchorOffset;

  bool get isFollowing => _following;
  bool get showJumpToBottom => _showJump || _hasNewContent;
  bool get hasNewContent => _hasNewContent;

  bool _following = true;
  bool _showJump = false;
  bool _hasNewContent = false;
  bool _userDragging = false;
  bool _programmatic = false;
  bool _running = false;
  bool _disposed = false;
  int _epoch = 0;
  int _animation = 0;
  int? _scheduledEpoch;
  double? _viewportDimension;
  double? _viewportWidth;
  Timer? _settling;
  ({int count, ChatMessage? tail, int events, AiRunEvent? event, bool running})?
  _content;

  void updateContent({
    required List<ChatMessage> messages,
    required List<AiRunEvent> events,
    required bool isRunning,
  }) {
    final previous = _content;
    final tail = messages.lastOrNull;
    final next = (
      count: messages.length,
      tail: tail,
      events: events.length,
      event: events.lastOrNull,
      running: isRunning,
    );
    _content = next;
    _running = isRunning;
    if (previous == null || next == previous) return;

    final newContent =
        messages.length > previous.count ||
        (tail != null &&
            (tail.id != previous.tail?.id ||
                tail.text.length > (previous.tail?.text.length ?? 0)));
    if (!_following && newContent && !_hasNewContent) {
      _hasNewContent = true;
      notifyListeners();
    }
    // Allow the final action/reference expansion to finish measuring. An old
    // lazy item changing the extent outside this window cannot pull us down.
    _allowSettling();
    _scheduleScroll();
  }

  void _allowSettling() {
    _settling?.cancel();
    _settling = Timer(const Duration(milliseconds: 400), () {
      _settling = null;
    });
  }

  void restore({double? offset, bool hasNewContent = false}) {
    final epoch = ++_epoch;
    _animation++;
    _programmatic = false;
    _content = null;
    _running = false;
    _userDragging = false;
    _viewportDimension = null;
    _viewportWidth = null;
    _following = offset == null;
    _hasNewContent = hasNewContent;
    _showJump = false;
    _allowSettling();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canScroll(epoch)) return;
      if (offset == null) {
        _scrollToBottom(animated: false);
      } else {
        _restoreOffset(epoch, offset, 8);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    notifyListeners();
  }

  void _restoreOffset(int epoch, double offset, int remaining) {
    final position = scrollController.position;
    final target = offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _programmatic = true;
    try {
      scrollController.jumpTo(target);
    } finally {
      _programmatic = false;
    }
    _positionChanged();
    if (anchorOffset != null && remaining > 0) {
      _scheduleAnchor(epoch, remaining);
    }
  }

  void _scheduleAnchor(int epoch, int remaining) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canScroll(epoch)) return;
      final next = anchorOffset?.call();
      if (next == null) return;
      final p = scrollController.position;
      if ((next.clamp(p.minScrollExtent, p.maxScrollExtent) - p.pixels).abs() <
          .5) {
        return;
      }
      _restoreOffset(epoch, next, remaining - 1);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void pauseFollowing() {
    _epoch++;
    _animation++;
    _programmatic = false;
    _following = false;
    _positionChanged();
  }

  void followLatest({bool animated = true}) {
    _epoch++;
    _following = true;
    _hasNewContent = false;
    _showJump = false;
    _allowSettling();
    notifyListeners();
    _scheduleScroll(animated: animated);
  }

  bool handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 ||
        axisDirectionToAxis(notification.metrics.axisDirection) !=
            Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
      _epoch++;
      _animation++;
      _programmatic = false;
    }
    final metrics = notification.metrics;
    final insideBottom = metrics.pixels < metrics.maxScrollExtent - 1;
    if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      // Wheel input can interrupt animateTo without any dragDetails. These
      // direction notifications come from the user, not our driven animation.
      if (_programmatic) {
        _animation++;
        _programmatic = false;
      }
      if (notification.direction == ScrollDirection.forward && insideBottom) {
        pauseFollowing();
      }
    }
    if (notification is ScrollUpdateNotification && !_programmatic) {
      _epoch++;
      onScrolled?.call();
      final delta = notification.scrollDelta ?? 0;
      if (delta < 0 && insideBottom) {
        pauseFollowing();
      } else if (delta > 0 && metrics.extentAfter <= 16) {
        final hadNewContent = _hasNewContent;
        _following = true;
        _hasNewContent = false;
        _positionChanged();
        if (hadNewContent) notifyListeners();
      }
    }
    if (notification is ScrollEndNotification) {
      _userDragging = false;
      if (_following) _scheduleScroll();
    }
    return false;
  }

  void handleMetricsNotification(ScrollMetricsNotification notification) {
    if (notification.depth != 0 ||
        axisDirectionToAxis(notification.metrics.axisDirection) !=
            Axis.vertical) {
      return;
    }
    // The message column can resize independently of the window, e.g. when
    // toggling the history panel. Never interrupt a drag or an active jump.
    final width = notification.context.size?.width;
    if (_viewportWidth != null &&
        width != _viewportWidth &&
        !_following &&
        !_userDragging &&
        !_programmatic &&
        anchorOffset != null) {
      _scheduleAnchor(++_epoch, 8);
    }
    _viewportWidth = width;
    final dimension = notification.metrics.viewportDimension;
    final viewportChanged = _viewportDimension != dimension;
    _viewportDimension = dimension;
    if (viewportChanged || _running || _settling != null) _scheduleScroll();
  }

  void _positionChanged() {
    if (_disposed || !scrollController.hasClients) return;
    final before = (showJumpToBottom, _hasNewContent);
    final after = scrollController.position.extentAfter;
    if (after >= 96) {
      _showJump = true;
    } else if (after <= 24) {
      _showJump = false;
    }
    if (_following && after <= 16) _hasNewContent = false;
    if (before != (showJumpToBottom, _hasNewContent)) notifyListeners();
  }

  bool _canScroll(int epoch) =>
      !_disposed &&
      epoch == _epoch &&
      !_userDragging &&
      scrollController.hasClients;

  void _scheduleScroll({bool animated = false}) {
    if (_disposed || !_following || _userDragging || _programmatic) return;
    final epoch = _epoch;
    if (_scheduledEpoch == epoch) return;
    _scheduledEpoch = epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scheduledEpoch == epoch) _scheduledEpoch = null;
      if (_canScroll(epoch) && _following) {
        unawaited(_scrollToBottom(animated: animated));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _scrollToBottom({required bool animated}) async {
    final position = scrollController.position;
    final target = position.maxScrollExtent;
    if ((target - position.pixels).abs() < .5) return;
    final animation = ++_animation;
    _programmatic = true;
    try {
      final duration = animationDuration();
      if (animated && duration != Duration.zero) {
        await scrollController.animateTo(
          target,
          duration: duration,
          curve: Curves.easeOut,
        );
      } else {
        scrollController.jumpTo(target);
      }
    } finally {
      if (animation == _animation) {
        _programmatic = false;
        if (!_disposed) _scheduleScroll();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _settling?.cancel();
    scrollController.removeListener(_positionChanged);
    super.dispose();
  }
}
