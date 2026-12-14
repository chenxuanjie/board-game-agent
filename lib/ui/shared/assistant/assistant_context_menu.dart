import 'package:app_ai_assistant/app_ai_assistant.dart' as shared;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/state/ai_run_provider.dart';
import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import 'assistant_theme.dart';

Future<void> showBoardAnswerSettings(
  BuildContext anchor, {
  required bool useGlobalMode,
}) {
  final container = ProviderScope.containerOf(anchor, listen: false);
  final copy = container.read(appSettingsProvider.notifier).copy;
  final available = container
      .read(conversationListProvider)
      .assistantKnowledgeAvailable;
  final reason = available ? null : copy.assistantKnowledgeUnavailable;
  final smart = container
      .read(conversationListProvider)
      .allowSmartSupplement(useGlobalMode: useGlobalMode);
  return shared.showAssistantContextMenu(
    anchor,
    copy: copy.assistantCopy,
    heading: copy.assistantContextTitle,
    appearance: AppPalette.of(anchor).assistantAppearance,
    options: shared.AssistantPageOptions(
      answerModes: [
        shared.AssistantOption(
          'knowledge',
          copy.knowledgeOnlyLabel,
          key: const ValueKey('assistant-context-knowledge'),
          icon: Icons.menu_book_outlined,
          enabled: available,
          description: reason,
          disabledReason: reason,
        ),
        shared.AssistantOption(
          'smart',
          copy.smartSupplementLabel,
          key: const ValueKey('assistant-context-smart'),
          icon: Icons.auto_awesome_outlined,
        ),
      ],
      contextSwitch: useGlobalMode
          ? shared.AssistantOption(
              'current',
              copy.localized('当前桌游资料', 'Current game context'),
              key: const ValueKey('assistant-context-current-game'),
              description: copy.localized('参考所选桌游', 'Use the selected game'),
              enabled: available,
              disabledReason: reason,
            )
          : null,
    ),
    selection: (
      model: null,
      mode: smart ? 'smart' : 'knowledge',
      useContext: container
          .read(conversationListProvider)
          .globalUseCurrentGameKnowledge,
    ),
    readSelection: () => (
      model: null,
      mode:
          container
              .read(conversationListProvider)
              .allowSmartSupplement(useGlobalMode: useGlobalMode)
          ? 'smart'
          : 'knowledge',
      useContext: container
          .read(conversationListProvider)
          .globalUseCurrentGameKnowledge,
    ),
    isRunning: container
        .read(aiRunControllerProvider)
        .isSendingForContext(useGlobalMode: useGlobalMode),
    onMode: (id) => container
        .read(conversationListProvider)
        .setAllowSmartSupplement(id == 'smart', useGlobalMode: useGlobalMode),
    onContext: container
        .read(conversationListProvider)
        .setGlobalUseCurrentGameKnowledge,
  );
}
