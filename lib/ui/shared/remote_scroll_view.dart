import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_palette.dart';

/// Lets the directional pad read this viewport and leave it at either end.
class RemoteScrollView extends StatefulWidget {
  const RemoteScrollView({
    super.key,
    required this.child,
    this.padding,
    this.autofocus = false,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool autofocus;

  @override
  State<RemoteScrollView> createState() => _RemoteScrollViewState();
}

class _RemoteScrollViewState extends State<RemoteScrollView> {
  final _scroll = ScrollController();
  bool _focused = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    final position = _scroll.position;
    if (!position.hasContentDimensions) return KeyEventResult.ignored;
    final next =
        (position.pixels + direction * position.viewportDimension * .65).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    if (next == position.pixels) return KeyEventResult.ignored;
    position.jumpTo(next);
    return KeyEventResult.handled;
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
