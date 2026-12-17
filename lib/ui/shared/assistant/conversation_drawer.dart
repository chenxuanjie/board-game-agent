import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../../features/assistant/state/ai_config_provider.dart';
import '../../../features/assistant/state/ai_run_provider.dart';
import '../../../features/assistant/state/assistant_session_provider.dart';
import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/games/state/catalog_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantHistoryView,
        AssistantHistorySearchController,
        showAssistantHistorySheet,
        AssistantHistoryList,
        AssistantHistoryRemoval,
        AssistantHistoryRow,
        AssistantVectorIcon,
        AssistantVectorGlyph;
import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/ai_api_config.dart';
import '../../../features/assistant/models/ai_conversation.dart';
import '../app_modals.dart';
import 'assistant_theme.dart';
import 'sky_scene.dart';

Future<void> showConversationDrawer(
  BuildContext context, {
  ValueChanged<AiConversation>? onOpenConversation,
}) {
  return showAssistantHistorySheet(
    context,
    barrierLabel: ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appCopyProvider).closeConversations,
    present: (route) => presentAppModal<void>(
      context: context,
      kind: 'conversation-drawer',
      route: route,
    ),
    builder: (context) => AssistantBackdrop(
      clipRadius: 24,
      builder: (context) => ConversationHistoryPanel(
        onClose: () => Navigator.of(context).pop(),
        onOpenConversation: onOpenConversation,
      ),
    ),
  );
}

class ConversationHistoryPanel extends ConsumerStatefulWidget {
  const ConversationHistoryPanel({
    super.key,
    required this.onClose,
    this.onOpenConversation,
    this.persistent = false,
    this.onNewConversation,
    this.closeTriggerKey,
    this.closeFocusNode,
    this.searchController,
  });

  final VoidCallback onClose;
  final ValueChanged<AiConversation>? onOpenConversation;
  final bool persistent;
  final VoidCallback? onNewConversation;
  final Key? closeTriggerKey;
  final FocusNode? closeFocusNode;
  final AssistantHistorySearchController? searchController;

  @override
  ConsumerState<ConversationHistoryPanel> createState() =>
      _ConversationHistoryPanelState();
}

