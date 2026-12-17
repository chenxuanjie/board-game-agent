import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/library/state/document_resolver_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import 'document_failure_view.dart';
import 'document_highlight_target.dart';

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

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    final AppPalette palette = AppPalette.of(context);
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: <Widget>[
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
          if (widget.onCollapse case final VoidCallback onCollapse)
            IconButton(
              tooltip: copy.localized('退出全屏', 'Exit full screen'),
              icon: const Icon(Icons.close_fullscreen_rounded),
              onPressed: onCollapse,
            ),
        ],
      ),
      backgroundColor: palette.pageBackground,
      body: PdfDocumentBody(
        remotePath: widget.remotePath,
        title: widget.title,
        initialPage: widget.initialPage,
        verifiedBytes: widget.verifiedBytes,
        target: widget.target,
        controller: _pdfController,
        onBack: () => Navigator.of(context).maybePop(),
      ),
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
  });

  final String remotePath;
  final String title;
  final int initialPage;
  final List<int>? verifiedBytes;
  final DocumentHighlightTarget? target;
  final bool inline;
  final PdfViewerController? controller;
  final VoidCallback? onBack;

  @override
  ConsumerState<PdfDocumentBody> createState() => _PdfDocumentBodyState();
}

class _PdfDocumentBodyState extends ConsumerState<PdfDocumentBody>
    with SingleTickerProviderStateMixin {
  late final PdfViewerController _ownedController = PdfViewerController();
  PdfViewerController get _pdfController =>
      widget.controller ?? _ownedController;

  late final AnimationController _pulseController;

  late Future<String?> _localPathFuture;
  late Future<List<int>?> _webBytesFuture;
  int _currentPage = 1;
  int _totalPages = 0;
  int _viewerRevision = 0;
  bool _bannerDismissed = false;
  Uri? _webUri;
  PdfDocumentRef? _documentRef;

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
      _loadDocument();
      return;
    }
    if (oldWidget.initialPage != widget.initialPage ||
        oldWidget.target != widget.target) {
      setState(() => _bannerDismissed = false);
      _jumpToTarget();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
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

  void _jumpToTarget() {
    final int page = _clampedTargetPage;
    if (_pdfController.isReady) {
      unawaited(_pdfController.goToPage(pageNumber: page));
    }
    _triggerPulse();
  }

  Uint8List _asUint8List(List<int> bytes) =>
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

  void _loadDocument() {
    _documentRef = null;
    _webUri = null;
    _currentPage = _initialPage;
    _totalPages = 0;
    final List<int>? verified = widget.verifiedBytes;
    if (verified != null) {
      // Convert once and keep the reference stable across page-change rebuilds.
      final Uint8List data = _asUint8List(verified);
      _documentRef = PdfDocumentRefData(
        data,
        sourceName: widget.remotePath,
        useProgressiveLoading: false,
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
    _documentRef ??= bytes != null
        ? PdfDocumentRefData(
            _asUint8List(bytes),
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
    final bool constrained = _isConstrainedPlatform;
    return PdfViewerParams(
      backgroundColor: palette.pageBackground,
      margin: widget.inline ? 6 : 10,
      minScale: 1.0,
      maxScale: 5.0,
      limitRenderingCache: constrained,
      maxImageBytesCachedOnMemory: (constrained ? 96 : 320) * 1024 * 1024,
      verticalCacheExtent: constrained ? 1.5 : 3.0,
      horizontalCacheExtent: constrained ? 1.0 : 1.5,
      scrollPhysics: const _FastPdfScrollPhysics(),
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
        setState(() {
          _totalPages = document.pages.length;
          _currentPage = controller.isReady
              ? (controller.pageNumber ?? 1)
              : _clampedTargetPage;
        });
        if (_totalPages > 0 &&
            _initialPage > _totalPages &&
            controller.isReady) {
          unawaited(controller.goToPage(pageNumber: _totalPages));
        }
        _triggerPulse();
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
          onBack: widget.onBack ?? () => Navigator.of(context).maybePop(),
        );
      },
      pageOverlaysBuilder: (context, pageRectInViewer, page) {
        if (widget.target == null || page.pageNumber != _clampedTargetPage) {
          return const <Widget>[];
        }
        return <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (BuildContext _, Widget? _) {
                  final double t = _pulseController.value;
                  // 3 smooth breathing pulses, resting at a subtle visible border.
                  final double wave = t >= 1.0
                      ? 0.0
                      : (1 - math.cos(t * math.pi * 6)) / 2;
                  final double borderAlpha = 0.35 + wave * 0.55;
                  final double borderWidth = 2.0 + wave * 2.5;
                  final double fillAlpha = wave * 0.08;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.warning.withValues(alpha: fillAlpha),
                      border: Border.all(
                        color: palette.warning.withValues(alpha: borderAlpha),
                        width: borderWidth,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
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
