import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:pdfrx/pdfrx.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/library/models/resolved_document.dart';
import 'document_failure_view.dart';
import 'document_page_intent.dart';

class PdfDocumentScreen extends StatefulWidget {
  const PdfDocumentScreen({
    super.key,
    required this.controller,
    required this.remotePath,
    required this.title,
    this.remoteControl = false,
    this.initialPosition,
    this.onPositionChanged,
  });

  final AppController controller;
  final String remotePath;
  final String title;
  final bool remoteControl;
  final DocumentReadingPosition? initialPosition;
  final ValueChanged<DocumentReadingPosition>? onPositionChanged;

  @override
  State<PdfDocumentScreen> createState() => _PdfDocumentScreenState();
}

class _PdfDocumentScreenState extends State<PdfDocumentScreen> {
  final PdfViewerController _pdfController = PdfViewerController();
  final _pageButtonFocus = FocusNode(debugLabel: 'PDF page control');
  bool _paperFocused = false;
  late Future<String?> _localPathFuture;
  late Future<List<int>?> _webBytesFuture;
  int _currentPage = 1;
  int _totalPages = 0;
  int _viewerRevision = 0;
  Uri? _webUri;
  PdfDocumentRef? _documentRef;

  @override
  void initState() {
    super.initState();
    _loadDocument();
  }

