import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/assistant/models/assistant_mode.dart';
import '../../features/assistant/models/chat_message.dart';
import 'app_controller.dart';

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
  int _revision = 0;
  bool _submitting = false;
  bool _cancelling = false;
}

class AssistantSessionController extends ChangeNotifier {
  AssistantSessionController(this._app);
  final AppController _app;
  bool _disposed = false;
  int _selection = 0;
  int get selectionVersion => _selection;
  bool isCurrent(int version) =>
      !_disposed && !_app.isSwitchingIdentityScope && version == _selection;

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
      _creating = false;
      _deletingId = null;
    } else {
      _views.removeWhere((id, _) => !containsConversation(id));
    }
    if (_current._cancelling &&
        !reset &&
        _current.id == selectedId &&
        !_app.isSendingForContext(
          useGlobalMode: _app.selectedConversationIsGlobal,
        )) {
      _current._cancelling = false;
    }
    if (!reset &&
        _current.id == selectedId &&
        (selectedId == null || _views.containsKey(selectedId))) {
      return;
    }
    _selection++;
    _clearHighlight();
    if (reset) {
      // Account hand-off already cancels and drains the native voice service.
      _dictation = null;
    } else {
      _stopOwnedDictation();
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
    if (_disposed || view != current) return;
    // IME composition belongs to the mounted text input connection.
    final draft = value.copyWith(composing: TextRange.empty);
    if (draft == view.draft) return;
    if (_dictation != null && draft.text != view.draft.text) {
      _stopOwnedDictation();
    }
    _setDraft(view, draft);
  }

  void _setDraft(AssistantConversationView view, TextEditingValue draft) {
    view._draft = draft;
    view._revision++;
    if (view == current) _draftChanges.notifyListeners();
  }

  // Typing must not rebuild the history panel or the action menus.
  final _draftChanges = ChangeNotifier();
  Listenable get draftChanges => _draftChanges;

  bool _creating = false;
  String? _deletingId;
  bool get creating => _creating;
  String? get deletingId => _deletingId;
  bool get changing => creating || deletingId != null;

  void selectConversation(String id, {String? messageId}) {
    if (_disposed || _app.isSwitchingIdentityScope) return;
    _app.selectConversation(id);
    if (current.id == id && messageId != null) revealMessage(messageId);
  }

  Future<bool> createConversation({required bool useGlobalMode}) async {
    if (changing || !isCurrent(selectionVersion)) return false;
    final epoch = _epoch;
    _creating = true;
    notifyListeners();
    try {
      final id = await _app.createConversation(useGlobalMode: useGlobalMode);
      return !_disposed && epoch == _epoch && current.id == id;
    } finally {
      if (!_disposed && epoch == _epoch) {
        _creating = false;
        notifyListeners();
      }
    }
  }

  Future<bool> deleteConversation(String id) async {
    if (changing ||
        !isCurrent(selectionVersion) ||
        !_app.conversations.any((conversation) => conversation.id == id)) {
      return false;
    }
    final epoch = _epoch;
    _deletingId = id;
    notifyListeners();
    try {
      await _app.deleteConversation(id);
      return !_disposed && epoch == _epoch;
    } finally {
      if (!_disposed && epoch == _epoch) {
        _deletingId = null;
        notifyListeners();
      }
    }
  }

  /// Returns a validation notice for the originating view, if still active.
  /// Once accepted, the run and its persistence are owned by AppController.
  Future<String?> submit({
    required bool useGlobalMode,
    ChatMessage? retry,
  }) async {
    final view = current;
    final version = selectionVersion;
    final original = view.draft;
    if (!isCurrent(version) ||
        view._submitting ||
        (deletingId != null && deletingId == view.id) ||
        _app.isSendingForContext(useGlobalMode: useGlobalMode) ||
        (retry == null && original.text.trim().isEmpty)) {
      return null;
    }
    if (retry != null &&
        !_app
            .messagesForContext(useGlobalMode: useGlobalMode)
            .any(
              (m) =>
                  m.id == retry.id &&
                  m.canRetry &&
                  m.retryPrompt == retry.retryPrompt,
            )) {
      return null;
    }
    if (!_app.hasSelectedAiModel) return _app.copy.aiApiModelRequired;
    view._submitting = true;
    view._cancelling = false;
    final revision = view._revision;
    var accepted = false;
    try {
      if (retry == null) edit(view, TextEditingValue.empty);
      if (!isCurrent(version)) return null;
      accepted = retry == null
          ? await _app.sendPrompt(
              original.text.trim(),
              useGlobalMode: useGlobalMode,
            )
          : await _app.retryMessage(retry, useGlobalMode: useGlobalMode);
      if (accepted || !isCurrent(version)) return null;
      return _app.lastPromptSaveError ?? _app.aiConnectivityStatus.message;
    } finally {
      view._submitting = false;
      // A later edit, even if cleared again, takes precedence over rollback.
      if (!_disposed &&
          !accepted &&
          retry == null &&
          view._revision == revision + 1 &&
          (current == view || _views[view.id] == view)) {
        _setDraft(view, original);
      }
    }
  }

  Future<void> cancel({required bool useGlobalMode}) async {
    final view = current;
    if (!isCurrent(selectionVersion) ||
        view._cancelling ||
        !_app.isSendingForContext(useGlobalMode: useGlobalMode)) {
      return;
    }
    view._cancelling = true;
    try {
      await _app.stopGenerating(useGlobalMode: useGlobalMode);
    } catch (_) {
      view._cancelling = false;
      rethrow;
    }
  }

  int _bindings = 0;
  Object? _dictation;
  bool _starting = false;

  void attach() => _bindings++;
  void detach() {
    if (--_bindings == 0) _stopOwnedDictation();
  }

  void _stopOwnedDictation() {
    if (_dictation == null) return;
    unawaited(
      stopDictation().catchError((Object error) {
        debugPrint('Could not stop dictation: ${error.runtimeType}');
      }),
    );
  }

  Future<void> stopDictation() async {
    final owned = _dictation != null;
    _dictation = null;
    if (owned || _app.isListening) await _app.stopListening();
  }

  Future<String?> toggleDictation() async {
    final version = selectionVersion;
    if (!isCurrent(version)) return null;
    if (_app.isListening || _starting) {
      await stopDictation();
      return null;
    }
    if (_app.assistantMode == AssistantMode.realtimeVoice) {
      return _app.copy.assistantRealtimeUnavailable;
    }
    if (!_app.speechAvailable) {
      return [_app.copy.micUnavailable, ?_app.speechError].join(' ');
    }
    final initial = current.draft;
    final range = initial.selection.isValid
        ? initial.selection
        : TextSelection.collapsed(offset: initial.text.length);
    final prefix = initial.text.substring(0, range.start);
    final suffix = initial.text.substring(range.end);
    final token = Object();
    _dictation = token;
    _starting = true;
    try {
      await _app.startListening(
        onRecognizedText: (text) {
          // Native recognizers may deliver the final result after notListening.
          if (text.isEmpty || token != _dictation || !isCurrent(version)) {
            return;
          }
          _setDraft(
            current,
            TextEditingValue(
              text: '$prefix$text$suffix',
              selection: TextSelection.collapsed(
                offset: prefix.length + text.length,
              ),
            ),
          );
        },
      );
      return isCurrent(version) && !_app.isListening ? _app.speechError : null;
    } catch (_) {
      if (_dictation == token) _dictation = null;
      rethrow;
    } finally {
      _starting = false;
    }
  }

  Timer? _highlightTimer;
  ({String id, int serial})? _highlight;
  int _serial = 0;
  ({String id, int serial})? get highlight => _highlight;

  void revealMessage(String? messageId) {
    final id = messageId?.trim();
    if (!isCurrent(selectionVersion) ||
        id == null ||
        id.isEmpty ||
        _app.selectedConversation?.messages.any((m) => m.id == id) != true) {
      return;
    }
    _clearHighlight();
    _highlight = (id: id, serial: ++_serial);
    notifyListeners();
  }

  void finishReveal(int serial, {required bool found}) {
    if (_disposed || serial != _highlight?.serial) return;
    if (found) {
      _highlightTimer?.cancel();
      _highlightTimer = Timer(
        const Duration(seconds: 3),
        () => finishReveal(serial, found: false),
      );
    } else {
      _clearHighlight();
      notifyListeners();
    }
  }

  void _clearHighlight() {
    _highlightTimer?.cancel();
    _highlight = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _draftChanges.dispose();
    _dictation = null;
    _clearHighlight();
    super.dispose();
  }
}
