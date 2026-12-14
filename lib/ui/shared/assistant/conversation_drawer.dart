import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:board_game_agent/ui/shared/workspace_consumer.dart';
import 'package:board_game_agent/features/assistant/state/ai_config_provider.dart';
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
import '../app_modals.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/ai_conversation.dart';
import 'assistant_theme.dart';
import 'sky_scene.dart';

Future<void> showConversationDrawer(
  BuildContext context, {
  required AppController controller,
  ValueChanged<AiConversation>? onOpenConversation,
}) {
  return showAssistantHistorySheet(
    context,
    barrierLabel: controller.copy.closeConversations,
    present: (route) => presentAppModal<void>(
      context: context,
      kind: 'conversation-drawer',
      route: route,
    ),
    builder: (context) => AssistantBackdrop(
      controller: controller,
      clipRadius: 24,
      builder: (context) => ConversationHistoryPanel(
        controller: controller,
        onClose: () => Navigator.of(context).pop(),
        onOpenConversation: onOpenConversation,
      ),
    ),
  );
}

class ConversationHistoryPanel extends StatefulWidget {
  const ConversationHistoryPanel({
    super.key,
    required this.controller,
    required this.onClose,
    this.onOpenConversation,
    this.persistent = false,
    this.onNewConversation,
    this.closeTriggerKey,
    this.closeFocusNode,
    this.searchController,
  });
  final AppController controller;
  final VoidCallback onClose;
  final ValueChanged<AiConversation>? onOpenConversation;
  final bool persistent;
  final VoidCallback? onNewConversation;
  final Key? closeTriggerKey;
  final FocusNode? closeFocusNode;
  final AssistantHistorySearchController? searchController;

  @override
  State<ConversationHistoryPanel> createState() =>
      _ConversationHistoryPanelState();
}

class _ConversationHistoryPanelState extends State<ConversationHistoryPanel> {
  bool get _creating => widget.controller.assistantSession.creating;
  String? get _deletingId => widget.controller.assistantSession.deletingId;
  String? _error;
  final _removed = <String, (AiConversation, int)>{};
  Object? _removalIdentity;
  Future<void> _delete(AiConversation conversation) async {
    if (_creating || _deletingId != null) return;
    final copy = widget.controller.copy;
    final owner = widget.controller.assistantSession;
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
        owner != widget.controller.assistantSession ||
        !owner.isCurrent(version)) {
      return;
    }
    final index = widget.controller.history.conversations.indexWhere(
      (c) => c.id == conversation.id,
    );
    setState(() => _error = null);
    try {
      final deleted = await owner.deleteConversation(conversation.id);
      if (mounted &&
          deleted &&
          owner == widget.controller.assistantSession &&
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

  Future<void> _create() async {
    if (_creating || _deletingId != null) return;
    setState(() => _error = null);
    final owner = widget.controller.assistantSession;
    try {
      final created = await owner.createConversation(
        useGlobalMode:
            widget.controller.history.selectedConversation?.isGlobal ?? true,
      );
      if (mounted && created && owner == widget.controller.assistantSession) {
        final conversation = widget.controller.history.selectedConversation;
        widget.onClose();
        if (conversation != null) widget.onOpenConversation?.call(conversation);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = widget.controller.copy.conversationSaveFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => WorkspaceConsumer(
    container: widget.controller.providers,
    listenable: Listenable.merge([
      widget.controller,
      widget.controller.assistantSession,
    ]),
    builder: (context, ref, _) {
      ref.watch(aiConfigProvider.select((s) => s.config.name));
      final controller = widget.controller;
      final copy = controller.copy;
      final palette = AppPalette.of(context);
      final now = DateTime.now();
      final identity = (
        controller.identityUserId,
        controller.isSwitchingIdentityScope,
      );
      if (_removalIdentity != identity) {
        _removed.clear();
        _error = null;
        _removalIdentity = identity;
      }
      final conversations = [...controller.history.conversations];
      final removed = _removed.values.toList()
        ..sort((a, b) => a.$2.compareTo(b.$2));
      for (final item in removed) {
        if (!conversations.any((c) => c.id == item.$1.id)) {
          conversations.insert(item.$2.clamp(0, conversations.length), item.$1);
        }
      }

      final docked = widget.persistent;
      final configured = controller.ai.aiApiConfig.isConfigured;
      final gameNames = {
        for (final game in controller.games) game.id: game.title,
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
        onCreate: _creating || _deletingId != null
            ? null
            : docked
            ? widget.onNewConversation
            : _create,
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
            ? controller.ai.aiApiConfig.name
            : copy.localized('尚未配置 AI 服务', 'AI service not configured'),
        statusColor: configured ? palette.success : palette.textSecondary,
        title: (chat) => chat.title,
        group: (chat) {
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
  );
  Widget _row(
    BuildContext context,
    AiConversation conversation, {
    bool enabled = true,
    bool docked = false,
  }) {
    final controller = widget.controller;
    final palette = AppPalette.of(context);
    final selected =
        conversation.id == controller.history.selectedConversationId;
    final scope = conversation.isGlobal
        ? controller.copy.conversationGeneral
        : controller.games
              .where((game) => game.id == conversation.gameId)
              .firstOrNull
              ?.title;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color selectedFill = isDark
        ? palette.surfaceVariant
        : Color.lerp(palette.pageBackground, palette.surfaceVariant, 0.8)!;
    final disabled = !enabled || (!docked && _creating) || _deletingId != null;
    final running = controller.runs.isConversationRunning(conversation.id);
    return AssistantHistoryRow(
      key: ValueKey('desktop-chat-row-${conversation.id}'),
      id: conversation.id,
      title: conversation.title,
      scope: !docked && running
          ? [controller.copy.localized('生成中', 'Generating'), ?scope].join(' · ')
          : scope,
      timestamp: conversation.updatedAt,
      active: selected,
      docked: docked,
      isRunning: running,
      deleting: _deletingId == conversation.id,
      appearance: palette.assistantAppearance,
      selectedBackground: docked ? palette.primaryContainer : selectedFill,
      deleteLabel: controller.copy.localized('删除会话', 'Delete conversation'),
      justNow: controller.copy.localized('刚刚', 'Now'),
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
              controller.assistantSession.selectConversation(conversation.id);
              if (!docked) {
                widget.onClose();
                widget.onOpenConversation?.call(conversation);
              }
            },
      onDelete: disabled ? null : () => _delete(conversation),
    );
  }
}