class _ConversationHistoryPanelState
    extends ConsumerState<ConversationHistoryPanel> {
  bool get _creating => ref.read(assistantSessionProvider).creating;
  bool get _changing => ref.read(assistantSessionProvider).changing;
  String? get _deletingId => ref.read(assistantSessionProvider).deletingId;
  String? _error;
  final _removed = <String, (AiConversation, int)>{};
  Object? _removalIdentity;
  Future<void> _delete(AiConversation conversation) async {
    if (_creating || _deletingId != null) return;
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final owner = ref.read(assistantSessionProvider);
    final version = owner.selectionVersion;
    final confirmed = await showAppDialog<bool>(
      context: context,
      animationStyle: AppMotion.menuStyle(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(copy.localized('删除会话？', 'Delete conversation?')),
        content: Text(
          copy.localized(
            '将删除“${conversation.title}”及其消息，无法撤销。',
            'Delete “${conversation.title}” and its messages? This cannot be undone.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(copy.localized('取消', 'Cancel')),
          ),
          TextButton(
            key: const ValueKey('assistant-confirm-delete'),
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: AppPalette.of(context).error,
            ),
            child: Text(copy.localized('删除', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        owner != ref.read(assistantSessionProvider) ||
        !owner.isCurrent(version)) {
      return;
    }
    final index = ref
        .read(conversationListProvider)
        .conversations
        .indexWhere((c) => c.id == conversation.id);
    setState(() => _error = null);
    try {
      final deleted = await owner.deleteConversation(conversation.id);
      if (mounted &&
          deleted &&
          owner == ref.read(assistantSessionProvider) &&
          !AppMotion.reduced(context) &&
          !widget.persistent &&
          index >= 0) {
        setState(() => _removed[conversation.id] = (conversation, index));
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = copy.localized(
            '删除失败，会话已保留，请重试。',
            'Could not delete. The conversation was kept. Try again.',
          ),
        );
      }
    }
  }

  Future<void> _rename(AiConversation conversation) async {
    if (_changing) return;
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final owner = ref.read(assistantSessionProvider);
    final controller = TextEditingController(text: conversation.title);
    final String? updated = await showAppDialog<String>(
      context: context,
      animationStyle: AppMotion.menuStyle(context),
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(copy.localized('重命名会话', 'Rename conversation')),
        content: TextField(
          key: const ValueKey('assistant-rename-input'),
          controller: controller,
          autofocus: true,
          maxLength: 64,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            hintText: copy.localized('输入会话名称', 'Enter conversation title'),
          ),
          onSubmitted: (String value) =>
              Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(copy.localized('取消', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('assistant-confirm-rename'),
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(copy.localized('保存', 'Save')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated == null || updated.isEmpty || !mounted) return;
    if (owner != ref.read(assistantSessionProvider)) return;
    await owner.renameConversation(conversation.id, updated);
  }

  Future<void> _togglePin(AiConversation conversation) async {
    if (_changing) return;
    await ref
        .read(assistantSessionProvider)
        .togglePinConversation(conversation.id);
  }

  Future<void> _clearAll() async {
    if (_changing) return;
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final owner = ref.read(assistantSessionProvider);
    final version = owner.selectionVersion;
    final bool? confirmed = await showAppDialog<bool>(
      context: context,
      animationStyle: AppMotion.menuStyle(context),
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(copy.localized('清空全部会话？', 'Clear all conversations?')),
        content: Text(
          copy.localized(
            '将删除全部历史会话及其消息，无法撤销。',
            'Delete all conversation history and messages? This cannot be undone.',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(copy.localized('取消', 'Cancel')),
          ),
          TextButton(
            key: const ValueKey('assistant-confirm-clear-all'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: AppPalette.of(context).error,
            ),
            child: Text(copy.localized('清空全部', 'Clear all')),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        owner != ref.read(assistantSessionProvider) ||
        !owner.isCurrent(version)) {
      return;
    }
    setState(() => _error = null);
    try {
      await owner.clearAllConversations();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = copy.localized(
            '清空失败，部分会话已保留，请重试。',
            'Could not clear all conversations. Try again.',
          ),
        );
      }
    }
  }

  Future<void> _create() async {
    if (_creating || _deletingId != null) return;
    setState(() => _error = null);
    final owner = ref.read(assistantSessionProvider);
    try {
      final created = await owner.createConversation(
        useGlobalMode:
            ref.read(conversationListProvider).selectedConversation?.isGlobal ??
            true,
      );
      if (mounted && created && owner == ref.read(assistantSessionProvider)) {
        final conversation = ref
            .read(conversationListProvider)
            .selectedConversation;
        widget.onClose();
        if (conversation != null) widget.onOpenConversation?.call(conversation);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = ref
              .read(appSettingsProvider.notifier)
              .copy
              .conversationSaveFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(aiConfigProvider);
    ref.watch(aiRunControllerProvider);
    ref.watch(appLanguageProvider);
    ref.watch(catalogSnapshotProvider);
    ref.watch(conversationListProvider);
    ref.watch(workspaceIdentityUnavailableProvider);
    return ListenableBuilder(
      listenable: ref.read(assistantSessionProvider),
      builder: (context, _) => Consumer(
        builder: (context, ref, _) {
          ref.watch(aiConfigProvider.select((s) => s.config.name));

          final copy = ref.read(appSettingsProvider.notifier).copy;
          final palette = AppPalette.of(context);
          final now = DateTime.now();
          final identity = (
            ref.read(activeAccountScopeProvider).scopeKey,
            ref.read(workspaceIdentityUnavailableProvider),
          );
          if (_removalIdentity != identity) {
            _removed.clear();
            _error = null;
            _removalIdentity = identity;
          }
          final conversations = [
            ...ref.read(conversationListProvider).conversations,
          ];
          final removed = _removed.values.toList()
            ..sort((a, b) => a.$2.compareTo(b.$2));
          for (final item in removed) {
            if (!conversations.any((c) => c.id == item.$1.id)) {
              conversations.insert(
                item.$2.clamp(0, conversations.length),
                item.$1,
              );
            }
          }

          final docked = widget.persistent;
          final configured = ref
              .read(aiConfigProvider.notifier)
              .aiApiConfig
              .isConfigured;
          final gameNames = {
            for (final game in ref.read(catalogSnapshotProvider))
              game.id: game.title,
          };
          return AssistantHistoryView<AiConversation>(
            surfaceKey: docked
                ? const ValueKey('desktop-conversation-sidebar')
                : null,
            docked: docked,
            scope: identity,
            items: conversations,
            copy: copy.assistantCopy,
            appearance: palette.assistantAppearance,
            heading: docked
                ? copy.localized('AI 助手', 'AI Assistant')
                : copy.conversationDrawerTitle,
            transparent: AssistantBackdrop.active(context),
            newChatColor: SkyScene.active(context) ? palette.primary : null,
            emptyLabel: copy.conversationEmpty,
            error: _error,
            creating: _creating,
            onCreate: _changing
                ? null
                : docked
                ? widget.onNewConversation
                : _create,
            onClearAll: !_changing && conversations.isNotEmpty
                ? _clearAll
                : null,
            searchText: (chat) => chat.messages.map((m) => m.text).join('\n'),
            onDismiss: widget.onClose,
            closeFocusNode: widget.closeFocusNode,
            closeKey:
                widget.closeTriggerKey ??
                const ValueKey('desktop-conversation-sidebar-close'),
            searchController: widget.searchController,
            searchKey: const ValueKey('desktop-conversation-search'),
            headerKey: docked
                ? (id) => ValueKey('desktop-conversation-group-$id')
                : null,
            status: configured
                ? (ref
                          .read(aiConfigProvider.notifier)
                          .aiApiConfig
                          .accountService
                      ? copy.aiProviderPresetName(AiProviderPreset.loomex)
                      : ref.read(aiConfigProvider.notifier).aiApiConfig.name)
                : copy.localized('尚未配置 AI 服务', 'AI service not configured'),
            statusColor: configured ? palette.success : palette.textSecondary,
            title: (chat) => chat.title,
            group: (chat) {
              if (chat.pinned) {
                return (id: 'pinned', label: copy.localized('置顶', 'Pinned'));
              }
              if (docked) {
                if (chat.isGlobal) {
                  return (
                    id: 'global',
                    label: copy.localized('通用对话', 'General chats'),
                  );
                }
                return (
                  id: 'game:${chat.gameId ?? ''}',
                  label:
                      gameNames[chat.gameId] ??
                      copy.localized('桌游对话', 'Game chats'),
                );
              }
              final label = AssistantHistoryList.day(
                chat.updatedAt,
                now,
                copy.conversationToday,
                copy.conversationYesterday,
                copy.conversationEarlier,
              );
              return (id: label, label: label);
            },
            row: (conversation) => docked
                ? _row(context, conversation, docked: true)
                : AssistantHistoryRemoval(
                    key: ValueKey('assistant-history-row-${conversation.id}'),
                    removing: _removed.containsKey(conversation.id),
                    onRemoved: () {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && _removed.containsKey(conversation.id)) {
                          setState(() => _removed.remove(conversation.id));
                        }
                      });
                    },
                    child: _row(
                      context,
                      conversation,
                      enabled: !_removed.containsKey(conversation.id),
                    ),
                  ),
          );
        },
      ),
    );
  }

  Widget _row(
    BuildContext context,
    AiConversation conversation, {
    bool enabled = true,
    bool docked = false,
  }) {
    final palette = AppPalette.of(context);
    final selected =
        conversation.id ==
        ref.read(conversationListProvider).selectedConversationId;
    final scope = conversation.isGlobal
        ? ref.read(appSettingsProvider.notifier).copy.conversationGeneral
        : ref
              .read(catalogSnapshotProvider)
              .where((game) => game.id == conversation.gameId)
              .firstOrNull
              ?.title;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color selectedFill = isDark
        ? palette.surfaceVariant
        : Color.lerp(palette.pageBackground, palette.surfaceVariant, 0.8)!;
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final disabled = !enabled || (!docked && _creating) || _changing;
    final running = ref
        .read(aiRunControllerProvider)
        .isConversationRunning(conversation.id);
    return AssistantHistoryRow(
      key: ValueKey('desktop-chat-row-${conversation.id}'),
      id: conversation.id,
      title: conversation.title,
      scope: !docked && running
          ? [copy.localized('生成中', 'Generating'), ?scope].join(' · ')
          : scope,
      timestamp: conversation.updatedAt,
      active: selected,
      docked: docked,
      isRunning: running,
      pinned: conversation.pinned,
      deleting: _deletingId == conversation.id,
      copy: copy.assistantCopy,
      appearance: palette.assistantAppearance,
      selectedBackground: docked ? palette.primaryContainer : selectedFill,
      deleteLabel: copy.localized('删除会话', 'Delete conversation'),
      onRename: disabled || conversation.isDraft
          ? null
          : () => _rename(conversation),
      onTogglePin: disabled || conversation.isDraft
          ? null
          : () => _togglePin(conversation),
      deleteIcon: docked
          ? null
          : AssistantVectorIcon(
              glyph: AssistantVectorGlyph.delete,
              size: 17,
              color: palette.textSecondary.withValues(
                alpha: selected ? .7 : .45,
              ),
            ),
      deleteStyle: docked
          ? IconButton.styleFrom(
              minimumSize: const Size.square(34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            )
          : null,
      onTap: disabled
          ? null
          : () {
              ref
                  .read(assistantSessionProvider)
                  .selectConversation(conversation.id);
              if (!docked) {
                widget.onClose();
                widget.onOpenConversation?.call(conversation);
              }
            },
      onDelete: disabled ? null : () => _delete(conversation),
    );
  }
}
