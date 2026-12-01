import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_palette.dart';

class TvFocusButton extends StatefulWidget {
  const TvFocusButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.emphasized = false,
    this.onLeft,
    this.onRight,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final bool emphasized;
  final VoidCallback? onLeft;
  final VoidCallback? onRight;

  @override
  State<TvFocusButton> createState() => _TvFocusButtonState();
}

class _TvFocusButtonState extends State<TvFocusButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final border = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(
        color: _focused
            ? palette.focusRing
            : widget.selected
            ? palette.outline
            : Colors.transparent,
        width: 3,
      ),
    );
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final action = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowLeft => widget.onLeft,
          LogicalKeyboardKey.arrowRight => widget.onRight,
          _ => null,
        };
        if (action == null) return KeyEventResult.ignored;
        action();
        return KeyEventResult.handled;
      },
      child: Semantics(
        button: true,
        enabled: widget.onPressed != null,
        selected: widget.selected ? true : null,
        child: Material(
          color: _focused || widget.selected || widget.emphasized
              ? palette.secondaryContainer
              : palette.surface,
          shape: border,
          borderOnForeground: true,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            onFocusChange: (focused) => setState(() => _focused = focused),
            onTap: widget.onPressed,
            mouseCursor: widget.onPressed == null
                ? SystemMouseCursors.basic
                : SystemMouseCursors.click,
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: widget.onPressed == null
                    ? palette.disabledForeground
                    : palette.textPrimary,
              ),
              child: IconTheme.merge(
                data: IconThemeData(
                  color: widget.onPressed == null
                      ? palette.disabledForeground
                      : palette.secondary,
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