  @override
  void didUpdateWidget(covariant PdfDocumentScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.remotePath != widget.remotePath) {
      _viewerRevision++;
      _loadDocument();
    }
  }

  @override
  void dispose() {
    _pageButtonFocus.dispose();
    super.dispose();
  }

  void _loadDocument() {
    _documentRef = null;
    _webUri = null;
    _currentPage = 1;
    _totalPages = 0;
    if (kIsWeb) {
      _webUri = widget.controller.documentUri(widget.remotePath);
      if (_webUri != null) {
        _documentRef = PdfDocumentRefUri(
          _webUri!,
          preferRangeAccess: true,
          withCredentials: true,
          timeout: const Duration(seconds: 20),
        );
      } else {
        _webBytesFuture = widget.controller.loadDocumentBytes(
          widget.remotePath,
        );
      }
    } else {
      _localPathFuture = widget.controller.cacheDocument(widget.remotePath);
    }
  }

  void _retryLoad() {
    if (!mounted) return;
    setState(() {
      _loadDocument();
      _viewerRevision += 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final copy = widget.controller.copy;
    final screen = Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      backgroundColor: palette.pageBackground,
      body: _webUri != null
          ? _buildViewer(palette, copy)
          : kIsWeb
          ? FutureBuilder<List<int>?>(
              future: _webBytesFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final bytes = snapshot.data;
                if (snapshot.hasError || bytes == null || bytes.isEmpty) {
                  return _failureView(copy);
                }
                return _buildViewer(
                  palette,
                  copy,
                  bytes: Uint8List.fromList(bytes),
                );
              },
            )
          : FutureBuilder<String?>(
              future: _localPathFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final path = snapshot.data;
                if (snapshot.hasError || path == null || path.isEmpty) {
                  return _failureView(copy);
                }
                return _buildViewer(palette, copy, path: path);
              },
            ),
    );
    if (!widget.remoteControl) return screen;
    return Actions(
      actions: {
        DocumentPageIntent: CallbackAction<DocumentPageIntent>(
          onInvoke: (intent) => _changePage(intent.direction),
        ),
      },
      child: screen,
    );
  }

  Widget _failureView(AppCopy copy) => DocumentFailureView(
    copy: copy,
    title: widget.title,
    kind: DocumentFailureKind.load,
    onRetry: _retryLoad,
    autofocus: widget.remoteControl,
    onBack: () => Navigator.of(context).maybePop(),
  );

  Widget _buildViewer(
    AppPalette palette,
    AppCopy copy, {
    Uint8List? bytes,
    String? path,
  }) {
    // PdfViewer starts loading asynchronously. Keep the reference identical
    // across parent rebuilds until this document is replaced or retried.
    _documentRef ??= bytes != null
        ? PdfDocumentRefData(
            bytes,
            sourceName: widget.remotePath,
            useProgressiveLoading: false,
          )
        : PdfDocumentRefFile(path!, useProgressiveLoading: false);
    final viewer = PdfViewer(
      _documentRef!,
      key: ValueKey<int>(_viewerRevision),
      controller: _pdfController,
      params: _viewerParams(palette, copy),
    );
    if (widget.remoteControl) return _remoteReader(viewer, palette, copy);
    return DecoratedBox(
      decoration: BoxDecoration(color: palette.pageBackground),
      child: viewer,
    );
  }

  Widget _remoteReader(Widget viewer, AppPalette palette, AppCopy copy) {
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(26, 4, 26, 18),
      child: Column(
        children: [
          if (_totalPages > 0)
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _remoteButton(
                  palette: palette,
                  label: copy.localized('上一页', 'Previous page'),
                  icon: Icons.chevron_left,
                  onPressed: () => _changePage(-1),
                ),
                Text(
                  '$_currentPage / $_totalPages',
                  semanticsLabel: copy.localized(
                    '第 $_currentPage 页，共 $_totalPages 页',
                    'Page $_currentPage of $_totalPages',
                  ),
                ),
                _remoteButton(
                  palette: palette,
                  label: copy.localized('下一页', 'Next page'),
                  icon: Icons.chevron_right,
                  focusNode: _pageButtonFocus,
                  onPressed: () => _changePage(1),
                ),
                _remoteButton(
                  palette: palette,
                  label: copy.localized('缩小', 'Zoom out'),
                  icon: Icons.zoom_out,
                  onPressed: () =>
                      _pdfController.zoomDown(duration: Duration.zero),
                ),
                _remoteButton(
                  palette: palette,
                  label: copy.localized('放大', 'Zoom in'),
                  icon: Icons.zoom_in,
                  onPressed: () =>
                      _pdfController.zoomUp(duration: Duration.zero),
                ),
              ],
            ),
          const SizedBox(height: 8),
          Expanded(
            key: const ValueKey('remote-pdf-viewport'),
            child: Focus(
              canRequestFocus: _totalPages > 0,
              descendantsAreFocusable: _totalPages == 0,
              onFocusChange: (focused) =>
                  setState(() => _paperFocused = focused),
              onKeyEvent: _onPaperKey,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: _paperFocused
                      ? Border.all(color: palette.focusRing, width: 2)
                      : null,
                ),
                child: viewer,
              ),
            ),
          ),
          if (_totalPages > 0)
            Text(
              _paperFocused
                  ? copy.localized(
                      '方向键移动 · 确认键回到工具栏',
                      'D-pad to pan · OK for controls',
                    )
                  : copy.localized(
                      '方向键向下进入阅读区',
                      'Press down to enter the reading area',
                    ),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
        ],
      ),
    );
  }

  Widget _remoteButton({
    required AppPalette palette,
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
    FocusNode? focusNode,
  }) => FilledButton.tonalIcon(
    focusNode: focusNode,
    autofocus: focusNode != null,
    style: ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 16)),
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: palette.focusRing, width: 2)
            : BorderSide.none,
      ),
    ),
    onPressed: onPressed,
    icon: Icon(icon),
    label: Text(label),
  );

  Future<void> _changePage(int offset) async {
    if (!_pdfController.isReady || _totalPages == 0) return;
    final next = (_currentPage + offset).clamp(1, _totalPages);
    if (next != _currentPage) {
      await _pdfController.goToPage(pageNumber: next, duration: Duration.zero);
    }
  }

  KeyEventResult _onPaperKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_pdfController.isReady) {
      return KeyEventResult.ignored;
    }
    final rect = _pdfController.visibleRect;
    final displacement = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => Offset(0, -rect.height * .3),
      LogicalKeyboardKey.arrowDown => Offset(0, rect.height * .3),
      LogicalKeyboardKey.arrowLeft => Offset(-rect.width * .3, 0),
      LogicalKeyboardKey.arrowRight => Offset(rect.width * .3, 0),
      _ => null,
    };
    if (displacement != null) {
      _pdfController.value = _pdfController.calcMatrixFor(
        rect.center + displacement,
      );
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
      _pageButtonFocus.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  PdfViewerParams _viewerParams(AppPalette palette, AppCopy copy) {
    return PdfViewerParams(
      backgroundColor: palette.pageBackground,
      margin: 10,
      minScale: 1.0,
      maxScale: 5.0,
      enableKeyboardNavigation: !widget.remoteControl,
      limitRenderingCache: widget.remoteControl,
      maxImageBytesCachedOnMemory:
          (widget.remoteControl ? 64 : 320) * 1024 * 1024,
      verticalCacheExtent: widget.remoteControl ? 1 : 3.0,
      horizontalCacheExtent: widget.remoteControl ? .5 : 1.5,
      scrollPhysics: const _FastPdfScrollPhysics(),
      loadingBannerBuilder: (_, _, _) =>
          const Center(child: CircularProgressIndicator()),
      calculateInitialPageNumber: (document, _) {
        final page = widget.initialPosition?.page;
        return page == null || document.pages.isEmpty
            ? null
            : page.clamp(1, document.pages.length);
      },
      onViewerReady: (document, controller) {
        if (!mounted) return;
        setState(() {
          _totalPages = document.pages.length;
          _currentPage = controller.pageNumber ?? 1;
        });
        _reportPage();
      },
      onPageChanged: (pageNumber) {
        if (!mounted || pageNumber == null) return;
        setState(() => _currentPage = pageNumber);
        _reportPage();
      },
      errorBannerBuilder: (context, error, stackTrace, documentRef) {
        return DocumentFailureView(
          copy: copy,
          title: widget.title,
          kind: DocumentFailureKind.render,
          onRetry: _retryLoad,
          autofocus: widget.remoteControl,
          onBack: () => Navigator.of(context).maybePop(),
        );
      },
      viewerOverlayBuilder: (context, size, handleLinkTap) {
        if (widget.remoteControl) return const [];
        return <Widget>[
          Positioned(
            bottom: 14,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceContainer.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _totalPages > 0
                        ? '$_currentPage/$_totalPages'
                        : '$_currentPage',
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ];
      },
    );
  }

  void _reportPage() {
    if (_totalPages > 0 && ModalRoute.isCurrentOf(context) != false) {
      widget.onPositionChanged?.call((page: _currentPage, offset: null));
    }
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
