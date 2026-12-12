import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantHistoryList,
        AssistantHistoryRemoval,
        AssistantHistoryRow,
        AssistantVectorIcon,
        AssistantVectorGlyph;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_motion.dart';
import '../app_modals.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/ai_conversation.dart';
import 'assistant_theme.dart';
import 'sky_scene.dart';
import 'desktop_assistant_colors.dart';

part 'desktop_conversation_sidebar.dart';

/// A shared, floating history surface. The controller owns session data;
/// this route owns only animation, focus and the pending create operation.
Future<void> showConversationDrawer(
  BuildContext context, {
  required AppController controller,
  ValueChanged<AiConversation>? onOpenConversation,
}) {
  final render = context.findRenderObject();
  final bounds = render is RenderBox && render.hasSize
      ? render.localToGlobal(Offset.zero) & render.size
      : null;
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context, rootNavigator: true).context,
  );
  final bool isDark = Theme.of(context).brightness == Brightness.dark;
  final bool blurBarrier =
      !MediaQuery.highContrastOf(context) && !AppMotion.reduced(context);
  return presentAppModal<void>(
    context: context,
    kind: 'conversation-drawer',
    route: _ConversationDrawerRoute(
      reverseDuration: AppMotion.duration(context, AppMotion.menu),
      barrierDismissible: true,
      barrierLabel: controller.copy.closeConversations,
      barrierColor: Colors.black.withValues(alpha: isDark ? .48 : .24),
      transitionDuration: AppMotion.duration(context, AppMotion.panel),
      pageBuilder: (context, animation, secondaryAnimation) => themes.wrap(
        Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (blurBarrier)
              IgnorePointer(
                child: FadeTransition(
                  opacity: animation,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final left = (bounds?.left ?? 0)
                      .clamp(0.0, math.max(0, constraints.maxWidth - 280))
                      .toDouble();
                  return Padding(
                    padding: EdgeInsets.fromLTRB(left + 12, 12, 12, 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: math.min(320, constraints.maxWidth - left - 46),
                        height: double.infinity,
                        child: _DrawerMotion(
                          animation: animation,
                          child: AssistantBackdrop(
                            controller: controller,
                            builder: (context) => ConversationHistoryPanel(
                              controller: controller,
                              onClose: () => Navigator.of(context).pop(),
                              onOpenConversation: onOpenConversation,
                            ),
                            clipRadius: 24,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      transitionBuilder: (_, _, _, child) => child,
    ),
  );
}

class _ConversationDrawerRoute extends RawDialogRoute<void> {
  _ConversationDrawerRoute({
    required this.reverseDuration,
    required super.pageBuilder,
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.barrierColor,
    required super.transitionDuration,
    required super.transitionBuilder,
  });
  final Duration reverseDuration;
  @override
  Duration get reverseTransitionDuration => reverseDuration;
}

class _DrawerMotion extends StatefulWidget {
  const _DrawerMotion({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;
  @override
  State<_DrawerMotion> createState() => _DrawerMotionState();
}

class _DrawerMotionState extends State<_DrawerMotion> {
  late final _curve = CurvedAnimation(
    parent: widget.animation,
    curve: AppMotion.curve,
    reverseCurve: AppMotion.exitCurve,
  );
  @override
  void dispose() {
    _curve.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _curve,
    child: SlideTransition(
      position: Tween(
        begin: const Offset(-1, 0),
        end: Offset.zero,
      ).animate(_curve),
      child: widget.child,
    ),
  );
}

class ConversationTitleButton extends StatefulWidget {
  const ConversationTitleButton({
    super.key,
    required this.title,
    required this.tooltip,
    required this.onPressed,
  });
  final String title;
  final String tooltip;
  final FutureOr<void> Function() onPressed;

  @override
  State<ConversationTitleButton> createState() =>
      _ConversationTitleButtonState();
}

class _ConversationTitleButtonState extends State<ConversationTitleButton> {
  bool _expanded = false;

  Future<void> _open() async {
    if (_expanded) return;
    setState(() => _expanded = true);
    try {
      await widget.onPressed();
    } finally {
      if (mounted) setState(() => _expanded = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Tooltip(
      message: '${widget.tooltip} · ${widget.title}',
      child: TextButton(
        key: const ValueKey('assistant-conversations-trigger'),
        onPressed: _open,
        style: TextButton.styleFrom(
          foregroundColor: palette.textPrimary,
          minimumSize: const Size(44, 48),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Row(
          children: [
            AssistantVectorIcon(
              glyph: AssistantVectorGlyph.menu,
              size: 24,
              color: palette.textPrimary,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: 8),
            AnimatedRotation(
              turns: _expanded ? .5 : 0,
              duration: AppMotion.duration(context),
              child: Icon(
                Icons.expand_more_rounded,
                size: 18,
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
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
  });
  final AppController controller;
  final VoidCallback onClose;
  final ValueChanged<AiConversation>? onOpenConversation;
  final bool persistent;
  final VoidCallback? onNewConversation;
  final Key? closeTriggerKey;
  final FocusNode? closeFocusNode;

  @override
  State<ConversationHistoryPanel> createState() =>
      _ConversationHistoryPanelState();
}

class _ConversationHistoryPanelState extends State<ConversationHistoryPanel> {
  bool get _creating => widget.controller.assistantSession.creating;
  String? get _deletingId => widget.controller.assistantSession.deletingId;
  String? _error;
  final _scroll = ScrollController();
  final _searchController = TextEditingController();
  final _removed = <String, (AiConversation, int)>{};
  Object? _removalIdentity;
  final _collapsedGames = <String>{};
  bool _searchOpen = false;
  String _query = '';

  void _updateDesktopHistory(VoidCallback update) => setState(update);

  @override
  void dispose() {
    _scroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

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
    final index = widget.controller.conversations.indexWhere(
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
        useGlobalMode: widget.controller.selectedConversation?.isGlobal ?? true,
      );
      if (mounted && created && owner == widget.controller.assistantSession) {
        final conversation = widget.controller.selectedConversation;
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
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([
      widget.controller,
      widget.controller.assistantSession,
    ]),
    builder: (context, _) {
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
        _collapsedGames.clear();
        _searchOpen = false;
        _query = '';
        _searchController.clear();
        _error = null;
        _removalIdentity = identity;
      }
      final conversations = [...controller.conversations];
      if (widget.persistent) return _desktopSidebar(context, conversations);
      final removed = _removed.values.toList()
        ..sort((a, b) => a.$2.compareTo(b.$2));
      for (final item in removed) {
        if (!conversations.any((c) => c.id == item.$1.id)) {
          conversations.insert(item.$2.clamp(0, conversations.length), item.$1);
        }
      }
      final bool isDark = Theme.of(context).brightness == Brightness.dark;
      return Semantics(
        namesRoute: true,
        label: copy.conversationDrawerTitle,
        child: Material(
          key: const ValueKey('assistant-conversation-drawer'),
          color: AssistantBackdrop.active(context)
              ? Colors.transparent
              : palette.surface,
          elevation: AssistantBackdrop.active(context) ? 0 : 16,
          shadowColor: Colors.black.withValues(alpha: isDark ? .45 : .18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: .1)
                  : palette.textPrimary.withValues(alpha: .08),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        copy.conversationDrawerTitle,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(
                      tooltip: copy.closeConversations,
                      onPressed: widget.onClose,
                      icon: AssistantVectorIcon(
                        glyph: AssistantVectorGlyph.drawerClose,
                        size: 20,
                        color: palette.textSecondary,
                      ),
                      style: IconButton.styleFrom(
                        foregroundColor: palette.textSecondary,
                        minimumSize: const Size(44, 44),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  key: const ValueKey('assistant-new-conversation'),
                  onPressed: _creating || _deletingId != null ? null : _create,
                  icon: _creating
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.surface,
                          ),
                        )
                      : AssistantVectorIcon(
                          glyph: AssistantVectorGlyph.edit,
                          size: 17,
                          color: palette.surface,
                        ),
                  label: Text(copy.newConversation),
                  style: FilledButton.styleFrom(
                    backgroundColor: SkyScene.active(context)
                        ? palette.primary
                        : palette.textPrimary,
                    foregroundColor: palette.surface,
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: palette.error),
                      ),
                    ),
                  ),
                const SizedBox(height: 18),
                Expanded(
                  child: AssistantHistoryList<AiConversation>(
                    controller: _scroll,
                    items: conversations,
                    docked: false,
                    muted: palette.textSecondary,
                    groupSpacing: 14,
                    group: (chat) {
                      final label = AssistantHistoryList.day(
                        chat.updatedAt,
                        now,
                        copy.conversationToday,
                        copy.conversationYesterday,
                        copy.conversationEarlier,
                      );
                      return (id: label, label: label);
                    },
                    title: (chat) => chat.title,
                    empty: Center(
                      child: Text(
                        copy.conversationEmpty,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    row: (conversation) => AssistantHistoryRemoval(
                      key: ValueKey('assistant-history-row-${conversation.id}'),
                      removing: _removed.containsKey(conversation.id),
                      onRemoved: () {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted &&
                              _removed.containsKey(conversation.id)) {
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
                  ),
                ),
              ],
            ),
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
    final selected = conversation.id == controller.selectedConversationId;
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
    return AssistantHistoryRow(
      key: ValueKey('desktop-chat-row-${conversation.id}'),
      id: conversation.id,
      title: conversation.title,
      scope: scope,
      timestamp: conversation.updatedAt,
      active: selected,
      docked: docked,
      isRunning: false,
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
      deleteStyle: docked ? _desktopHistoryIconStyle() : null,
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
