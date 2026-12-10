part of '../business_panes.dart';

class _DesktopRuleSourcesPanel extends StatefulWidget {
  const _DesktopRuleSourcesPanel({
    required this.controller,
    required this.closeFocus,
    required this.game,
    required this.message,
    required this.scroll,
    required this.sourceIndex,
    required this.sourceRequest,
    required this.onClose,
    this.onOpenRules,
    this.onOpenGame,
  });

  final AppController controller;
  final FocusNode closeFocus;
  final GameInfo? game;
  final ChatMessage? message;
  final ScrollController scroll;
  final int? sourceIndex;
  final int sourceRequest;
  final VoidCallback onClose;
  final ValueChanged<GameInfo>? onOpenRules;
  final ValueChanged<GameInfo>? onOpenGame;

  @override
  State<_DesktopRuleSourcesPanel> createState() =>
      _DesktopRuleSourcesPanelState();
}

class _DesktopRuleSourcesPanelState extends State<_DesktopRuleSourcesPanel> {
  final _target = GlobalKey();
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _revealSource();
  }

  @override
  void didUpdateWidget(covariant _DesktopRuleSourcesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sourceRequest != oldWidget.sourceRequest) _revealSource();
  }

  void _revealSource() {
    if (widget.sourceIndex == null) return;
    final request = widget.sourceRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request != widget.sourceRequest) return;
      final targetContext = _target.currentContext;
      if (targetContext == null) return;
      unawaited(
        Scrollable.ensureVisible(
          targetContext,
          alignment: .12,
          duration: AppMotion.duration(context, AppMotion.scroll),
          curve: AppMotion.curve,
        ),
      );
    });
  }

  Future<void> _open(DesktopLibraryResource resource, {int? page}) async {
    if (_opening) return;
    final controller = widget.controller;
    final conversation = controller.selectedConversationId;
    final identity = controller.identityUserId;
    setState(() => _opening = true);
    bool current() =>
        mounted &&
        controller.selectedConversationId == conversation &&
        controller.identityUserId == identity &&
        !controller.isSwitchingIdentityScope;
    try {
      final document = await controller.resolveLibraryResource(resource);
      if (!mounted || !current()) return;
      if (document == null) throw StateError('Resource unavailable');
      await DocumentViewerLauncher.open(
        context,
        controller: controller,
        document: document,
        title: resource.title,
        page: page != null && page > 0 ? page : 1,
      );
    } catch (_) {
      if (mounted && current()) {
        showAppFailureNotice(
          context,
          controller.copy.localized(
            '无法打开规则资料，请重试。',
            'Could not open the source. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.controller.copy;
    final palette = AppPalette.of(context);
    final game = widget.game;
    final resources = widget.controller.libraryResources
        .where((resource) => resource.enabled && resource.canOpen)
        .toList();
    final rules = game == null
        ? <DesktopLibraryResource>[]
        : resources
              .where(
                (resource) =>
                    resource.gameSlug == game.slug &&
                    (resource.type == DesktopLibraryResourceType.rulebook ||
                        resource.type == DesktopLibraryResourceType.faq),
              )
              .toList();
    final citations = widget.message?.citations ?? const <RuleCitation>[];
    final evidence = widget.message?.evidence;
    final headerHeight = DesktopAssistantColors.headerHeight(context);
    return Material(
      key: const ValueKey('desktop-assistant-inspector'),
      color: DesktopAssistantColors.inspector(context),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.outline)),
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
                    child: Text(
                      copy.localized('规则依据与上下文', 'Rule sources & context'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    focusNode: widget.closeFocus,
                    tooltip: copy.localized('关闭规则依据', 'Close rule sources'),
                    onPressed: widget.onClose,
                    style: _workbenchButtonStyle(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: widget.scroll,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _section(
                      context,
                      copy.localized('当前资料', 'Current materials'),
                    ),
                    if (game != null) ...[
                      Text(
                        game.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (game == null)
                      _muted(
                        context,
                        copy.localized(
                          '此会话未绑定桌游资料',
                          'This chat has no game context.',
                        ),
                      )
                    else if (rules.isEmpty)
                      _muted(
                        context,
                        copy.localized(
                          '资料库暂无可用规则资料',
                          'No rule documents are available in the library.',
                        ),
                      )
                    else
                      for (final resource in rules.take(3))
                        _link(
                          context,
                          resource.title,
                          Icons.menu_book_outlined,
                          _opening ? null : () => _open(resource),
                        ),
                    if (rules.length > 3)
                      _muted(
                        context,
                        copy.localized(
                          '共 ${rules.length} 项资料',
                          '${rules.length} documents',
                        ),
                      ),
                    const SizedBox(height: 17),
                    _section(context, copy.localized('回答引用', 'Answer sources')),
                    if (citations.isEmpty && (evidence?.isEmpty ?? true))
                      _muted(
                        context,
                        copy.localized(
                          '这条回答暂无引用',
                          'No sources for this answer yet.',
                        ),
                      ),
                    for (final (index, citation) in citations.indexed)
                      _citationCard(context, citation, index, resources),
                    if (evidence != null)
                      for (final (index, item) in evidence.indexed)
                        _sourceCard(
                          context,
                          index: citations.length + index,
                          title: item.title ?? item.sourceName,
                          details: item.sourcePath,
                          quote: item.content,
                        ),
                    if (game != null &&
                        (widget.onOpenRules != null ||
                            widget.onOpenGame != null)) ...[
                      const SizedBox(height: 14),
                      Divider(height: 1, color: palette.outline),
                      const SizedBox(height: 6),
                      if (widget.onOpenRules case final openRules?)
                        _link(
                          context,
                          copy.localized('打开规则资料', 'Open rule materials'),
                          Icons.library_books_outlined,
                          () => openRules(game),
                        ),
                      if (widget.onOpenGame case final openGame?)
                        _link(
                          context,
                          copy.localized('查看桌游详情', 'View game details'),
                          Icons.open_in_new_rounded,
                          () => openGame(game),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _normalizePath(String value) {
    final normalized = value.trim().replaceAll('\\', '/');
    return normalized.startsWith('/') ? normalized.substring(1) : normalized;
  }

  Widget _citationCard(
    BuildContext context,
    RuleCitation citation,
    int index,
    List<DesktopLibraryResource> resources,
  ) {
    final copy = widget.controller.copy;
    final rawPath = citation.path?.trim().replaceAll('\\', '/');
    final path = rawPath == null || rawPath.isEmpty
        ? null
        : _normalizePath(rawPath);
    final sourceId = _normalizePath(citation.sourceId);
    final resource = (path == null && sourceId.isEmpty)
        ? null
        : resources.where((candidate) {
            final remote = _normalizePath(candidate.remotePath);
            return (path != null && remote == path) ||
                (sourceId.isNotEmpty && remote == sourceId);
          }).firstOrNull;
    final page = citation.page;
    final title = citation.title?.trim();
    return _sourceCard(
      context,
      index: index,
      title: title != null && title.isNotEmpty
          ? title
          : resource?.title ??
                (rawPath?.isNotEmpty == true
                    ? rawPath!.split('/').last
                    : null) ??
                copy.localized('引用来源', 'Source'),
      details: formatRuleSourceLocation(citation, copy) ?? rawPath,
      quote: citation.quote,
      url: citation.url,
      link: resource == null
          ? null
          : _link(
              context,
              resource.format == DesktopLibraryResourceFormat.pdf
                  ? copy.localized('打开 PDF', 'Open PDF')
                  : copy.localized('打开资料', 'Open document'),
              Icons.open_in_new_rounded,
              _opening ? null : () => _open(resource, page: page),
            ),
    );
  }

  Widget _sourceCard(
    BuildContext context, {
    required int index,
    required String title,
    String? details,
    String? quote,
    String? url,
    Widget? link,
  }) {
    final palette = AppPalette.of(context);
    final selected = widget.sourceIndex == index;
    final metadata = [
      details,
      url,
    ].whereType<String>().where((text) => text.trim().isNotEmpty);
    return Semantics(
      selected: selected,
      child: Container(
        key: selected ? _target : null,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? palette.primaryContainer : palette.surface,
          border: Border.all(
            color: selected ? palette.focusRing : palette.outline,
          ),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Column(
          key: ValueKey('desktop-rule-source-$index'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            for (final text in metadata) ...[
              const SizedBox(height: 4),
              _muted(context, text, selectable: true),
            ],
            if (quote != null && quote.trim().isNotEmpty) ...[
              const SizedBox(height: 7),
              SelectableText(
                quote.trim(),
                style: const TextStyle(fontSize: 14, height: 1.55),
              ),
            ],
            ?link,
          ],
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppPalette.of(context).textSecondary,
        ),
      ),
    ),
  );

  Widget _muted(BuildContext context, String text, {bool selectable = false}) {
    final style = TextStyle(
      fontSize: 13,
      height: 1.5,
      color: AppPalette.of(context).textSecondary,
    );
    return selectable
        ? SelectableText(text, style: style)
        : Text(text, style: style);
  }

  Widget _link(
    BuildContext context,
    String title,
    IconData icon,
    VoidCallback? action,
  ) => TextButton(
    onPressed: action,
    style: TextButton.styleFrom(
      foregroundColor: AppPalette.of(context).textPrimary,
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    ),
    child: Row(
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: const TextStyle(fontSize: 13.5))),
      ],
    ),
  );
}
