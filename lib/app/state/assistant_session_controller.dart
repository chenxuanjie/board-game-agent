import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A null reading position means the user is following the latest response.
typedef AssistantReadingPosition = ({
  double offset,
  String? messageId,
  double fraction,
  bool hasNewContent,
});

/// In-memory state only. No widget handles, messages or account data stores.
class AssistantConversationView {
  AssistantConversationView._(this.id);

  final String? id;
  TextEditingValue _draft = TextEditingValue.empty;
  TextEditingValue get draft => _draft;
  AssistantReadingPosition? reading;
}

class AssistantSessionController extends ChangeNotifier {
  final _views = <String, AssistantConversationView>{};
  var _current = AssistantConversationView._(null);
  AssistantConversationView get current => _current;
  int _epoch = 0;

  /// AppController owns selection. A layout change never selects a conversation.
  void synchronize({
    required int epoch,
    required String? selectedId,
    required bool Function(String) containsConversation,
  }) {
    final reset = epoch != _epoch;
    if (reset) {
      _epoch = epoch;
      _views.clear();
    } else {
      _views.removeWhere((id, _) => !containsConversation(id));
    }
    if (!reset &&
        _current.id == selectedId &&
        (selectedId == null || _views.containsKey(selectedId))) {
      return;
    }
    _current = selectedId == null
        ? AssistantConversationView._(null)
        : _views.putIfAbsent(
            selectedId,
            () => AssistantConversationView._(selectedId),
          );
    notifyListeners();
  }

  void edit(AssistantConversationView view, TextEditingValue value) {
    if (view != current) return;
    // IME composition belongs to the mounted text input connection.
    final draft = value.copyWith(composing: TextRange.empty);
    if (draft == view.draft) return;
    view._draft = draft;
    notifyListeners();
  }
}
