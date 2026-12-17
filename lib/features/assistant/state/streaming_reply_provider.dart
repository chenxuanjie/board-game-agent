import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chat_message.dart';

import 'conversations_provider.dart';

/// The message list changes only on structural edits. Each visible draft
/// receives its own batched text updates, independent of run activity.
final streamingReplyProvider = NotifierProvider.autoDispose
    .family<StreamingReply, ChatMessage?, String>(StreamingReply.new);

class StreamingReply extends Notifier<ChatMessage?> {
  StreamingReply(this.id);
  final String id;
  @override
  ChatMessage? build() {
    final messages = ref.watch(conversationMessagesProvider(id));
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i].state == ChatMessageState.streaming) return messages[i];
    }
    return null;
  }

  void replace(ChatMessage message) => state = message;
}

class StreamTextBatcher {
  StreamTextBatcher(this._onFlush);

  final void Function(String delta) _onFlush;
  final StringBuffer _buffer = StringBuffer();
  Timer? _timer;

  void add(String delta) {
    if (delta.isEmpty) return;
    _buffer.write(delta);
    _timer ??= Timer(const Duration(milliseconds: 40), flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_buffer.isEmpty) return;
    final String delta = _buffer.toString();
    _buffer.clear();
    _onFlush(delta);
  }

  void discard() {
    _timer?.cancel();
    _timer = null;
    _buffer.clear();
  }

  void dispose() {
    flush();
  }
}
