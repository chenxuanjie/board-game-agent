import 'dart:async';
import 'dart:math' as math;

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantCitationLink;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode, launchUrl;

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/library/state/document_resolver_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import '../app_failure_notice.dart';
import 'document_export_io.dart'
    if (dart.library.js_interop) 'document_export_web.dart';
import 'document_failure_view.dart';
import 'document_highlight_target.dart';

enum _PdfMenuAction { outline, rotate, openExternal, download }

class PdfDocumentScreen extends ConsumerStatefulWidget {
  const PdfDocumentScreen({
    super.key,
    required this.remotePath,
    required this.title,
    this.initialPage = 1,
    this.verifiedBytes,
    this.target,
    this.onCollapse,
  });

  final String remotePath;
  final String title;
  final int initialPage;
  final List<int>? verifiedBytes;
  final DocumentHighlightTarget? target;
  final VoidCallback? onCollapse;

  @override
  ConsumerState<PdfDocumentScreen> createState() => _PdfDocumentScreenState();
}

class _PdfDocumentScreenState extends ConsumerState<PdfDocumentScreen> {
  final PdfViewerController _pdfController = PdfViewerController();
  final GlobalKey<PdfDocumentBodyState> _bodyKey =
      GlobalKey<PdfDocumentBodyState>();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  bool _searchOpen = false;
  bool _exporting = false;
  List<PdfOutlineNode> _outline = const <PdfOutlineNode>[];
  int _matchCount = 0;
  int? _currentMatchIndex;
  bool _isSearching = false;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _openSearch() {
    if (!_searchOpen) {
      setState(() => _searchOpen = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _closeSearch() {
    if (!_searchOpen) return;
    _searchController.clear();
    _bodyKey.currentState?.clearSearch();
    setState(() {
      _searchOpen = false;
      _matchCount = 0;
      _currentMatchIndex = null;
      _isSearching = false;
    });
  }

  void _fitWidth() {
    if (!_pdfController.isReady) return;
    final int page = _bodyKey.currentState?.currentPage ?? 1;
    final Matrix4? matrix = _pdfController.calcMatrixFitWidthForPage(
      pageNumber: page,
    );
    if (matrix != null) {
      unawaited(_pdfController.goTo(matrix));
    }
  }

  Future<void> _rotateClockwise() async {
    if (!_pdfController.isReady) return;
    await _pdfController.useDocument((PdfDocument document) async {
      document.pages = document.pages
          .map((PdfPage page) => page.rotatedCW90())
          .toList(growable: false);
    });
  }

  Future<void> _showOutline(AppCopy copy) async {
    if (_outline.isEmpty) return;
    final bool wide = MediaQuery.sizeOf(context).width >= 720;
    final PdfOutlineNode? selected;
    if (wide) {
      selected = await showDialog<PdfOutlineNode>(
        context: context,
        builder: (BuildContext dialogContext) => AlertDialog(
          title: Text(copy.localized('目录', 'Outline')),
          content: SizedBox(
            width: 360,
            height: 440,
            child: _PdfOutlineList(
              nodes: _outline,
              onSelect: (PdfOutlineNode node) =>
                  Navigator.of(dialogContext).pop(node),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(copy.localized('关闭', 'Close')),
            ),
          ],
        ),
      );
    } else {
      selected = await showModalBottomSheet<PdfOutlineNode>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (BuildContext sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    copy.localized('目录', 'Outline'),
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                Expanded(
                  child: _PdfOutlineList(
                    nodes: _outline,
                    onSelect: (PdfOutlineNode node) =>
                        Navigator.of(sheetContext).pop(node),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (selected?.dest != null && mounted && _pdfController.isReady) {
      unawaited(_pdfController.goToDest(selected!.dest));
    }
  }

  Future<({Uint8List? bytes, String? localPath, Uri? remoteUri})>
  _resolveExportSource() async {
    final PdfDocumentBodyState? body = _bodyKey.currentState;
    Uint8List? bytes = body?.resolvedBytes;
    final String? localPath = body?.resolvedLocalPath;
    final Uri? remoteUri = body?.resolvedRemoteUri;
    if (bytes == null && localPath == null && remoteUri != null && kIsWeb) {
      return (bytes: null, localPath: null, remoteUri: remoteUri);
    }
    if (bytes == null && localPath == null) {
      final List<int>? loaded = await ref
          .read(documentResolverProvider)
          .loadDocumentBytes(widget.remotePath);
      if (loaded != null && loaded.isNotEmpty) {
        bytes = loaded is Uint8List ? loaded : Uint8List.fromList(loaded);
      }
    }
    return (bytes: bytes, localPath: localPath, remoteUri: remoteUri);
  }

  Future<void> _handleOpenExternal(AppCopy copy) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final source = await _resolveExportSource();
      final bool opened = await openPdfExternally(
        title: widget.title,
        bytes: source.bytes,
        localPath: source.localPath,
        remoteUri: source.remoteUri,
      );
      if (!opened && mounted) {
        showAppFailureNotice(
          context,
          copy.localized('无法使用外部应用打开该文档', 'Could not open document externally'),
        );
      }
    } catch (_) {
      if (mounted) {
        showAppFailureNotice(
          context,
          copy.localized('无法使用外部应用打开该文档', 'Could not open document externally'),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _handleDownload(AppCopy copy) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final source = await _resolveExportSource();
      Uint8List? bytes = source.bytes;
      if (kIsWeb && bytes == null) {
        final List<int>? loaded = await ref
            .read(documentResolverProvider)
            .loadDocumentBytes(widget.remotePath);
        if (loaded != null && loaded.isNotEmpty) {
          bytes = loaded is Uint8List ? loaded : Uint8List.fromList(loaded);
        }
      }
      final bool saved = await savePdfDocument(
        title: widget.title,
        dialogTitle: copy.localized('保存 PDF', 'Save PDF'),
        bytes: bytes,
        localPath: source.localPath,
      );
      if (saved && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(copy.localized('已保存 PDF', 'PDF saved'))),
          );
      }
    } catch (_) {
      if (mounted) {
        showAppFailureNotice(
          context,
          copy.localized('保存 PDF 失败', 'Failed to save PDF'),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _buildSearchBar(AppPalette palette, AppCopy copy) {
    final String query = _searchController.text.trim();
    final String counter;
    if (query.isEmpty) {
      counter = '';
    } else if (_matchCount == 0 && _isSearching) {
      counter = '…';
    } else if (_matchCount == 0) {
      counter = '0/0';
    } else {
      final int current = (_currentMatchIndex ?? 0) + 1;
      counter = '$current/$_matchCount';
    }
    return Container(
      key: const ValueKey('pdf-search-bar'),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(
          bottom: BorderSide(color: palette.outline.withValues(alpha: 0.45)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.search_rounded, size: 18, color: palette.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('pdf-search-input'),
              controller: _searchController,
              focusNode: _searchFocusNode,
              textInputAction: TextInputAction.search,
              style: TextStyle(fontSize: 13.5, color: palette.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: copy.localized('在文档中查找', 'Find in document'),
                hintStyle: TextStyle(
                  fontSize: 13.5,
                  color: palette.textSecondary,
                ),
              ),
              onChanged: (String value) {
                _bodyKey.currentState?.startSearch(value);
              },
              onSubmitted: (String value) {
                if (value.trim().isEmpty) return;
                if (HardwareKeyboard.instance.isShiftPressed) {
                  _bodyKey.currentState?.goToPrevMatch();
                } else {
                  _bodyKey.currentState?.goToNextMatch();
                }
              },
            ),
          ),
          if (counter.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                counter,
                style: TextStyle(
                  fontSize: 12,
                  color: palette.textSecondary,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          IconButton(
            tooltip: copy.localized('上一个匹配', 'Previous match'),
            icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
            onPressed: _matchCount > 0
                ? () => _bodyKey.currentState?.goToPrevMatch()
                : null,
          ),
          IconButton(
            tooltip: copy.localized('下一个匹配', 'Next match'),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
            onPressed: _matchCount > 0
                ? () => _bodyKey.currentState?.goToNextMatch()
                : null,
          ),
          IconButton(
            tooltip: copy.localized('关闭查找', 'Close search'),
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: _closeSearch,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    final AppPalette palette = AppPalette.of(context);
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _openSearch,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _openSearch,
        if (_searchOpen)
          const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: <Widget>[
            IconButton(
              tooltip: copy.localized('查找', 'Find'),
              icon: const Icon(Icons.search_rounded),
              onPressed: _searchOpen ? _closeSearch : _openSearch,
            ),
            IconButton(
              tooltip: copy.localized('缩小', 'Zoom out'),
              icon: const Icon(Icons.remove_rounded),
              onPressed: () {
                if (_pdfController.isReady) {
                  unawaited(_pdfController.zoomDown());
                }
              },
            ),
            IconButton(
              tooltip: copy.localized('放大', 'Zoom in'),
              icon: const Icon(Icons.add_rounded),
              onPressed: () {
                if (_pdfController.isReady) {
                  unawaited(_pdfController.zoomUp());
                }
              },
            ),
            IconButton(
              tooltip: copy.localized('适应宽度', 'Fit width'),
              icon: const Icon(Icons.fit_screen_rounded),
              onPressed: _fitWidth,
            ),
            PopupMenuButton<_PdfMenuAction>(
              key: const ValueKey('pdf-more-menu'),
              tooltip: copy.localized('更多操作', 'More actions'),
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (_PdfMenuAction action) {
                switch (action) {
                  case _PdfMenuAction.outline:
                    unawaited(_showOutline(copy));
                  case _PdfMenuAction.rotate:
                    unawaited(_rotateClockwise());
                  case _PdfMenuAction.openExternal:
                    unawaited(_handleOpenExternal(copy));
                  case _PdfMenuAction.download:
                    unawaited(_handleDownload(copy));
                }
              },
              itemBuilder: (BuildContext _) => <PopupMenuEntry<_PdfMenuAction>>[
                if (_outline.isNotEmpty)
                  PopupMenuItem<_PdfMenuAction>(
                    value: _PdfMenuAction.outline,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.toc_rounded, size: 20),
                      title: Text(copy.localized('目录', 'Outline')),
                    ),
                  ),
                PopupMenuItem<_PdfMenuAction>(
                  value: _PdfMenuAction.rotate,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.rotate_right_rounded, size: 20),
                    title: Text(copy.localized('向右旋转 90°', 'Rotate clockwise')),
                  ),
                ),
                PopupMenuItem<_PdfMenuAction>(
                  value: _PdfMenuAction.openExternal,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.open_in_new_rounded, size: 20),
                    title: Text(copy.localized('用外部应用打开', 'Open externally')),
                  ),
                ),
                PopupMenuItem<_PdfMenuAction>(
                  value: _PdfMenuAction.download,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.download_rounded, size: 20),
                    title: Text(copy.localized('保存 / 下载', 'Save / download')),
                  ),
                ),
              ],
            ),
            if (widget.onCollapse case final VoidCallback onCollapse)
              IconButton(
                tooltip: copy.localized('退出全屏', 'Exit full screen'),
                icon: const Icon(Icons.close_fullscreen_rounded),
                onPressed: onCollapse,
              ),
          ],
        ),
        backgroundColor: palette.pageBackground,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (_searchOpen) _buildSearchBar(palette, copy),
            Expanded(
              child: PdfDocumentBody(
                key: _bodyKey,
                remotePath: widget.remotePath,
                title: widget.title,
                initialPage: widget.initialPage,
                verifiedBytes: widget.verifiedBytes,
                target: widget.target,
                controller: _pdfController,
                onBack: () => Navigator.of(context).maybePop(),
                onOutlineLoaded: (List<PdfOutlineNode> nodes) {
                  if (!mounted) return;
                  setState(() => _outline = nodes);
                },
                onSearchChanged: (int count, int? current, bool searching) {
                  if (!mounted) return;
                  setState(() {
                    _matchCount = count;
                    _currentMatchIndex = current;
                    _isSearching = searching;
                  });
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PdfOutlineList extends StatelessWidget {
  const _PdfOutlineList({required this.nodes, required this.onSelect});

  final List<PdfOutlineNode> nodes;
  final ValueChanged<PdfOutlineNode> onSelect;

  List<({PdfOutlineNode node, int depth})> _flatten(
    List<PdfOutlineNode> items,
    int depth,
  ) {
    final List<({PdfOutlineNode node, int depth})> out =
        <({PdfOutlineNode node, int depth})>[];
    for (final PdfOutlineNode item in items) {
      out.add((node: item, depth: depth));
      if (item.children.isNotEmpty) {
        out.addAll(_flatten(item.children, depth + 1));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final List<({PdfOutlineNode node, int depth})> flat = _flatten(nodes, 0);
    return ListView.builder(
      itemCount: flat.length,
      itemBuilder: (BuildContext _, int index) {
        final entry = flat[index];
        final int? page = entry.node.dest?.pageNumber;
        return ListTile(
          dense: true,
          contentPadding: EdgeInsetsDirectional.fromSTEB(
            16 + math.min(entry.depth, 4) * 16,
            0,
            16,
            0,
          ),
          title: Text(
            entry.node.title.trim().isEmpty ? '—' : entry.node.title.trim(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: page == null
              ? null
              : Text(
                  '$page',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppPalette.of(context).textSecondary,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
          enabled: entry.node.dest != null,
          onTap: entry.node.dest == null ? null : () => onSelect(entry.node),
        );
      },
    );
  }
}

class PdfDocumentBody extends ConsumerStatefulWidget {
  const PdfDocumentBody({
    super.key,
    required this.remotePath,
    required this.title,
    this.initialPage = 1,
    this.verifiedBytes,
    this.target,
    this.inline = false,
    this.controller,
    this.onBack,
    this.onOutlineLoaded,
    this.onSearchChanged,
    this.onTvPage,
  });

  final String remotePath;
  final String title;
  final int initialPage;
  final List<int>? verifiedBytes;
  final DocumentHighlightTarget? target;
  final bool inline;
  final PdfViewerController? controller;
  final ValueChanged<int>? onTvPage;
  final VoidCallback? onBack;
  final ValueChanged<List<PdfOutlineNode>>? onOutlineLoaded;
  final void Function(int matchCount, int? currentIndex, bool isSearching)?
  onSearchChanged;

  @override
  ConsumerState<PdfDocumentBody> createState() => PdfDocumentBodyState();
}

class PdfDocumentBodyState extends ConsumerState<PdfDocumentBody>
    with SingleTickerProviderStateMixin {
  static const PdfViewerSizeDelegateProviderLegacy _sizeDelegate =
      PdfViewerSizeDelegateProviderLegacy(
        minScale: 0.5,
        maxScale: 5.0,
        useAlternativeFitScaleAsMinScale: false,
      );

  late final PdfViewerController _ownedController = PdfViewerController();
  PdfViewerController get _pdfController =>
      widget.controller ?? _ownedController;

  late final AnimationController _pulseController;
  late final List<PdfViewerPagePaintCallback> _pagePaintCallbacks =
      <PdfViewerPagePaintCallback>[_paintSearchMatches];

  late Future<String?> _localPathFuture;
  late Future<List<int>?> _webBytesFuture;
  PdfTextSearcher? _textSearcher;
  String _pendingSearchQuery = '';
  int _currentPage = 1;
  int _totalPages = 0;
  int _viewerRevision = 0;
  int _anchorSearchToken = 0;
  bool _bannerDismissed = false;
  Uri? _webUri;
  Uint8List? _resolvedBytes;
  String? _resolvedLocalPath;
  PdfDocumentRef? _documentRef;
  Map<int, List<PdfRect>> _anchorFallbackRects = const <int, List<PdfRect>>{};

  int get currentPage => _currentPage;
  Uint8List? get resolvedBytes => _resolvedBytes;
  String? get resolvedLocalPath => _resolvedLocalPath;
  Uri? get resolvedRemoteUri => _webUri;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2100),
    );
    _loadDocument();
  }

  @override
  void didUpdateWidget(covariant PdfDocumentBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool sameContentAddressed =
        oldWidget.remotePath == widget.remotePath &&
        oldWidget.remotePath.startsWith('publication/') &&
        oldWidget.verifiedBytes != null &&
        widget.verifiedBytes != null;
    final bool sourceChanged =
        !sameContentAddressed &&
        (oldWidget.remotePath != widget.remotePath ||
            !identical(oldWidget.verifiedBytes, widget.verifiedBytes));
    if (sourceChanged) {
      _viewerRevision++;
      _bannerDismissed = false;
      _disposeTextSearcher();
      _loadDocument();
      return;
    }
    if (oldWidget.initialPage != widget.initialPage ||
        oldWidget.target != widget.target) {
      _anchorSearchToken++;
      setState(() {
        _bannerDismissed = false;
        _anchorFallbackRects = const <int, List<PdfRect>>{};
      });
      _jumpToTarget();
    }
  }

  @override
  void dispose() {
    _anchorSearchToken++;
    _disposeTextSearcher();
    _pulseController.dispose();
    super.dispose();
  }

  void _disposeTextSearcher() {
    final PdfTextSearcher? searcher = _textSearcher;
    _textSearcher = null;
    searcher?.removeListener(_handleSearchUpdate);
    searcher?.dispose();
  }

  void _initTextSearcher(PdfViewerController controller) {
    _disposeTextSearcher();
    if (!controller.isReady) return;
    try {
      final PdfTextSearcher searcher = PdfTextSearcher(controller);
      searcher.addListener(_handleSearchUpdate);
      _textSearcher = searcher;
      if (_pendingSearchQuery.trim().isNotEmpty) {
        searcher.startTextSearch(_pendingSearchQuery.trim());
      }
    } catch (_) {
      // Fake PdfDocument instances in widget tests may not implement events.
    }
  }

  void _handleSearchUpdate() {
    final PdfTextSearcher? searcher = _textSearcher;
    if (searcher == null || !mounted) return;
    widget.onSearchChanged?.call(
      searcher.matches.length,
      searcher.currentIndex,
      searcher.isSearching,
    );
  }

  void _paintSearchMatches(Canvas canvas, Rect pageRect, PdfPage page) {
    _textSearcher?.pageTextMatchPaintCallback(canvas, pageRect, page);
  }

  void startSearch(String query) {
    _pendingSearchQuery = query;
    final PdfTextSearcher? searcher = _textSearcher;
    if (searcher == null) return;
    final String trimmed = query.trim();
    if (trimmed.isEmpty) {
      searcher.resetTextSearch();
      widget.onSearchChanged?.call(0, null, false);
      return;
    }
    searcher.startTextSearch(trimmed);
  }

  void clearSearch() {
    _pendingSearchQuery = '';
    _textSearcher?.resetTextSearch();
    widget.onSearchChanged?.call(0, null, false);
  }

  void goToNextMatch() {
    final PdfTextSearcher? searcher = _textSearcher;
    if (searcher == null || searcher.matches.isEmpty) return;
    final int next = searcher.currentIndex == null
        ? 0
        : (searcher.currentIndex! + 1) % searcher.matches.length;
    unawaited(searcher.goToMatchOfIndex(next));
  }

  void goToPrevMatch() {
    final PdfTextSearcher? searcher = _textSearcher;
    if (searcher == null || searcher.matches.isEmpty) return;
    final int len = searcher.matches.length;
    final int prev = searcher.currentIndex == null
        ? len - 1
        : (searcher.currentIndex! - 1 + len) % len;
    unawaited(searcher.goToMatchOfIndex(prev));
  }

  int get _initialPage {
    final int page = widget.target?.page ?? widget.initialPage;
    return page < 1 ? 1 : page;
  }

  int get _clampedTargetPage =>
      _totalPages > 0 ? _initialPage.clamp(1, _totalPages) : _initialPage;

  bool get _hasOutOfRangeBanner =>
      widget.target != null &&
      !_bannerDismissed &&
      _totalPages > 0 &&
      _initialPage > _totalPages;

  void _triggerPulse() {
    if (!mounted || widget.target == null) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulseController.value = 1.0;
      return;
    }
    _pulseController.forward(from: 0.0);
  }

  static PdfRect _normalizedToPdfRect(PdfHighlightRect rect, PdfPage page) {
    final bool swap = (page.rotation.index & 1) == 1;
    final double rawW = swap ? page.height : page.width;
    final double rawH = swap ? page.width : page.height;
    return PdfRect(
      rect.x0 * rawW,
      rawH * (1.0 - rect.y0),
      rect.x1 * rawW,
      rawH * (1.0 - rect.y1),
    );
  }

  void _jumpToTarget({PdfDocument? document}) {
    final int page = _clampedTargetPage;
    final DocumentHighlightTarget? target = widget.target;
    final PdfDocument? doc =
        document ?? (_pdfController.isReady ? _pdfController.document : null);
    if (_pdfController.isReady && doc != null && target != null) {
      final List<PdfHighlightRect> pageRects = target.rects
          .where((PdfHighlightRect r) => r.page == page)
          .toList(growable: false);
      final List<PdfHighlightRect> activeRects = pageRects.isNotEmpty
          ? pageRects
          : target.rects;
      if (activeRects.isNotEmpty) {
        final int rectPage = activeRects.first.page.clamp(1, doc.pages.length);
        final PdfPage pdfPage = doc.pages[rectPage - 1];
        try {
          final List<PdfRect> converted = activeRects
              .where((PdfHighlightRect r) => r.page == rectPage)
              .map((PdfHighlightRect r) => _normalizedToPdfRect(r, pdfPage))
              .toList(growable: false);
          if (converted.isNotEmpty) {
            final PdfRect bounds = converted.boundingRect();
            unawaited(
              _pdfController.goToRectInsidePage(
                pageNumber: rectPage,
                rect: bounds,
                anchor: PdfPageAnchor.center,
              ),
            );
            _triggerPulse();
            return;
          }
        } catch (_) {
          // Fall back to page-level jump if page geometry is unavailable.
        }
      }
      unawaited(_pdfController.goToPage(pageNumber: page));
      final String anchor = target.anchorText?.trim() ?? '';
      if (target.rects.isEmpty && anchor.isNotEmpty) {
        unawaited(_locateAnchorText(doc, pageNumber: page, anchor: anchor));
      }
    } else if (_pdfController.isReady) {
      unawaited(_pdfController.goToPage(pageNumber: page));
    }
    _triggerPulse();
  }

  Future<void> _locateAnchorText(
    PdfDocument document, {
    required int pageNumber,
    required String anchor,
  }) async {
    if (pageNumber < 1 || pageNumber > document.pages.length) return;
    final int token = ++_anchorSearchToken;
    try {
      final PdfPage page = await document.pages[pageNumber - 1].ensureLoaded();
      if (!mounted || token != _anchorSearchToken) return;
      final PdfPageText pageText = await page.loadStructuredText();
      if (!mounted || token != _anchorSearchToken) return;
      final String normalized = anchor.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (normalized.isEmpty) return;
      final List<PdfPageTextRange> matches = <PdfPageTextRange>[];
      final RegExp pattern = RegExp(
        normalized.split(' ').map(RegExp.escape).join(r'\s+'),
        caseSensitive: false,
      );
      await for (final PdfPageTextRange match in pageText.allMatches(
        pattern,
        caseInsensitive: true,
      )) {
        if (!mounted || token != _anchorSearchToken) return;
        matches.add(match);
        if (matches.length >= 6) break;
      }
      if (matches.isEmpty || !mounted || token != _anchorSearchToken) return;
      final List<PdfRect> rects = matches
          .map((PdfPageTextRange m) => m.bounds)
          .where((PdfRect r) => r.isNotEmpty)
          .toList(growable: false);
      if (rects.isEmpty) return;
      setState(() {
        _anchorFallbackRects = <int, List<PdfRect>>{pageNumber: rects};
      });
      if (_pdfController.isReady) {
        unawaited(
          _pdfController.goToRectInsidePage(
            pageNumber: pageNumber,
            rect: rects.first,
            anchor: PdfPageAnchor.center,
          ),
        );
      }
      _triggerPulse();
    } catch (_) {
      // Scanned pages or fake documents in tests may not expose text layers.
    }
  }

  Future<void> _loadOutline(PdfDocument document, int revision) async {
    if (widget.onOutlineLoaded == null) return;
    try {
      final List<PdfOutlineNode> nodes = await document.loadOutline();
      if (!mounted || revision != _viewerRevision) return;
      widget.onOutlineLoaded?.call(nodes);
    } catch (_) {
      if (!mounted || revision != _viewerRevision) return;
      widget.onOutlineLoaded?.call(const <PdfOutlineNode>[]);
    }
  }

  Future<void> _handlePdfLinkTap(PdfLink link) async {
    if (link.dest != null && _pdfController.isReady) {
      await _pdfController.goToDest(link.dest);
      return;
    }
    final Uri? uri = AssistantCitationLink.parse(link.url?.toString());
    if (uri == null) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // External browser handler may be unavailable.
    }
    if (!mounted) return;
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(copy.localized('无法打开链接', 'Could not open link')),
          action: SnackBarAction(
            label: copy.localized('复制链接', 'Copy link'),
            onPressed: () => unawaited(
              Clipboard.setData(ClipboardData(text: uri.toString())),
            ),
          ),
        ),
      );
  }

  Uint8List _asUint8List(List<int> bytes) =>
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

  void _loadDocument() {
    _documentRef = null;
    _webUri = null;
    _resolvedBytes = null;
    _resolvedLocalPath = null;
    _anchorSearchToken++;
    _anchorFallbackRects = const <int, List<PdfRect>>{};
    _currentPage = _initialPage;
    _totalPages = 0;
    final List<int>? verified = widget.verifiedBytes;
    if (verified != null) {
      // Convert once and keep the reference stable across page-change rebuilds.
      final Uint8List data = _asUint8List(verified);
      _resolvedBytes = data;
      _documentRef = PdfDocumentRefData(
        data,
        sourceName: widget.remotePath,
        useProgressiveLoading: true,
      );
      _webBytesFuture = Future<List<int>?>.value(data);
    } else if (kIsWeb) {
      _webUri = ref
          .read(documentResolverProvider)
          .documentUri(widget.remotePath);
      if (_webUri != null) {
        _documentRef = PdfDocumentRefUri(
          _webUri!,
          preferRangeAccess: true,
          withCredentials: true,
          timeout: const Duration(seconds: 20),
        );
      } else {
        _webBytesFuture = ref
            .read(documentResolverProvider)
            .loadDocumentBytes(widget.remotePath);
      }
    } else {
      _localPathFuture = ref
          .read(documentResolverProvider)
          .cacheDocument(widget.remotePath);
    }
  }

  void _retryLoad() {
    if (!mounted) return;
    _disposeTextSearcher();
    setState(() {
      _loadDocument();
      _viewerRevision += 1;
    });
  }

  bool get _isConstrainedPlatform =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> _promptJumpToPage(AppCopy copy) async {
    if (_totalPages <= 1 || !_pdfController.isReady) return;
    final TextEditingController input = TextEditingController(
      text: '$_currentPage',
    );
    final int? chosen = await showDialog<int>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(copy.localized('跳转到指定页', 'Jump to page')),
          content: TextField(
            controller: input,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            decoration: InputDecoration(
              hintText: '1–$_totalPages',
              suffixText: '/ $_totalPages',
            ),
            onSubmitted: (String value) {
              final int? parsed = int.tryParse(value.trim());
              Navigator.of(dialogContext).pop(parsed);
            },
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(copy.localized('取消', 'Cancel')),
            ),
            TextButton(
              onPressed: () {
                final int? parsed = int.tryParse(input.text.trim());
                Navigator.of(dialogContext).pop(parsed);
              },
              child: Text(copy.localized('前往', 'Go')),
            ),
          ],
        );
      },
    );
    input.dispose();
    if (chosen == null || !mounted || !_pdfController.isReady) return;
    final int clamped = chosen.clamp(1, _totalPages);
    unawaited(_pdfController.goToPage(pageNumber: clamped));
  }

  Widget _buildOutOfRangeBanner(AppPalette palette, AppCopy copy) {
    final int targetPage = _clampedTargetPage;
    return Container(
      key: const ValueKey('pdf-locator-banner'),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: palette.warning.withValues(alpha: 0.14),
        border: Border(
          bottom: BorderSide(color: palette.warning.withValues(alpha: 0.40)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.info_outline_rounded, size: 15, color: palette.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              copy.localized(
                '引用页码（第 $_initialPage 页）超出总页数（$_totalPages 页），已定位到第 $targetPage 页',
                'Cited page $_initialPage exceeds $_totalPages pages; showing page $targetPage',
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: palette.textPrimary),
            ),
          ),
          IconButton(
            tooltip: copy.localized('关闭提示', 'Dismiss'),
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: palette.textSecondary,
            ),
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            padding: EdgeInsets.zero,
            onPressed: () => setState(() => _bannerDismissed = true),
          ),
        ],
      ),
    );
  }

