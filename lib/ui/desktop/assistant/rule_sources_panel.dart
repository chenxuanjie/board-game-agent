part of '../business_panes.dart';

class _DesktopRuleSourcesPanel extends ConsumerStatefulWidget {
  const _DesktopRuleSourcesPanel({
    required this.closeFocus,
    required this.openReference,
    required this.game,
    required this.message,
    required this.scroll,
    required this.sourceIndex,
    required this.sourceRequest,
    required this.onClose,
    this.onOpenRules,
    this.onOpenGame,
  });

  final FocusNode closeFocus;
  final ValueChanged<int> openReference;
  final GameInfo? game;
  final ChatMessage? message;
  final ScrollController scroll;
  final int? sourceIndex;
  final int sourceRequest;
  final VoidCallback onClose;
  final ValueChanged<GameInfo>? onOpenRules;
  final ValueChanged<GameInfo>? onOpenGame;

  @override
  ConsumerState<_DesktopRuleSourcesPanel> createState() =>
      _DesktopRuleSourcesPanelState();
}

class _DesktopRuleSourcesPanelState
    extends ConsumerState<_DesktopRuleSourcesPanel> {
  final _target = GlobalKey();
  bool _opening = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _revealSource();
  }

  @override
  void didUpdateWidget(covariant _DesktopRuleSourcesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game?.id != widget.game?.id) _expanded = false;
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

  Future<void> _open(
    DesktopLibraryResource resource, {
    DocumentHighlightTarget? target,
  }) async {
    if (_opening) return;

    final conversation = ref
        .read(conversationListProvider)
        .selectedConversationId;
    final identity = ref.read(activeAccountScopeProvider).scopeKey;
    setState(() => _opening = true);
    bool current() =>
        mounted &&
        ref.read(conversationListProvider).selectedConversationId ==
            conversation &&
        ref.read(activeAccountScopeProvider).scopeKey == identity &&
        !ref.read(workspaceIdentityUnavailableProvider);
    try {
      final document = await ref
          .read(documentResolverProvider)
          .resolveLibraryResource(resource);
      if (!mounted || !current()) return;
      if (document == null) throw StateError('Resource unavailable');
      await DocumentViewerLauncher.open(
        context,

        document: document,
        title: ruleDocumentTitle(
          resource.remotePath,
          title: resource.title,
          language: ref.read(appLanguageProvider),
        ),
        target: target,
      );
    } catch (_) {
      if (mounted && current()) {
        showAppFailureNotice(
          context,
          ref
              .read(appSettingsProvider.notifier)
              .copy
              .localized(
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
    ref.watch(appLanguageProvider);
    ref.watch(conversationListProvider);
    ref.watch(libraryResourcesProvider);
    ref.watch(workspaceIdentityUnavailableProvider);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final palette = AppPalette.of(context);
    final game = widget.game;
    final resources = ref
        .read(libraryResourcesProvider.notifier)
        .libraryResources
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
    final references = assistantReferenceEntries(
      citations,
      evidence ?? const [],
    );

    return AssistantReferenceFrame(
      surfaceKey: const ValueKey('desktop-assistant-inspector'),
      title: copy.localized('规则依据与上下文', 'Rule sources & context'),
      closeLabel: copy.localized('关闭规则依据', 'Close rule sources'),
      closeFocus: widget.closeFocus,
      onClose: widget.onClose,
      appearance: palette.assistantAppearance,
      background: DesktopAssistantColors.inspector(context),
      loading: _opening,
      child: SingleChildScrollView(
        controller: widget.scroll,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _section(context, copy.localized('当前资料', 'Current materials')),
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
                copy.localized('此会话未绑定桌游资料', 'This chat has no game context.'),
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
              for (final resource in _expanded ? rules : rules.take(3))
                _link(
                  context,
                  resource.title,
                  Icons.menu_book_outlined,
                  _opening ? null : () => _open(resource),
                ),

            if (rules.length > 3)
              _link(
                context,
                _expanded
                    ? copy.localized('收起资料', 'Show fewer documents')
                    : copy.localized(
                        '共 ${rules.length} 项资料',
                        '${rules.length} documents',
                      ),
                _expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                () => setState(() => _expanded = !_expanded),
              ),
            const SizedBox(height: 17),
            _section(context, copy.localized('回答引用', 'Answer sources')),
            if (references.isEmpty)
              _muted(
                context,
                copy.localized('这条回答暂无引用', 'No sources for this answer yet.'),
              ),
            for (final reference in references)
              _citationCard(
                context,
                reference.citation,
                reference.index,
                resources,
              ),
            if (game != null &&
                (widget.onOpenRules != null || widget.onOpenGame != null)) ...[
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
    );
  }

  Future<void> _openUrl(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Some platforms report a missing handler with an exception.
    }
    if (!mounted) return;
    showAppFailureNotice(
      context,
      ref
          .read(appSettingsProvider.notifier)
          .copy
          .localized(
            '无法打开链接，请复制后在浏览器中打开。',
            'Could not open link. Copy it into a browser.',
          ),
    );
  }

  Widget? _documentLink(
    BuildContext context,
    DesktopLibraryResource? resource, {
    DocumentHighlightTarget? target,
  }) {
    if (resource == null) return null;
    final copy = ref.read(appSettingsProvider.notifier).copy;
    return _link(
      context,
      resource.format == DesktopLibraryResourceFormat.pdf
          ? copy.localized('打开 PDF', 'Open PDF')
          : copy.localized('打开资料', 'Open document'),
      Icons.open_in_new_rounded,
      _opening ? null : () => _open(resource, target: target),
    );
  }

  Widget _citationCard(
    BuildContext context,
    RuleCitation citation,
    int index,
    List<DesktopLibraryResource> resources,
  ) {
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final rawPath = citation.path?.trim().replaceAll('\\', '/');
    final resource = findAssistantReferenceResource(
      resources,
      path: rawPath,
      sourceId: citation.resourceId ?? citation.sourceId,
    );
    final title = citation.sourceType == 'web'
        ? citation.title ?? copy.localized('联网网页', 'Web page')
        : ruleDocumentTitle(
            rawPath ?? resource?.remotePath ?? citation.sourceId,
            title: resource?.title ?? citation.title,
            language: copy.language,
          );
    return _sourceCard(
      context,
      index: index,
      title: title,
      details: formatRuleSourceLocation(
        citation,
        copy,
        title: title,
        compact: false,
      ),
      quote: citation.quote,
      url: citation.permalink ?? citation.url,
      link: citation.resourceId != null
          ? _link(
              context,
              copy.localized('打开原文', 'Open source'),
              Icons.open_in_new_rounded,
              () => widget.openReference(index),
            )
          : _documentLink(
              context,
              resource,
              target: DocumentHighlightTarget(
                page: citation.page,
                section: citation.section,
                lineStart: citation.lineStart,
                lineEnd: citation.lineEnd,
                quote: citation.quote,
              ),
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
      if (AssistantCitationLink.parse(url) == null) url,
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
            if (url != null && AssistantCitationLink.parse(url) != null)
              AssistantCitationLink(
                url: url,
                onOpen: _openUrl,
                copy: ref.read(appSettingsProvider.notifier).copy.assistantCopy,
              ),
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
