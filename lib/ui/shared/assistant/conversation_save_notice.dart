import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';

/// A live durability status, kept visible until the local write succeeds.
class ConversationSaveNotice extends ConsumerStatefulWidget {
  const ConversationSaveNotice({super.key});

  @override
  ConsumerState<ConversationSaveNotice> createState() =>
      _ConversationSaveNoticeState();
}

class _ConversationSaveNoticeState
    extends ConsumerState<ConversationSaveNotice> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await ref.read(conversationListProvider).retryConversationSave();
    } catch (_) {
      // The controller retains the warning and unsaved messages for retry.
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(conversationListProvider);
    final error = ref.read(conversationListProvider).conversationSaveError;
    final colors = Theme.of(context).colorScheme;
    final child = error == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Semantics(
              liveRegion: true,
              child: Material(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        error,
                        style: TextStyle(color: colors.onErrorContainer),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: _retrying ? null : _retry,
                          icon: const Icon(Icons.save_outlined),
                          label: Text(
                            ref
                                .read(appSettingsProvider.notifier)
                                .copy
                                .retryConversationSave,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      alignment: Alignment.bottomCenter,
      child: child,
    );
  }
}
