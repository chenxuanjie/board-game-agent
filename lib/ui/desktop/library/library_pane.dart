part of '../business_panes.dart';

class DesktopLibraryPane extends StatefulWidget {
  const DesktopLibraryPane({
    super.key,
    required this.controller,
    this.filter,
    this.gameSlug,
    this.onShowAllResources,
    this.onFilterChanged,
  });

  final AppController controller;
  final DesktopLibraryResourceType? filter;
  final String? gameSlug;
  final VoidCallback? onShowAllResources;
  final ValueChanged<DesktopLibraryResourceType?>? onFilterChanged;

  @override
  State<DesktopLibraryPane> createState() => DesktopLibraryPaneState();
}

class DesktopLibraryPaneState extends State<DesktopLibraryPane> {
  String? _openingItemId;
  String? _downloadingItemId;
  bool _choosingDownloadDirectory = false;
  final Map<String, String> _downloadResults = {};
  final Set<String> _downloadFailures = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.controller.resources.refreshLibraryResources());
      }
    });
  }

  @override
  Widget build(BuildContext context) => WorkspaceConsumer(
    container: widget.controller.providers,
    builder: (context, ref, _) {
      final resources = ref.watch(libraryResourcesProvider);
      final games = ref.watch(catalogSnapshotProvider);
      final AppCopy copy = widget.controller.copy;
      if (!widget.controller.documents.libraryAccessAllowed) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                copy.localized(
                  '公开资料暂不可用，请检查服务地址',
                  'Public library unavailable. Check the service URL.',
                ),
              ),
              const SizedBox(height: 16),
              if (AccountScope.maybeOf(context)?.supportsSignIn == true)
                FilledButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const AccountScreen()),
                  ),
                  child: Text(copy.localized('连接设置', 'Connection settings')),
                ),
            ],
          ),
        );
      }
      if (games.isEmpty) {
        return _DesktopNoGamesPane(
          controller: widget.controller,
          title: copy.desktopLibraryEmptyTitle,
          message: copy.desktopLibraryEmptyMessage,
        );
      }
      final AppPalette palette = AppPalette.of(context);
      final List<DesktopLibraryResource> items = resources.items;
      final List<DesktopLibraryResource> visible = items
          .where(
            (item) =>
                (widget.gameSlug == null || item.gameSlug == widget.gameSlug) &&
                (widget.filter == null || item.type == widget.filter),
          )
          .toList(growable: false);
      final gameTitle = games
          .where((game) => game.slug == widget.gameSlug)
          .firstOrNull
          ?.title;
      return CustomScrollView(
        slivers: <Widget>[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(28, 26, 28, 0),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      gameTitle == null
                          ? copy.desktopLibraryTitle
                          : '$gameTitle · ${copy.desktopLibraryTitle}',
                      style: Theme.of(context).textTheme.displaySmall?.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (widget.gameSlug != null)
                    TextButton(
                      onPressed: widget.onShowAllResources,
                      child: Text(copy.localized('全部资料', 'All files')),
                    ),
                  IconButton(
                    key: const ValueKey<String>('desktop-library-refresh'),
                    tooltip: copy.desktopRefreshLibrary,
                    onPressed: resources.refreshing
                        ? null
                        : () => unawaited(
                            widget.controller.resources.refreshLibraryResources(
                              force: true,
                            ),
                          ),
                    icon: resources.refreshing
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
          ),
          if (resources.phase == LibraryLoadState.failure)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
              sliver: SliverToBoxAdapter(
                child: _LibraryStatusBanner(
                  icon: Icons.cloud_off_rounded,
                  color: palette.warning,
                  message: copy.desktopLibraryUnavailable,
                  detail: resources.error,
                  actionLabel: copy.desktopRetry,
                  onAction: () => unawaited(
                    widget.controller.resources.refreshLibraryResources(
                      force: true,
                    ),
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(28, 18, 28, 0),
            sliver: SliverToBoxAdapter(
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: palette.outline),
                ),
                child: Wrap(
                  spacing: 4,
                  children: <Widget>[
                    _LibraryFilterChip(
                      label: copy.desktopAll,
                      selected: widget.filter == null,
                      onTap: () => widget.onFilterChanged?.call(null),
                    ),
                    _LibraryFilterChip(
                      label: copy.desktopRulebook,
                      selected:
                          widget.filter == DesktopLibraryResourceType.rulebook,
                      onTap: () => widget.onFilterChanged?.call(
                        DesktopLibraryResourceType.rulebook,
                      ),
                    ),
                    _LibraryFilterChip(
                      label: copy.desktopFaq,
                      selected: widget.filter == DesktopLibraryResourceType.faq,
                      onTap: () => widget.onFilterChanged?.call(
                        DesktopLibraryResourceType.faq,
                      ),
                    ),
                    _LibraryFilterChip(
                      label: copy.desktopLibraryPlayerAid,
                      selected:
                          widget.filter == DesktopLibraryResourceType.playerAid,
                      onTap: () => widget.onFilterChanged?.call(
                        DesktopLibraryResourceType.playerAid,
                      ),
                    ),
                    _LibraryFilterChip(
                      label: copy.desktopLibraryOther,
                      selected:
                          widget.filter == DesktopLibraryResourceType.other,
                      onTap: () => widget.onFilterChanged?.call(
                        DesktopLibraryResourceType.other,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (resources.phase == LibraryLoadState.loading && items.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 56),
                child: Center(child: CircularProgressIndicator()),
              ),
            )
          else if (resources.phase == LibraryLoadState.empty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 56),
                child: Center(child: Text(copy.desktopLibraryNoResources)),
              ),
            )
          else if (visible.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 56),
                child: Center(
                  child: Text(copy.desktopLibraryFilterNoResources),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 28),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (BuildContext context, int index) {
                  final DesktopLibraryResource resource = visible[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _LibraryItemTile(
                      key: ValueKey<String>('library-item-${resource.id}'),
                      resource: resource,
                      copy: copy,
                      isLoading:
                          _openingItemId == resource.id ||
                          _downloadingItemId == resource.id,
                      isDownloading: _downloadingItemId == resource.id,
                      result: _downloadResults[resource.id],
                      failed: _downloadFailures.contains(resource.id),
                      onOpen:
                          _openingItemId != null ||
                              _downloadingItemId != null ||
                              _choosingDownloadDirectory
                          ? null
                          : () => _openItem(resource),
                      onDownload:
                          _openingItemId != null ||
                              _downloadingItemId != null ||
                              _choosingDownloadDirectory
                          ? null
                          : () => _downloadItem(resource),
                    ),
                  );
                },
              ),
            ),
        ],
      );
    },
  );

  Future<void> _openItem(DesktopLibraryResource resource) async {
    if (_openingItemId != null ||
        _downloadingItemId != null ||
        _choosingDownloadDirectory) {
      return;
    }
    if (!resource.canOpen) {
      final AppCopy copy = widget.controller.copy;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(copy.desktopOpenUnavailableMessage)),
        );
      return;
    }

    setState(() => _openingItemId = resource.id);
    try {
      final ResolvedDocument? document = await widget.controller.documents
          .resolveLibraryResource(resource);
      if (!mounted) return;
      if (document == null) {
        _showDocumentUnavailable(resource.title);
        return;
      }
      await _openResolvedDocument(
        document,
        '${resource.gameTitle} · ${_displayResourceTitle(resource)}',
      );
    } catch (error) {
      if (mounted) _showDocumentUnavailable(resource.title, error: error);
    } finally {
      if (mounted) setState(() => _openingItemId = null);
    }
  }

  Future<void> _downloadItem(DesktopLibraryResource resource) async {
    if (_openingItemId != null ||
        _downloadingItemId != null ||
        _choosingDownloadDirectory) {
      return;
    }
    if (kIsWeb) {
      _showDownloadUnavailable('当前 Web 端不支持选择本地下载目录');
      return;
    }

    setState(() => _choosingDownloadDirectory = true);
    try {
      final String? directory = await FilePicker.platform.getDirectoryPath(
        dialogTitle: widget.controller.copy.desktopDownloadDirectory,
      );
      if (!mounted || directory == null || directory.trim().isEmpty) {
        return;
      }
      setState(() {
        _choosingDownloadDirectory = false;
        _downloadingItemId = resource.id;
        _downloadResults.remove(resource.id);
        _downloadFailures.remove(resource.id);
      });
      final String? destination = await widget.controller.resources
          .downloadLibraryResource(
            resource: resource,
            directoryPath: directory,
          );
      if (!mounted) return;
      if (destination == null) {
        setState(() {
          _downloadFailures.add(resource.id);
          _downloadResults[resource.id] =
              widget.controller.copy.desktopDownloadFailed;
        });
        return;
      }
      setState(
        () => _downloadResults[resource.id] = widget.controller.copy
            .desktopDownloadedTo(destination),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _downloadFailures.add(resource.id);
          _downloadResults[resource.id] = widget.controller.copy
              .desktopDownloadError(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _downloadingItemId = null;
          _choosingDownloadDirectory = false;
        });
      }
    }
  }

  String _displayResourceTitle(DesktopLibraryResource resource) {
    final AppCopy copy = widget.controller.copy;
    switch (resource.type) {
      case DesktopLibraryResourceType.rulebook:
        return resource.isRemote
            ? copy.desktopRulebook
            : '官方${copy.desktopRulebook}';
      case DesktopLibraryResourceType.faq:
        return resource.isRemote ? copy.desktopFaq : '官方 ${copy.desktopFaq}';
      case DesktopLibraryResourceType.playerAid:
        return copy.desktopLibraryPlayerAid;
      case DesktopLibraryResourceType.assetIndex:
      case DesktopLibraryResourceType.reference:
      case DesktopLibraryResourceType.supplement:
      case DesktopLibraryResourceType.other:
        return resource.title.replaceAll(RegExp(r'[_-]+'), ' ').trim();
    }
  }

  void _showDownloadUnavailable(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openResolvedDocument(
    ResolvedDocument document,
    String title,
  ) async {
    if (document.renderType == DocumentRenderType.markdown) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => MarkdownDocumentScreen(
            controller: widget.controller,
            remotePath: document.remotePath,
            title: title,
          ),
        ),
      );
      return;
    }
    if (document.renderType != DocumentRenderType.pdf) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => LibraryResourceDocumentScreen(
            controller: widget.controller,
            document: document,
            title: title,
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PdfDocumentScreen(
          controller: widget.controller,
          title: title,
          remotePath: document.remotePath,
        ),
      ),
    );
  }

  void _showDocumentUnavailable(String title, {Object? error}) {
    final String suffix = error == null ? '' : '：$error';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$title暂不可用$suffix')));
  }
}

