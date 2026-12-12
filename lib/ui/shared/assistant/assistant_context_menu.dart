import 'dart:async';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show showAssistantContextPopover;
import 'package:flutter/material.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/theme/app_palette.dart';
import 'assistant_theme.dart';

/// Displays the real answer settings next to the composer instead of covering
/// the conversation with a full-width bottom sheet.
Future<void> showAssistantContextMenu(
  BuildContext anchorContext,
  AppController controller, {
  required bool useGlobalMode,
}) => showAssistantContextPopover(
  anchorContext,
  label: controller.copy.localized('关闭回答设置', 'Close answer settings'),
  appearance: AppPalette.of(anchorContext).assistantAppearance,
  builder: (_) =>
      _ContextOptions(controller: controller, useGlobalMode: useGlobalMode),
);

class _ContextOptions extends StatefulWidget {
  const _ContextOptions({
    required this.controller,
    required this.useGlobalMode,
  });
  final AppController controller;
  final bool useGlobalMode;

  @override
  State<_ContextOptions> createState() => _ContextOptionsState();
}

class _ContextOptionsState extends State<_ContextOptions> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final useGlobalMode = widget.useGlobalMode;
    final copy = controller.copy;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final smart = controller.allowSmartSupplement(
          useGlobalMode: useGlobalMode,
        );
        final available = controller.assistantKnowledgeAvailable;
        Future<void> save(Future<void> Function() action) async {
          if (_saving) return;
          setState(() => _saving = true);
          try {
            await action();
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text(
                    copy.localized(
                      '设置未保存，请重试',
                      'Could not save the setting. Try again.',
                    ),
                  ),
                ),
              );
            }
          } finally {
            if (mounted) setState(() => _saving = false);
          }
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                copy.assistantContextTitle,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (_saving) const LinearProgressIndicator(minHeight: 2),
            if (controller.isSendingForContext(useGlobalMode: useGlobalMode))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                child: Text(
                  copy.localized('下次发送生效', 'Applies to your next message'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (!available)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                child: Text(
                  copy.assistantKnowledgeUnavailable,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ListTile(
              key: const ValueKey('assistant-context-knowledge'),
              title: Text(copy.knowledgeOnlyLabel),
              leading: const Icon(Icons.menu_book_outlined),
              trailing: !smart ? const Icon(Icons.check_rounded) : null,
              enabled: available && !_saving,
              onTap: available && !_saving
                  ? () => unawaited(
                      save(
                        () => controller.setAllowSmartSupplement(
                          false,
                          useGlobalMode: useGlobalMode,
                        ),
                      ),
                    )
                  : null,
            ),
            ListTile(
              key: const ValueKey('assistant-context-smart'),
              title: Text(copy.smartSupplementLabel),
              leading: const Icon(Icons.auto_awesome_outlined),
              trailing: smart ? const Icon(Icons.check_rounded) : null,
              enabled: !_saving,
              onTap: _saving
                  ? null
                  : () => unawaited(
                      save(
                        () => controller.setAllowSmartSupplement(
                          true,
                          useGlobalMode: useGlobalMode,
                        ),
                      ),
                    ),
            ),
            if (useGlobalMode)
              SwitchListTile.adaptive(
                key: const ValueKey('assistant-context-current-game'),
                title: Text(copy.localized('当前桌游资料', 'Current game context')),
                subtitle: Text(
                  copy.localized('参考所选桌游', 'Use the selected game'),
                ),
                value: controller.globalUseCurrentGameKnowledge,
                onChanged: available && !_saving
                    ? (value) => unawaited(
                        save(
                          () => controller.setGlobalUseCurrentGameKnowledge(
                            value,
                          ),
                        ),
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }
}
