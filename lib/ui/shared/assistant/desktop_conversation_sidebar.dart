part of 'conversation_drawer.dart';

extension _DesktopConversationSidebar on _ConversationHistoryPanelState {
  void _toggleSearch() => _updateDesktopHistory(() {
    _searchOpen = !_searchOpen;
    _query = '';
    _searchController.clear();
  });

  void _clearSearchQuery() => _updateDesktopHistory(() {
    _query = '';
    _searchController.clear();
  });

  Widget _desktopSidebar(BuildContext context, List<AiConversation> chats) {
    final controller = widget.controller;
    final copy = controller.copy;
    final palette = AppPalette.of(context);
    final sky = SkyScene.active(context);
    final headerHeight = DesktopAssistantColors.headerHeight(context);
    final showShortcut = MediaQuery.textScalerOf(context).scale(12) <= 16.5;
    final gameNames = {
      for (final game in controller.games) game.id: game.title,
    };
    final groups = <String, List<AiConversation>>{};
    final query = _query.trim().toLowerCase();
    String groupName(String key) => key == 'global'
        ? copy.localized('通用对话', 'General chats')
        : gameNames[key.substring('game:'.length)] ??
              copy.localized('桌游对话', 'Game chats');
    for (final chat in chats) {
      final key = chat.isGlobal ? 'global' : 'game:${chat.gameId ?? ''}';
      if (chat.title.toLowerCase().contains(query) ||
          groupName(key).toLowerCase().contains(query)) {
        (groups[key] ??= []).add(chat);
      }
    }
    final shortcut = Theme.of(context).platform == TargetPlatform.macOS
        ? '⌘ N'
        : 'Ctrl N';
    final configured = controller.aiApiConfig.isConfigured;
    final service = configured
        ? controller.aiApiConfig.name
        : copy.localized('尚未配置 AI 服务', 'AI service not configured');
    return Focus(
      onKeyEvent: (_, event) {
        if (_searchOpen &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          _toggleSearch();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        key: const ValueKey('desktop-conversation-sidebar'),
        color: AssistantBackdrop.active(context)
            ? Colors.transparent
            : palette.surfaceContainer,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: palette.outline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: headerHeight,
                padding: const EdgeInsets.only(left: 14, right: 6),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: palette.outline)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              copy.localized('AI 助手', 'AI Assistant'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: palette.primaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              child: Text(
                                '${chats.length}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('desktop-conversation-search-toggle'),
                      tooltip: copy.localized('筛选会话', 'Filter chats'),
                      isSelected: _searchOpen,
                      onPressed: _toggleSearch,
                      icon: AssistantVectorIcon(
                        glyph: AssistantVectorGlyph.find,
                        size: 17.5,
                        color: palette.textSecondary,
                      ),
                      selectedIcon: AssistantVectorIcon(
                        glyph: AssistantVectorGlyph.find,
                        size: 17.5,
                        color: palette.textPrimary,
                      ),
                      style: _desktopHistoryIconStyle(
                        selectedBackground: _searchOpen
                            ? palette.primaryContainer
                            : null,
                      ),
                    ),
                    TextFieldTapRegion(
                      child: IconButton(
                        key:
                            widget.closeTriggerKey ??
                            const ValueKey(
                              'desktop-conversation-sidebar-close',
                            ),
                        focusNode: widget.closeFocusNode,
                        tooltip: copy.closeConversations,
                        onPressed: widget.onClose,
                        icon: AssistantVectorIcon(
                          glyph: AssistantVectorGlyph.drawerClose,
                          size: 19,
                          color: palette.textSecondary,
                        ),
                        style: _desktopHistoryIconStyle(),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: FilledButton(
                  key: const ValueKey('assistant-new-conversation'),
                  onPressed: _deletingId != null
                      ? null
                      : widget.onNewConversation,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: sky
                        ? palette.primary
                        : palette.textPrimary,
                    foregroundColor: palette.surface,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.add_rounded, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          copy.newConversation,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (showShortcut) ...[
                        const SizedBox(width: 4),
                        Text(
                          shortcut,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.surface.withValues(alpha: .66),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_searchOpen)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: TextField(
                    key: const ValueKey('desktop-conversation-search'),
                    controller: _searchController,
                    autofocus: true,
                    onChanged: (value) =>
                        _updateDesktopHistory(() => _query = value),
                    style: const TextStyle(fontSize: 14),
                    decoration: InputDecoration(
                      hintText: copy.localized(
                        '搜索会话或桌游',
                        'Search chats or games',
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: palette.surface,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 10,
                      ),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: copy.localized('清除搜索', 'Clear search'),
                              onPressed: _clearSearchQuery,
                              style: _desktopHistoryIconStyle(),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: palette.textSecondary,
                              ),
                            ),
                      suffixIconConstraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: palette.outline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: palette.outline),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                          color: palette.focusRing,
                          width: 1.2,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(fontSize: 12, color: palette.error),
                    ),
                  ),
                ),
              Expanded(
                child: groups.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            query.isEmpty
                                ? copy.conversationEmpty
                                : copy.localized(
                                    '没有匹配的会话',
                                    'No matching chats',
                                  ),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      )
                    : ListView(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                        children: [
                          for (final group in groups.entries) ...[
                            _desktopGroup(
                              context,
                              group.key,
                              groupName(group.key),
                              group.value.length,
                              query.isNotEmpty,
                            ),
                            if (query.isNotEmpty ||
                                !_collapsedGames.contains(group.key))
                              for (final conversation in group.value)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: _DesktopConversationRow(
                                    key: ValueKey(
                                      'desktop-chat-row-${conversation.id}',
                                    ),
                                    conversation: conversation,
                                    selected:
                                        conversation.id ==
                                        controller.selectedConversationId,
                                    deleting: conversation.id == _deletingId,
                                    deleteLabel: copy.localized(
                                      '删除会话',
                                      'Delete conversation',
                                    ),
                                    justNow: copy.localized('刚刚', 'Now'),
                                    onSelect: _deletingId != null
                                        ? null
                                        : () => controller.assistantSession
                                              .selectConversation(
                                                conversation.id,
                                              ),
                                    onDelete: _deletingId != null
                                        ? null
                                        : () => _delete(conversation),
                                  ),
                                ),
                            const SizedBox(height: 10),
                          ],
                        ],
                      ),
              ),
              Container(
                constraints: const BoxConstraints(minHeight: 38),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: palette.outline)),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Tooltip(
                  message: service,
                  child: Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: configured
                            ? palette.success
                            : palette.textSecondary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          service,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _desktopGroup(
    BuildContext context,
    String key,
    String name,
    int count,
    bool filtering,
  ) {
    final palette = AppPalette.of(context);
    final expanded = filtering || !_collapsedGames.contains(key);
    return Semantics(
      expanded: expanded,
      child: TextButton(
        key: ValueKey('desktop-conversation-group-$key'),
        style: TextButton.styleFrom(
          foregroundColor: palette.textSecondary,
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: filtering
            ? null
            : () => _updateDesktopHistory(() {
                if (expanded) {
                  _collapsedGames.add(key);
                } else {
                  _collapsedGames.remove(key);
                }
              }),
        child: Row(
          children: [
            Icon(
              expanded
                  ? Icons.expand_more_rounded
                  : Icons.chevron_right_rounded,
              size: 16,
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Text('$count', style: const TextStyle(fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}

ButtonStyle _desktopHistoryIconStyle({Color? selectedBackground}) =>
    IconButton.styleFrom(
      minimumSize: const Size.square(34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
      backgroundColor: selectedBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );

class _DesktopConversationRow extends StatefulWidget {
  const _DesktopConversationRow({
    super.key,
    required this.conversation,
    required this.selected,
    required this.deleting,
    required this.deleteLabel,
    required this.justNow,
    required this.onSelect,
    required this.onDelete,
  });

  final AiConversation conversation;
  final bool selected;
  final bool deleting;
  final String deleteLabel;
  final String justNow;
  final VoidCallback? onSelect;
  final VoidCallback? onDelete;

  @override
  State<_DesktopConversationRow> createState() =>
      _DesktopConversationRowState();
}

class _DesktopConversationRowState extends State<_DesktopConversationRow> {
  bool _hover = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final elapsed = DateTime.now().difference(widget.conversation.updatedAt);
    final time = elapsed.inDays >= 1
        ? '${elapsed.inDays}d'
        : elapsed.inHours >= 1
        ? '${elapsed.inHours}h'
        : elapsed.inMinutes >= 1
        ? '${elapsed.inMinutes}m'
        : widget.justNow;
    final showDelete =
        widget.selected ||
        widget.deleting ||
        _hover ||
        _focused ||
        MediaQuery.accessibleNavigationOf(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (value) => setState(() => _focused = value),
        child: Material(
          color: widget.selected
              ? palette.primaryContainer
              : _hover
              ? palette.primaryContainer.withValues(alpha: .58)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            alignment: Alignment.centerRight,
            children: [
              Semantics(
                selected: widget.selected,
                child: InkWell(
                  key: ValueKey(
                    'assistant-conversation-${widget.conversation.id}',
                  ),
                  onTap: widget.onSelect,
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 38),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        10,
                        6,
                        showDelete ? 36 : 10,
                        6,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.conversation.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: widget.selected
                                    ? FontWeight.w500
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          if (!showDelete) ...[
                            const SizedBox(width: 6),
                            Text(
                              time,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: palette.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedOpacity(
                opacity: showDelete ? 1 : 0,
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 140),
                ),
                alwaysIncludeSemantics: true,
                child: IgnorePointer(
                  ignoring: !showDelete,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 1),
                    child: IconButton(
                      key: ValueKey(
                        'assistant-delete-conversation-${widget.conversation.id}',
                      ),
                      tooltip: widget.deleteLabel,
                      onPressed: widget.onDelete,
                      style: _desktopHistoryIconStyle(),
                      icon: widget.deleting
                          ? const SizedBox.square(
                              dimension: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : AssistantVectorIcon(
                              glyph: AssistantVectorGlyph.delete,
                              size: 16,
                              color: palette.textSecondary,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