class _LibraryStatusBanner extends StatelessWidget {
  const _LibraryStatusBanner({
    required this.icon,
    required this.color,
    required this.message,
    this.detail,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color color;
  final String message;
  final String? detail;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail != null && detail!.trim().isNotEmpty)
                  Text(
                    detail!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

class _LibraryFilterChip extends StatelessWidget {
  const _LibraryFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        backgroundColor: selected
            ? palette.primary.withValues(alpha: 0.16)
            : null,
        foregroundColor: selected ? palette.textPrimary : palette.textSecondary,
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(
          color: selected ? palette.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: Text(label),
    );
  }
}

class _LibraryItemTile extends StatelessWidget {
  const _LibraryItemTile({
    super.key,
    required this.resource,
    required this.copy,
    required this.isLoading,
    required this.isDownloading,
    required this.onOpen,
    required this.onDownload,
    this.result,
    this.failed = false,
  });

  final DesktopLibraryResource resource;
  final AppCopy copy;
  final bool isLoading;
  final bool isDownloading;
  final VoidCallback? onOpen;
  final VoidCallback? onDownload;
  final String? result;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final IconData icon = switch (resource.type) {
      DesktopLibraryResourceType.rulebook => Icons.menu_book_outlined,
      DesktopLibraryResourceType.faq => Icons.fact_check_outlined,
      DesktopLibraryResourceType.assetIndex => Icons.description_outlined,
      DesktopLibraryResourceType.reference => Icons.description_outlined,
      DesktopLibraryResourceType.playerAid => Icons.description_outlined,
      DesktopLibraryResourceType.supplement => Icons.description_outlined,
      DesktopLibraryResourceType.other => Icons.description_outlined,
    };
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isLoading || !resource.canOpen ? null : onOpen,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.outline),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Tooltip(
                  message: _formatLabel(),
                  child: Icon(
                    switch (resource.format) {
                      DesktopLibraryResourceFormat.pdf =>
                        Icons.picture_as_pdf_outlined,
                      DesktopLibraryResourceFormat.image =>
                        Icons.image_outlined,
                      _ => icon,
                    },
                    size: 20,
                    color: palette.primary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AnimatedSize(
                  duration: AppMotion.duration(context, AppMotion.content),
                  curve: AppMotion.curve,
                  alignment: Alignment.topLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${resource.gameTitle} · ${_displayTitle()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${_typeLabel()} · ${_languageLabel()}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (result != null)
                        Tooltip(
                          message: result!,
                          child: AnimatedSwitcher(
                            duration: AppMotion.duration(context),
                            child: Text(
                              failed
                                  ? copy.localized(
                                      '下载未完成，请重试',
                                      'Download incomplete. Retry.',
                                    )
                                  : copy.localized('已下载', 'Downloaded'),
                              key: ValueKey((result, failed)),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: failed
                                        ? palette.error
                                        : palette.success,
                                  ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (isLoading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else ...<Widget>[
                PopupMenuButton<_LibraryItemAction>(
                  popUpAnimationStyle: AppMotion.menuStyle(context),
                  key: ValueKey<String>('library-more-${resource.id}'),
                  enabled: onOpen != null || onDownload != null,
                  tooltip: onOpen == null && onDownload == null
                      ? copy.localized(
                          '正在处理资料，请稍候',
                          'Processing a resource. Please wait.',
                        )
                      : copy.desktopMore,
                  onSelected: (_LibraryItemAction action) {
                    switch (action) {
                      case _LibraryItemAction.open:
                        onOpen?.call();
                      case _LibraryItemAction.download:
                        onDownload?.call();
                    }
                  },
                  itemBuilder: (BuildContext context) =>
                      <PopupMenuEntry<_LibraryItemAction>>[
                        PopupMenuItem<_LibraryItemAction>(
                          value: _LibraryItemAction.open,
                          enabled: resource.canOpen && onOpen != null,
                          child: Text(
                            resource.canOpen
                                ? copy.desktopOpen
                                : copy.desktopOpenUnavailable,
                          ),
                        ),
                        PopupMenuItem<_LibraryItemAction>(
                          value: _LibraryItemAction.download,
                          enabled: onDownload != null,
                          child: Text(copy.desktopDownload),
                        ),
                      ],
                  icon: isDownloading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.more_horiz_rounded),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _displayTitle() {
    switch (resource.type) {
      case DesktopLibraryResourceType.rulebook:
        return copy.desktopRulebook;
      case DesktopLibraryResourceType.faq:
        return copy.desktopFaq;
      case DesktopLibraryResourceType.playerAid:
        return copy.desktopLibraryPlayerAid;
      case DesktopLibraryResourceType.assetIndex:
      case DesktopLibraryResourceType.reference:
      case DesktopLibraryResourceType.supplement:
      case DesktopLibraryResourceType.other:
        final String title = resource.title.trim();
        return title
            .replaceAll(RegExp(r'[_-]+'), ' ')
            .replaceFirst(RegExp(r'\.[^.]+$'), '')
            .trim();
    }
  }

  String _typeLabel() {
    switch (resource.type) {
      case DesktopLibraryResourceType.rulebook:
        return copy.desktopRulebook;
      case DesktopLibraryResourceType.faq:
        return copy.desktopFaq;
      case DesktopLibraryResourceType.assetIndex:
      case DesktopLibraryResourceType.reference:
      case DesktopLibraryResourceType.playerAid:
      case DesktopLibraryResourceType.supplement:
      case DesktopLibraryResourceType.other:
        return copy.desktopLibraryOther;
    }
  }

  String _languageLabel() {
    final String language = resource.language.trim();
    if (language == '中文') return copy.isChinese ? '中文' : 'Chinese';
    if (language == '英文') return copy.isChinese ? '英文' : 'English';
    if (language == '多语言') return copy.isChinese ? '多语言' : 'Multilingual';
    return copy.isChinese ? language : 'Unspecified';
  }

  String _formatLabel() {
    switch (resource.format) {
      case DesktopLibraryResourceFormat.markdown:
        return 'Markdown';
      case DesktopLibraryResourceFormat.pdf:
        return 'PDF';
      case DesktopLibraryResourceFormat.html:
        return 'HTML';
      case DesktopLibraryResourceFormat.text:
        return copy.isChinese ? '文本' : 'Text';
      case DesktopLibraryResourceFormat.image:
        return copy.isChinese ? '图片' : 'Image';
      case DesktopLibraryResourceFormat.other:
        return copy.isChinese ? '文件' : 'File';
    }
  }
}

enum _LibraryItemAction { open, download }
