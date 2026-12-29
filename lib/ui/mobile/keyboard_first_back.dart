import 'package:flutter/material.dart';

/// Nested scaffolds can consume the inset before the chat sees it.
class KeyboardFirstBack extends StatelessWidget {
  const KeyboardFirstBack({
    super.key,
    required this.child,
    this.keyboardVisible,
  });

  final Widget child;
  final bool? keyboardVisible;

  @override
  Widget build(BuildContext context) {
    final visible =
        keyboardVisible ??
        (MediaQuery.viewInsetsOf(context).bottom > 0 ||
            View.of(context).viewInsets.bottom > 0);
    return PopScope<Object?>(
      canPop: !visible,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && visible) FocusScope.of(context).unfocus();
      },
      child: child,
    );
  }
}
