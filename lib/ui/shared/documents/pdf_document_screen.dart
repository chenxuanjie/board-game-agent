import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/library/state/document_resolver_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import 'document_failure_view.dart';

class PdfDocumentScreen extends ConsumerStatefulWidget {
  const PdfDocumentScreen({
    super.key,
    required this.remotePath,
    required this.title,
    this.initialPage = 1,
    this.verifiedBytes,
  });

  final String remotePath;
  final String title;
  final int initialPage;
  final List<int>? verifiedBytes;

  @override
  ConsumerState<PdfDocumentScreen> createState() => _PdfDocumentScreenState();
}

class _PdfDocumentScreenState extends ConsumerState<PdfDocumentScreen> {
  final PdfViewerController _pdfController = PdfViewerController();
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
    if (oldWidget.remotePath != widget.remotePath) {
      _viewerRevision++;
      _loadDocument();
    }
  }

  int get _initialPage => widget.initialPage < 1 ? 1 : widget.initialPage;

  void _loadDocument() {
    _documentRef = null;
    _webUri = null;
    _currentPage = _initialPage;
    _totalPages = 0;
    if (widget.verifiedBytes != null) {
      _webBytesFuture = Future.value(widget.verifiedBytes);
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
    setState(() {
      _loadDocument();
      _viewerRevision += 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);

    final palette = AppPalette.of(context);
    final copy = ref.read(appSettingsProvider.notifier).copy;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      backgroundColor: palette.pageBackground,
      body: _webUri != null
          ? _buildViewer(palette, copy)
          : kIsWeb || widget.verifiedBytes != null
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
  }

  Widget _failureView(AppCopy copy) => DocumentFailureView(
    copy: copy,
    title: widget.title,
    kind: DocumentFailureKind.load,
    onRetry: _retryLoad,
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
    return PdfViewerParams(
      backgroundColor: palette.pageBackground,
      margin: 10,
      minScale: 1.0,
      maxScale: 5.0,
      limitRenderingCache: false,
      maxImageBytesCachedOnMemory: 320 * 1024 * 1024,
      verticalCacheExtent: 3.0,
      horizontalCacheExtent: 1.5,
      scrollPhysics: const _FastPdfScrollPhysics(),
      loadingBannerBuilder: (_, _, _) =>
          const Center(child: CircularProgressIndicator()),
      onViewerReady: (document, controller) {
        if (!mounted) return;
        setState(() {
          _totalPages = document.pages.length;
          _currentPage = controller.pageNumber ?? 1;
        });
      },
      onPageChanged: (pageNumber) {
        if (!mounted || pageNumber == null) return;
        setState(() => _currentPage = pageNumber);
      },
      errorBannerBuilder: (context, error, stackTrace, documentRef) {
        return DocumentFailureView(
          copy: copy,
          title: widget.title,
          kind: DocumentFailureKind.render,
          onRetry: _retryLoad,
          onBack: () => Navigator.of(context).maybePop(),
        );
      },
      viewerOverlayBuilder: (context, size, handleLinkTap) {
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