  Widget _buildPulseBox(
    AppPalette palette, {
    required bool isRegion,
    Key? key,
  }) {
    return IgnorePointer(
      child: AnimatedBuilder(
        key: key,
        animation: _pulseController,
        builder: (BuildContext _, Widget? _) {
          final double t = _pulseController.value;
          // 3 smooth breathing pulses, resting at a subtle visible border.
          final double wave = t >= 1.0
              ? 0.0
              : (1 - math.cos(t * math.pi * 6)) / 2;
          final double borderAlpha = (isRegion ? 0.55 : 0.35) + wave * 0.40;
          final double borderWidth = isRegion
              ? (1.5 + wave * 1.5)
              : (2.0 + wave * 2.5);
          final double fillAlpha = (isRegion ? 0.12 : 0.0) + wave * 0.12;
          return DecoratedBox(
            decoration: BoxDecoration(
              color: palette.warning.withValues(alpha: fillAlpha),
              borderRadius: isRegion ? BorderRadius.circular(4) : null,
              border: Border.all(
                color: palette.warning.withValues(alpha: borderAlpha),
                width: borderWidth,
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    final AppPalette palette = AppPalette.of(context);
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;

    final Widget viewerContent;
    if (_documentRef != null || _webUri != null) {
      viewerContent = _buildViewer(palette, copy);
    } else if (kIsWeb || widget.verifiedBytes != null) {
      viewerContent = FutureBuilder<List<int>?>(
        future: _webBytesFuture,
        builder: (BuildContext context, AsyncSnapshot<List<int>?> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final List<int>? bytes = snapshot.data;
          if (snapshot.hasError || bytes == null || bytes.isEmpty) {
            return _failureView(copy);
          }
          return _buildViewer(palette, copy, bytes: bytes);
        },
      );
    } else {
      viewerContent = FutureBuilder<String?>(
        future: _localPathFuture,
        builder: (BuildContext context, AsyncSnapshot<String?> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final String? path = snapshot.data;
          if (snapshot.hasError || path == null || path.isEmpty) {
            return _failureView(copy);
          }
          return _buildViewer(palette, copy, path: path);
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_hasOutOfRangeBanner) _buildOutOfRangeBanner(palette, copy),
        Expanded(child: viewerContent),
      ],
    );
  }

  Widget _failureView(AppCopy copy) => DocumentFailureView(
    copy: copy,
    title: widget.title,
    kind: DocumentFailureKind.load,
    onRetry: _retryLoad,
    onBack: widget.onBack ?? () => Navigator.of(context).maybePop(),
  );

  Widget _buildViewer(
    AppPalette palette,
    AppCopy copy, {
    List<int>? bytes,
    String? path,
  }) {
    // PdfViewer starts loading asynchronously. Keep the reference identical
    // across parent rebuilds until this document is replaced or retried.
    if (_documentRef == null) {
      if (bytes != null) {
        final Uint8List data = _asUint8List(bytes);
        _resolvedBytes = data;
        _documentRef = PdfDocumentRefData(
          data,
          sourceName: widget.remotePath,
          useProgressiveLoading: true,
        );
      } else {
        _resolvedLocalPath = path;
        _documentRef = PdfDocumentRefFile(path!, useProgressiveLoading: true);
      }
    }
    return DecoratedBox(
      decoration: BoxDecoration(color: palette.pageBackground),
      child: PdfViewer(
        _documentRef!,
        key: ValueKey<int>(_viewerRevision),
        controller: _pdfController,
        initialPageNumber: _initialPage,
        params: _viewerParams(palette, copy),
      ),
    );
  }

  PdfViewerParams _viewerParams(AppPalette palette, AppCopy copy) {
    final bool constrained = _isConstrainedPlatform;
    return PdfViewerParams(
      backgroundColor: palette.pageBackground,
      margin: widget.inline ? 6 : 10,
      sizeDelegateProvider: _sizeDelegate,
      limitRenderingCache: constrained,
      maxImageBytesCachedOnMemory: (constrained ? 96 : 320) * 1024 * 1024,
      verticalCacheExtent: constrained ? 1.5 : 3.0,
      horizontalCacheExtent: constrained ? 1.0 : 1.5,
      scrollPhysics: const _FastPdfScrollPhysics(),
      pagePaintCallbacks: _pagePaintCallbacks,
      linkHandlerParams: PdfLinkHandlerParams(
        onLinkTap: (PdfLink link) => unawaited(_handlePdfLinkTap(link)),
      ),
      keyHandlerParams: PdfViewerKeyHandlerParams(autofocus: !widget.inline),
      loadingBannerBuilder: (context, bytesDownloaded, totalBytes) {
        if (totalBytes != null && totalBytes > 0) {
          final double progress = (bytesDownloaded / totalBytes).clamp(
            0.0,
            1.0,
          );
          final int pct = (progress * 100).round();
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                CircularProgressIndicator(value: progress),
                const SizedBox(height: 8),
                Text(
                  '$pct%',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          );
        }
        return const Center(child: CircularProgressIndicator());
      },
      onViewerReady: (document, controller) {
        if (!mounted) return;
        final int revision = _viewerRevision;
        setState(() {
          _totalPages = document.pages.length;
          _currentPage = controller.isReady
              ? (controller.pageNumber ?? 1)
              : _clampedTargetPage;
        });
        _initTextSearcher(controller);
        unawaited(_loadOutline(document, revision));
        if (_totalPages > 0 &&
            _initialPage > _totalPages &&
            controller.isReady) {
          unawaited(controller.goToPage(pageNumber: _totalPages));
          _triggerPulse();
        } else {
          _jumpToTarget(document: document);
        }
      },
      onPageChanged: (pageNumber) {
        if (!mounted || pageNumber == null) return;
        setState(() => _currentPage = pageNumber);
        widget.onTvPage?.call(pageNumber);
      },
      errorBannerBuilder: (context, error, stackTrace, documentRef) {
        return DocumentFailureView(
          copy: copy,
          title: widget.title,
          kind: DocumentFailureKind.render,
          onRetry: _retryLoad,
          onBack: widget.onBack ?? () => Navigator.of(context).maybePop(),
        );
      },
      pageOverlaysBuilder: (context, pageRectInViewer, page) {
        final DocumentHighlightTarget? target = widget.target;
        if (target == null) return const <Widget>[];
        final List<PdfHighlightRect> explicit = target.rects
            .where((PdfHighlightRect r) => r.page == page.pageNumber)
            .toList(growable: false);
        final List<PdfRect> regionRects;
        if (explicit.isNotEmpty) {
          regionRects = explicit
              .map((PdfHighlightRect r) => _normalizedToPdfRect(r, page))
              .toList(growable: false);
        } else {
          regionRects =
              _anchorFallbackRects[page.pageNumber] ?? const <PdfRect>[];
        }
        if (regionRects.isNotEmpty) {
          return <Widget>[
            for (final (int i, PdfRect pdfRect) in regionRects.indexed)
              () {
                final Rect box = pdfRect.toRect(
                  page: page,
                  scaledPageSize: pageRectInViewer.size,
                );
                return Positioned(
                  left: box.left,
                  top: box.top,
                  width: math.max(box.width, 4),
                  height: math.max(box.height, 4),
                  child: _buildPulseBox(
                    palette,
                    isRegion: true,
                    key: ValueKey('pdf-highlight-rect-${page.pageNumber}-$i'),
                  ),
                );
              }(),
          ];
        }
        if (page.pageNumber != _clampedTargetPage) {
          return const <Widget>[];
        }
        return <Widget>[
          Positioned.fill(child: _buildPulseBox(palette, isRegion: false)),
        ];
      },
      viewerOverlayBuilder: (context, size, handleLinkTap) {
        final bool canJump = _totalPages > 1;
        final Widget pill = Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: palette.surfaceContainer.withValues(alpha: 0.94),
            border: Border.all(color: palette.outline.withValues(alpha: 0.6)),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            _totalPages > 0 ? '$_currentPage/$_totalPages' : '$_currentPage',
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        );
        return <Widget>[
          PdfViewerScrollThumb(
            controller: _pdfController,
            orientation: ScrollbarOrientation.right,
            thumbSize: const Size(14, 42),
            margin: 3,
            thumbBuilder:
                (
                  BuildContext _,
                  Size thumbSize,
                  int? pageNumber,
                  PdfViewerController _,
                ) => Container(
                  width: thumbSize.width,
                  height: thumbSize.height,
                  decoration: BoxDecoration(
                    color: palette.surfaceContainer.withValues(alpha: 0.88),
                    border: Border.all(
                      color: palette.outline.withValues(alpha: 0.65),
                    ),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
          ),
          Positioned(
            bottom: 12,
            left: 0,
            right: 0,
            child: SafeArea(
              top: false,
              child: Center(
                child: canJump
                    ? Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const ValueKey('pdf-page-pill'),
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => unawaited(_promptJumpToPage(copy)),
                          child: pill,
                        ),
                      )
                    : IgnorePointer(child: pill),
              ),
            ),
          ),
        ];
      },
    );
  }
}

class _FastPdfScrollPhysics extends FixedOverscrollPhysics {
  const _FastPdfScrollPhysics({
    super.parent,
    super.maxOverscroll = 220,
    this.velocityMultiplier = 1.35,
  });

  final double velocityMultiplier;

  @override
  _FastPdfScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _FastPdfScrollPhysics(
      parent: buildParent(ancestor),
      maxOverscroll: maxOverscroll,
      velocityMultiplier: velocityMultiplier,
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    return super.createBallisticSimulation(
      position,
      velocity * velocityMultiplier,
    );
  }
}
