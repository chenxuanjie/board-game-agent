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
    this.sourcePulseRequest = 0,
    this.loadingBanner,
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
  final int sourcePulseRequest;
  final Widget? loadingBanner;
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
    final references = referencePassages(
      assistantReferenceEntries(citations, evidence ?? const []),
      selected: widget.sourceIndex,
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?widget.loadingBanner,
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
                    for (final resource in _expanded ? rules : rules.take(3))
                      _link(
                        context,
                        resource.title,
                        resource.type == DesktopLibraryResourceType.faq
                            ? CitationKind.faq.icon
                            : CitationKind.book.icon,
                        _opening ? null : () => _open(resource),
                        iconColor:
                            (resource.type == DesktopLibraryResourceType.faq
                                    ? CitationKind.faq
                                    : CitationKind.book)
                                .color(context, palette),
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
                      copy.localized(
                        '这条回答暂无引用',
                        'No sources for this answer yet.',
                      ),
                    )
                  else
                    Builder(
                      builder: (BuildContext context) {
                        final disambiguate = disambiguatedCitationIndices(
                          references
                              .map(
                                (group) =>
                                    group.entryFor(widget.sourceIndex).citation,
                              )
                              .toList(growable: false),
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (int i = 0; i < references.length; i++)
                              _citationCard(
                                context,
                                references[i],
                                resources,
                                disambiguateEdition: disambiguate.contains(i),
                              ),
                          ],
                        );
                      },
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

  Widget _citationCard(
    BuildContext context,
    AssistantReferenceGroup group,
    List<DesktopLibraryResource> resources, {
    required bool disambiguateEdition,
  }) {
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final palette = AppPalette.of(context);
    final entry = group.entryFor(widget.sourceIndex);
    final citation = entry.citation;
    final index = entry.index;
    final rawPath = citation.path?.trim().replaceAll('\\', '/');
    final resource = findAssistantReferenceResource(
      resources,
      path: rawPath,
      sourceId: citation.resourceId ?? citation.sourceId,
    );
    final title =
        (isWebRuleCitation(citation) ? null : group.title(copy)) ??
        resolveRuleCitationTitle(
          citation,
          copy,
          fallbackPath: rawPath ?? resource?.remotePath,
          resourceTitle: resource?.title,
        );
    final selected = widget.sourceIndex == index;
    final VoidCallback? onOpenDocument;
    if (citation.isIndexedPassage ||
        citation.resourceId != null ||
        !isWebRuleCitation(citation) ||
        (citation.permalink ?? citation.url) == null) {
      onOpenDocument = () => widget.openReference(index);
    } else {
      onOpenDocument = null;
    }
    return CitationReferenceCard(
      key: selected ? _target : null,
      cardKey: ValueKey('desktop-rule-source-$index'),
      citation: citation,
      title: title,
      mergedPages: group.title(copy) == null ? null : group.pageLabel(copy),
      palette: palette,
      copy: copy,
      selected: selected,
      pulseRequest: selected && widget.sourcePulseRequest > 0
          ? widget.sourcePulseRequest
          : 0,
      disambiguateEdition: disambiguateEdition,
      onOpenDocument: onOpenDocument,
      openDocumentLabel: citation.isStructuredFaqCitation
          ? copy.localized('查看 FAQ 条目', 'View FAQ entry')
          : null,
      onOpenUrl: _openUrl,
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
    VoidCallback? action, {
    Color? iconColor,
  }) => TextButton(
    onPressed: action,
    style: TextButton.styleFrom(
      foregroundColor: AppPalette.of(context).textPrimary,
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    ),
    child: Row(
      children: [
        Icon(icon, size: 16, color: iconColor),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: const TextStyle(fontSize: 13.5))),
      ],
    ),
  );
}
