import 'package:flutter/widgets.dart';

/// Moves within the active TV document, independent of the focused control.
class DocumentPageIntent extends Intent {
  const DocumentPageIntent(this.direction);

  final int direction;
}
