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
    final query = _query.trim().toLowerCase();
    String groupName(String key) => key == 'global'
        ? copy.localized('通用对话', 'General chats')
        : gameNames[key.substring('game:'.length)] ??
              copy.localized('桌游对话', 'Game chats');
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
                child: AssistantHistoryList<AiConversation>(
                  controller: _scroll,
                  items: chats,
                  query: query,
                  docked: true,
                  muted: palette.textSecondary,
                  groupSpacing: 10,
                  collapsed: _collapsedGames,
                  toggle: (id) => _updateDesktopHistory(() {
                    if (!_collapsedGames.remove(id)) _collapsedGames.add(id);
                  }),
                  headerKey: (id) => ValueKey('desktop-conversation-group-$id'),
                  group: (chat) {
                    final id = chat.isGlobal
                        ? 'global'
                        : 'game:${chat.gameId ?? ''}';
                    return (id: id, label: groupName(id));
                  },
                  title: (chat) => chat.title,
                  row: (chat) => _row(context, chat, docked: true),
                  empty: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        query.isEmpty
                            ? copy.conversationEmpty
                            : copy.localized('没有匹配的会话', 'No matching chats'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ),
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
}

ButtonStyle _desktopHistoryIconStyle({Color? selectedBackground}) =>
    IconButton.styleFrom(
      minimumSize: const Size.square(34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
      backgroundColor: selectedBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
