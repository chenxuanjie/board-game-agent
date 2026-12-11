import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/state/app_controller.dart';

/// Replaces only the current transcript, preserving the surrounding draft.
class AssistantDictationSession {
  AssistantDictationSession({required this.controller, required this.draft}) {
    draft.addListener(_draftChanged);
  }

  final AppController controller;
  final TextEditingController draft;
  bool get ownsRecording => _ownsRecording;
  bool get isStarting => _starting;

  bool _ownsRecording = false;
  bool _applying = false;
  bool _disposed = false;
  bool _starting = false;
  int _session = 0;
  String _lastText = '';

  Future<void> start({required bool Function() isCurrent}) async {
    if (_disposed) return;
    final session = ++_session;
    final initial = draft.value;
    final selection = initial.selection.isValid
        ? initial.selection
        : TextSelection.collapsed(offset: initial.text.length);
    final prefix = initial.text.substring(0, selection.start);
    final suffix = initial.text.substring(selection.end);
    _lastText = initial.text;
    _ownsRecording = true;
    _starting = true;
    try {
      await controller.startListening(
        onRecognizedText: (text) {
          if (_disposed ||
              !_ownsRecording ||
              session != _session ||
              !isCurrent() ||
              text.isEmpty) {
            return;
          }
          _applying = true;
          try {
            _lastText = '$prefix$text$suffix';
            draft.value = TextEditingValue(
              text: _lastText,
              selection: TextSelection.collapsed(
                offset: prefix.length + text.length,
              ),
            );
          } finally {
            _applying = false;
          }
        },
      );
    } catch (_) {
      if (session == _session) _ownsRecording = false;
      rethrow;
    } finally {
      _starting = false;
    }
    // notListening can precede the final recognition result. Keep accepting
    // this session until it is stopped, edited, replaced or its view exits.
    if (!_disposed && session == _session && !isCurrent()) await stop();
  }

  Future<void> stop() {
    final owned = _ownsRecording;
    _ownsRecording = false;
    _session++;
    return owned ? controller.stopListening() : Future<void>.value();
  }

  void _draftChanged() {
    // Manual edits take priority over a later partial recognition result.
    if (!_applying && _ownsRecording && draft.text != _lastText) {
      unawaited(
        stop().catchError((Object error) {
          debugPrint(
            'Could not stop dictation after draft edit: ${error.runtimeType}',
          );
        }),
      );
    }
  }

  void dispose() {
    _disposed = true;
    draft.removeListener(_draftChanged);
    unawaited(
      stop().catchError((Object error) {
        debugPrint('Could not stop disposed dictation: ${error.runtimeType}');
      }),
    );
  }
}
