import 'package:app_ai_assistant/app_ai_assistant.dart' as shared;
import 'package:flutter/material.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/theme/app_palette.dart';
import 'assistant_theme.dart';

Future<void> showBoardAnswerSettings(
  BuildContext anchor,
  AppController controller, {
  required bool useGlobalMode,
}) {
  final copy = controller.copy;
  final available = controller.history.assistantKnowledgeAvailable;
  final reason = available ? null : copy.assistantKnowledgeUnavailable;
  final smart = controller.history.allowSmartSupplement(
    useGlobalMode: useGlobalMode,
  );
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
      useContext: controller.history.globalUseCurrentGameKnowledge,
    ),
    readSelection: () => (
      model: null,
      mode:
          controller.history.allowSmartSupplement(useGlobalMode: useGlobalMode)
          ? 'smart'
          : 'knowledge',
      useContext: controller.history.globalUseCurrentGameKnowledge,
    ),
    isRunning: controller.runs.isSendingForContext(
      useGlobalMode: useGlobalMode,
    ),
    onMode: (id) => controller.history.setAllowSmartSupplement(
      id == 'smart',
      useGlobalMode: useGlobalMode,
    ),
    onContext: controller.history.setGlobalUseCurrentGameKnowledge,
  );
}
