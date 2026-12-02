import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_palette.dart';

bool scrollRemoteViewport(ScrollController controller, double fraction) {
  if (!controller.hasClients) return false;
  final position = controller.position;
  if (!position.hasContentDimensions) return false;
  final next = (position.pixels + position.viewportDimension * fraction).clamp(
    position.minScrollExtent,
    position.maxScrollExtent,
  );
  if (next == position.pixels) return false;
  position.jumpTo(next);
  return true;
}

/// Lets the directional pad read this viewport and leave it at either end.
class RemoteScrollView extends StatefulWidget {
  const RemoteScrollView({
    super.key,
    required this.child,
    this.padding,
    this.autofocus = false,
    this.controller,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool autofocus;
  final ScrollController? controller;

  @override
  State<RemoteScrollView> createState() => _RemoteScrollViewState();
}

class _RemoteScrollViewState extends State<RemoteScrollView> {
  final _ownedController = ScrollController();
  ScrollController get _scroll => widget.controller ?? _ownedController;
  bool _focused = false;

  @override
  void dispose() {
    _ownedController.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    return direction != 0 && scrollRemoteViewport(_scroll, direction * .65)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: widget.autofocus,
      descendantsAreFocusable: false,
      onKeyEvent: _onKey,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: _focused
              ? Border.all(color: AppPalette.of(context).focusRing, width: 2)
              : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          interactive: false,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: widget.padding,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
