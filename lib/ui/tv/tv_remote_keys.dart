import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../features/identity/services/tv_pairing_client.dart';
import '../shared/documents/document_page_intent.dart';

Future<void> handleTvRemoteKey(
  BuildContext context,
  TvRemoteKey key, {
  required VoidCallback focusContent,
  required VoidCallback onDiscover,
}) async {
  if (key == TvRemoteKey.home) {
    onDiscover();
    return;
  }
  final navigator = Navigator.of(context);
  final focusManager = FocusManager.instance;
  var node = focusManager.primaryFocus;
  if ((node == null || node is FocusScopeNode) &&
      ModalRoute.isCurrentOf(context) == true &&
      key != TvRemoteKey.back) {
    focusContent();
    focusManager.applyFocusChangesIfNeeded();
    node = focusManager.primaryFocus;
  }
  final focus = node?.context;
  if (node == null || focus == null || Navigator.maybeOf(focus) != navigator) {
    return;
  }
  if (key == TvRemoteKey.back) {
    await navigator.maybePop();
    return;
  }
  if (key == TvRemoteKey.previousPage || key == TvRemoteKey.nextPage) {
    final result = Actions.maybeInvoke(
      focus,
      DocumentPageIntent(key == TvRemoteKey.previousPage ? -1 : 1),
    );
    if (result is Future<void>) await result;
    return;
  }
  final (physical, logical) = switch (key) {
    TvRemoteKey.up => (PhysicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp),
    TvRemoteKey.down => (
      PhysicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
    ),
    TvRemoteKey.left => (
      PhysicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowLeft,
    ),
    TvRemoteKey.right => (
      PhysicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowRight,
    ),
    TvRemoteKey.select => (
      PhysicalKeyboardKey.select,
      LogicalKeyboardKey.select,
    ),
    TvRemoteKey.back ||
    TvRemoteKey.home ||
    TvRemoteKey.previousPage ||
    TvRemoteKey.nextPage => throw StateError(
      'The active TV route handles this command',
    ),
  };
  final event = KeyDownEvent(
    physicalKey: physical,
    logicalKey: logical,
    timeStamp: Duration.zero,
  );
  // Use the focused TV control and its Flutter shortcuts without changing
  // the platform keyboard state.
  for (final target in [node, ...node.ancestors]) {
    final result = target.onKeyEvent?.call(target, event);
    if (result == KeyEventResult.handled ||
        result == KeyEventResult.skipRemainingHandlers) {
      break;
    }
  }
  focusManager.applyFocusChangesIfNeeded();
}
