import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode, launchUrl;

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/color_scheme_option.dart';
import '../../../features/library/models/structured_faq.dart';
import '../../../features/library/state/document_resolver_provider.dart';
import '../../../features/library/state/structured_faq_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import 'document_failure_view.dart';
import 'document_highlight_target.dart';
import 'faq_markdown_body.dart';

const Cubic _kEaseOutExpo = Cubic(0.16, 1.0, 0.3, 1.0);
const Cubic _kEaseSpringSoft = Cubic(0.22, 1.0, 0.36, 1.0);

/// Full-screen pure FAQ reader faithfully recreating the Warmwood editorial
/// capsule aesthetic, entrance choreography, magnetic orb, ambient lamps,
/// balanced centering, and dual-theme support.
class StructuredFaqScreen extends ConsumerWidget {
  const StructuredFaqScreen({
    super.key,
    required this.remotePath,
    required this.title,
    this.verifiedBytes,
    this.verifiedFaq,
    this.sha256,
    this.target,
    this.onCollapse,
  });

  final String remotePath;
  final String title;
  final List<int>? verifiedBytes;
  final StructuredFaqDocument? verifiedFaq;
  final String? sha256;
  final DocumentHighlightTarget? target;
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);
    ref.watch(appPaletteProvider);
    final _FaqVisualPalette visual = _FaqVisualPalette.of(context);
    return Scaffold(
      key: const ValueKey<String>('structured-faq-screen'),
      backgroundColor: visual.canvasBackground,
      body: SafeArea(
        child: StructuredFaqBody(
          remotePath: remotePath,
          title: title,
          verifiedBytes: verifiedBytes,
          verifiedFaq: verifiedFaq,
          sha256: sha256,
          target: target,
          inline: false,
          onBack: () => Navigator.of(context).maybePop(),
          onCollapse: onCollapse,
        ),
      ),
    );
  }
}

/// Reusable structured FAQ body used by both [StructuredFaqScreen] and desktop
/// assistant inline reference previews.
class StructuredFaqBody extends ConsumerStatefulWidget {
  const StructuredFaqBody({
    super.key,
    required this.remotePath,
    required this.title,
    this.verifiedBytes,
    this.verifiedFaq,
    this.sha256,
    this.target,
    this.inline = false,
    this.onBack,
    this.onCollapse,
  });

  final String remotePath;
  final String title;
  final List<int>? verifiedBytes;
  final StructuredFaqDocument? verifiedFaq;
  final String? sha256;
  final DocumentHighlightTarget? target;
  final bool inline;
  final VoidCallback? onBack;
  final VoidCallback? onCollapse;

  @override
  ConsumerState<StructuredFaqBody> createState() => _StructuredFaqBodyState();
}

class _StructuredFaqBodyState extends ConsumerState<StructuredFaqBody>
    with SingleTickerProviderStateMixin {
  static const double _wideBreakpoint = 860;
  static const double _estimatedCollapsedCardHeight = 96;

  final ScrollController _scrollController = ScrollController();
  final FocusNode _keyboardFocusNode = FocusNode(
    debugLabel: 'structured-faq-keyboard',
  );
  final Map<int, GlobalKey> _itemKeys = <int, GlobalKey>{};

  late final AnimationController _entranceController;

  StructuredFaqDocument? _document;
  bool _loading = true;
  DocumentFailureKind? _failureKind;
  int? _openIndex;
  int? _hoveredIndex;
  int _loadGeneration = 0;
  bool _anchorMissingNotice = false;
  bool _autoLocating = false;
  bool _didPlayEntrance = false;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    );
    unawaited(_load(forceReload: false));
  }

  @override
  void didUpdateWidget(covariant StructuredFaqBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool sourceChanged =
        oldWidget.remotePath != widget.remotePath ||
        oldWidget.sha256 != widget.sha256 ||
        !identical(oldWidget.verifiedBytes, widget.verifiedBytes) ||
        !identical(oldWidget.verifiedFaq, widget.verifiedFaq);
    if (sourceChanged) {
      _openIndex = null;
      _hoveredIndex = null;
      _anchorMissingNotice = false;
      _autoLocating = false;
      _didPlayEntrance = false;
      _itemKeys.clear();
      _entranceController.value = 0.0;
      unawaited(_load(forceReload: false));
    } else if (oldWidget.target != widget.target && _document != null) {
      _applyInitialTarget(_document!);
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _autoLocating = false;
    _entranceController.dispose();
    _scrollController.dispose();
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  GlobalKey _keyForIndex(int index) => _itemKeys.putIfAbsent(
    index,
    () => GlobalKey(debugLabel: 'faq-item-$index'),
  );

  Future<void> _load({required bool forceReload}) async {
    final int generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _failureKind = null;
      _anchorMissingNotice = false;
    });

    final List<int>? bytes = widget.verifiedBytes;
    if (bytes != null) {
      final StructuredFaqDocument? parsed =
          widget.verifiedFaq ?? StructuredFaqDocument.tryParseBytes(bytes);
      if (!mounted || generation != _loadGeneration) return;
      if (parsed == null) {
        setState(() {
          _loading = false;
          _document = null;
          _failureKind = bytes.isEmpty
              ? DocumentFailureKind.empty
              : DocumentFailureKind.render;
        });
        return;
      }
      _onDocumentReady(parsed);
      return;
    }

    try {
      final StructuredFaqRepository repo = ref.read(
        structuredFaqRepositoryProvider,
      );
      final StructuredFaqCacheKey key = (
        remotePath: widget.remotePath,
        sha256: widget.sha256,
      );
      final StructuredFaqDocument parsed = await repo.load(
        key,
        forceReload: forceReload,
      );
      if (!mounted || generation != _loadGeneration) return;
      _onDocumentReady(parsed);
    } on StructuredFaqLoadException catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _document = null;
        _failureKind = error.kind == StructuredFaqLoadError.empty
            ? DocumentFailureKind.empty
            : error.kind == StructuredFaqLoadError.invalidFormat
            ? DocumentFailureKind.render
            : DocumentFailureKind.load;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _document = null;
        _failureKind = DocumentFailureKind.load;
      });
    }
  }

  int? _publication;
  void _onDocumentReady(StructuredFaqDocument document) {
    setState(() {
      _publication = widget.verifiedBytes != null
          ? int.tryParse(
              RegExp(
                    r'^publication/(\d+)/',
                  ).firstMatch(widget.remotePath)?.group(1) ??
                  '',
            )
          : ref.read(documentResolverProvider).source.remote.catalog?.revision;
      _document = document;
      _loading = false;
      _failureKind = null;
      _openIndex = null;
    });
    _startEntranceOnce();
    _applyInitialTarget(document);
  }

  void _startEntranceOnce() {
    if (_didPlayEntrance) return;
    _didPlayEntrance = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context) || widget.inline) {
        _entranceController.value = 1.0;
      } else {
        unawaited(_entranceController.forward(from: 0.0));
      }
    });
  }

  void _applyInitialTarget(StructuredFaqDocument document) {
    final DocumentHighlightTarget? target = widget.target;
    if (target == null || !target.hasFaqAnchor) return;

    final StructuredFaqMatchResult match = document.findMatch(
      faqItemId: target.faqItemId,
      section: target.section,
      queryText: target.quote ?? target.anchorText,
    );
    switch (match.status) {
      case StructuredFaqMatchStatus.none:
      case StructuredFaqMatchStatus.ambiguous:
        return;
      case StructuredFaqMatchStatus.notFound:
        if (!mounted) return;
        setState(() => _anchorMissingNotice = true);
        return;
      case StructuredFaqMatchStatus.matched:
        final int targetIndex = match.index!;
        unawaited(_locateAndExpandItem(targetIndex, document.items.length));
    }
  }

  Future<void> _locateAndExpandItem(int targetIndex, int totalItems) async {
    _autoLocating = true;
    final int generation = _loadGeneration;

    await _nextFrame();
    if (!mounted || !_autoLocating || generation != _loadGeneration) return;

    if (_itemKeys[targetIndex]?.currentContext == null &&
        _scrollController.hasClients) {
      final double maxExtent = _scrollController.position.maxScrollExtent;
      final double estimated = (targetIndex * _estimatedCollapsedCardHeight)
          .clamp(0.0, maxExtent);
      _scrollController.jumpTo(estimated);
      await _nextFrame();
      if (!mounted || !_autoLocating || generation != _loadGeneration) return;

      if (_itemKeys[targetIndex]?.currentContext == null &&
          _scrollController.hasClients) {
        final double refinedMax = _scrollController.position.maxScrollExtent;
        final double ratio = totalItems <= 1
            ? 0.0
            : targetIndex / (totalItems - 1);
        _scrollController.jumpTo((ratio * refinedMax).clamp(0.0, refinedMax));
        await _nextFrame();
        if (!mounted || !_autoLocating || generation != _loadGeneration) return;
      }
    }

    if (_openIndex != targetIndex) {
      setState(() => _openIndex = targetIndex);
    }

    await _nextFrame();
    if (!mounted || !_autoLocating || generation != _loadGeneration) return;
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    await _ensureTargetVisible(targetIndex);

    if (!reduced) {
      await Future<void>.delayed(const Duration(milliseconds: 280));
      if (!mounted || !_autoLocating || generation != _loadGeneration) return;
      await _ensureTargetVisible(targetIndex);
    }
    _autoLocating = false;
  }

  Future<void> _ensureTargetVisible(int index) async {
    final BuildContext? itemContext = _itemKeys[index]?.currentContext;
    if (itemContext == null || !itemContext.mounted) return;
    await Scrollable.ensureVisible(
      itemContext,
      alignment: 0.18,
      duration: AppMotion.duration(context, const Duration(milliseconds: 240)),
      curve: _kEaseSpringSoft,
    );
  }

  Future<void> _nextFrame() {
    final Completer<void> completer = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  void _toggleIndex(int index) {
    _autoLocating = false;
    setState(() {
      _openIndex = _openIndex == index ? null : index;
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final StructuredFaqDocument? document = _document;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_openIndex != null) {
        setState(() => _openIndex = null);
        return KeyEventResult.handled;
      }
      if (!widget.inline && widget.onBack != null) {
        widget.onBack!();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (document == null || document.items.isEmpty) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      final int next = _openIndex == null
          ? 0
          : (_openIndex! + 1) % document.items.length;
      _toggleIndex(next);
      unawaited(_ensureTargetVisible(next));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final int prev = _openIndex == null
          ? document.items.length - 1
          : (_openIndex! - 1 + document.items.length) % document.items.length;
      _toggleIndex(prev);
      unawaited(_ensureTargetVisible(prev));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _openExternalUrl(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // System URL handler may be unavailable in restricted environments.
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

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(appPaletteProvider);
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final _FaqVisualPalette visual = _FaqVisualPalette.of(context);
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (reducedMotion && _entranceController.value < 1.0 && _document != null) {
      _entranceController.value = 1.0;
    }

    final double lampShift = _openIndex == null
        ? 0.0
        : ((_openIndex! - 2) * 34.0).clamp(-120.0, 180.0);

    return Focus(
      focusNode: _keyboardFocusNode,
      autofocus: !widget.inline,
      onKeyEvent: _handleKeyEvent,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          _FaqAmbientStage(
            visual: visual,
            entrance: _entranceController,
            lampShift: lampShift,
            reducedMotion: reducedMotion,
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_anchorMissingNotice)
                Padding(
                  padding: EdgeInsets.only(top: widget.inline ? 8 : 72),
                  child: _buildAnchorMissingBanner(copy, visual),
                ),
              Expanded(child: _buildBody(copy, visual, reducedMotion)),
            ],
          ),
          if (!widget.inline)
            Positioned(
              top: 18,
              left: 24,
              child: _FaqFloatingBackButton(
                copy: copy,
                visual: visual,
                reducedMotion: reducedMotion,
                onTap: widget.onBack,
              ),
            ),
          if (!widget.inline && widget.onCollapse != null)
            Positioned(
              top: 18,
              right: 24,
              child: IconButton(
                tooltip: copy.localized('退出全屏', 'Exit full screen'),
                onPressed: widget.onCollapse,
                icon: Icon(
                  Icons.close_fullscreen_rounded,
                  color: visual.inkBody,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAnchorMissingBanner(AppCopy copy, _FaqVisualPalette visual) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Container(
            key: const ValueKey<String>('structured-faq-anchor-missing'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: visual.orbIdleBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: visual.accentStart.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: visual.accentStart,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    copy.localized(
                      '该条目已不可用',
                      'The referenced FAQ item is no longer available.',
                    ),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: visual.inkPrimary,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: copy.localized('关闭提示', 'Dismiss'),
                  onPressed: () => setState(() => _anchorMissingNotice = false),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: visual.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    AppCopy copy,
    _FaqVisualPalette visual,
    bool reducedMotion,
  ) {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: visual.accentStart),
      );
    }
    if (_failureKind != null || _document == null) {
      return DocumentFailureView(
        copy: copy,
        title: widget.title,
        kind: _failureKind ?? DocumentFailureKind.load,
        onRetry: widget.verifiedBytes == null
            ? () => unawaited(_load(forceReload: true))
            : null,
        onBack: widget.onBack,
      );
    }
    final StructuredFaqDocument document = _document!;

    return NotificationListener<UserScrollNotification>(
      onNotification: (UserScrollNotification notification) {
        if (notification.direction != ScrollDirection.idle) {
          _autoLocating = false;
        }
        return false;
      },
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final bool wide =
              !widget.inline && constraints.maxWidth >= _wideBreakpoint;
          if (wide) {
            return _buildWideLayout(
              document: document,
              copy: copy,
              visual: visual,
              viewportSize: constraints.biggest,
              reducedMotion: reducedMotion,
            );
          }
          return _buildNarrowLayout(
            document: document,
            copy: copy,
            visual: visual,
            reducedMotion: reducedMotion,
          );
        },
      ),
    );
  }

  Widget _buildWideLayout({
    required StructuredFaqDocument document,
    required AppCopy copy,
    required _FaqVisualPalette visual,
    required Size viewportSize,
    required bool reducedMotion,
  }) {
    final bool xl = viewportSize.width >= 1200;
    // Vertically balance the asymmetric two-column stage near the optical
    // center when there are few items, and settle at ~15vh for longer lists
    // (matching faq (1).html's lg:pt-[15vh] and narrow-left / wide-right grid).
    final double baseTop = (viewportSize.height * 0.15).clamp(84.0, 150.0);
    final double estimatedBlockHeight = math.max(
      240.0,
      math.min(document.items.length, 6) * 70.0 + 140.0,
    );
    final double opticalTop = document.items.length <= 6
        ? ((viewportSize.height - estimatedBlockHeight) * 0.42).clamp(
            baseTop,
            math.max(baseTop, viewportSize.height * 0.28),
          )
        : baseTop;
    final double bottomPad = math.max(72.0, viewportSize.height * 0.15);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1360),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: xl ? 64 : 48),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: xl ? 310 : 260,
                child: Padding(
                  padding: EdgeInsets.only(top: opticalTop),
                  child: _FaqEditorialHeader(
                    document: document,
                    copy: copy,
                    visual: visual,
                    hasOpenItem: _openIndex != null,
                    compact: false,
                    xl: xl,
                    entrance: _entranceController,
                    reducedMotion: reducedMotion,
                  ),
                ),
              ),
              SizedBox(width: xl ? 64 : 48),
              Expanded(
                child: ListView.builder(
                  key: const ValueKey<String>('structured-faq-list-wide'),
                  controller: _scrollController,
                  padding: EdgeInsets.only(top: opticalTop, bottom: bottomPad),
                  itemCount: document.items.length,
                  itemBuilder: (BuildContext context, int index) {
                    return _buildCapsuleEntry(
                      document.items[index],
                      index: index,
                      copy: copy,
                      visual: visual,
                      wide: true,
                      reducedMotion: reducedMotion,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNarrowLayout({
    required StructuredFaqDocument document,
    required AppCopy copy,
    required _FaqVisualPalette visual,
    required bool reducedMotion,
  }) {
    final EdgeInsets padding = widget.inline
        ? const EdgeInsets.fromLTRB(16, 16, 16, 36)
        : const EdgeInsets.fromLTRB(22, 82, 22, 56);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView.builder(
          key: const ValueKey<String>('structured-faq-list-narrow'),
          controller: _scrollController,
          padding: padding,
          itemCount: document.items.length + 1,
          itemBuilder: (BuildContext context, int rawIndex) {
            if (rawIndex == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 28),
                child: _FaqEditorialHeader(
                  document: document,
                  copy: copy,
                  visual: visual,
                  hasOpenItem: _openIndex != null,
                  compact: true,
                  xl: false,
                  entrance: _entranceController,
                  reducedMotion: reducedMotion,
                ),
              );
            }
            final int index = rawIndex - 1;
            return _buildCapsuleEntry(
              document.items[index],
              index: index,
              copy: copy,
              visual: visual,
              wide: false,
              reducedMotion: reducedMotion,
            );
          },
        ),
      ),
    );
  }

  Widget _buildCapsuleEntry(
    StructuredFaqItem item, {
    required int index,
    required AppCopy copy,
    required _FaqVisualPalette visual,
    required bool wide,
    required bool reducedMotion,
  }) {
    final bool isOpen = _openIndex == index;
    final bool dimmed = _openIndex != null && !isOpen && _hoveredIndex != index;

    final Widget capsule = _FaqCapsuleCard(
      revision: _publication,
      key: _keyForIndex(index),
      cardKey: ValueKey<String>('structured-faq-item-${item.id}'),
      item: item,
      displayNumber: index + 1,
      isOpen: isOpen,
      dimmed: dimmed,
      wide: wide,
      copy: copy,
      visual: visual,
      reducedMotion: reducedMotion,
      onToggle: () => _toggleIndex(index),
      onHoverChanged: (bool hovered) {
        if (hovered) {
          if (_hoveredIndex != index) setState(() => _hoveredIndex = index);
        } else if (_hoveredIndex == index) {
          setState(() => _hoveredIndex = null);
        }
      },
      onOpenUrl: _openExternalUrl,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: wide ? 14 : 12),
      child: reducedMotion || widget.inline || index >= 8
          ? capsule
          : _StaggeredCapsuleEntrance(
              controller: _entranceController,
              index: index,
              child: capsule,
            ),
    );
  }
}

class _FaqAmbientStage extends StatelessWidget {
  const _FaqAmbientStage({
    required this.visual,
    required this.entrance,
    required this.lampShift,
    required this.reducedMotion,
  });

  final _FaqVisualPalette visual;
  final Animation<double> entrance;
  final double lampShift;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final double leftDiam = math.min(size.width * 0.56, 780.0);
    final double rightDiam = math.min(size.width * 0.48, 680.0);
    final Duration lampDuration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 950);

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: entrance,
        builder: (BuildContext context, Widget? child) {
          final double lampT = reducedMotion
              ? 1.0
              : _kEaseOutExpo.transform(
                  const Interval(0.0, 0.78).transform(entrance.value),
                );
          final double dotsT = reducedMotion
              ? 1.0
              : Curves.easeOut.transform(
                  const Interval(0.14, 0.85).transform(entrance.value),
                );
          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              ColoredBox(color: visual.canvasBackground),
              AnimatedPositioned(
                duration: lampDuration,
                curve: _kEaseOutExpo,
                left: -size.width * 0.12,
                top: size.height * 0.04 + lampShift,
                width: leftDiam,
                height: leftDiam,
                child: Opacity(
                  opacity: lampT,
                  child: Transform.scale(
                    scale: 0.92 + 0.08 * lampT,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: visual.leftLampColors,
                          stops: const <double>[0.0, 0.4, 0.76],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedPositioned(
                duration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 1100),
                curve: _kEaseOutExpo,
                right: -size.width * 0.08,
                top: size.height * 0.16 + lampShift * 1.25,
                width: rightDiam,
                height: rightDiam,
                child: Opacity(
                  opacity: lampT,
                  child: Transform.scale(
                    scale: 0.92 + 0.08 * lampT,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: visual.rightLampColors,
                          stops: const <double>[0.0, 0.42, 0.76],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Opacity(
                  opacity: dotsT,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _AmbientDotGridPainter(color: visual.dotColor),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AmbientDotGridPainter extends CustomPainter {
  const _AmbientDotGridPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const double step = 30.0;
    final double cx = size.width * 0.5;
    final double cy = size.height * 0.42;
    final double rx = math.max(size.width * 0.44, 1.0);
    final double ry = math.max(size.height * 0.42, 1.0);
    final double baseAlpha = color.a;
    final Paint paint = Paint()..style = PaintingStyle.fill;

    for (double y = step * 0.5; y < size.height; y += step) {
      final double dy = (y - cy) / ry;
      final double dy2 = dy * dy;
      if (dy2 >= 1.25) continue;
      for (double x = step * 0.5; x < size.width; x += step) {
        final double dx = (x - cx) / rx;
        final double dist = math.sqrt(dx * dx + dy2);
        if (dist >= 1.08) continue;
        final double falloff = dist <= 0.25
            ? 1.0
            : (1.0 - (dist - 0.25) / 0.83).clamp(0.0, 1.0);
        paint.color = color.withValues(alpha: baseAlpha * falloff);
        canvas.drawCircle(Offset(x, y), 1.05, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AmbientDotGridPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _FaqFloatingBackButton extends StatefulWidget {
  const _FaqFloatingBackButton({
    required this.copy,
    required this.visual,
    required this.reducedMotion,
    required this.onTap,
  });

  final AppCopy copy;
  final _FaqVisualPalette visual;
  final bool reducedMotion;
  final VoidCallback? onTap;

  @override
  State<_FaqFloatingBackButton> createState() => _FaqFloatingBackButtonState();
}

class _FaqFloatingBackButtonState extends State<_FaqFloatingBackButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final _FaqVisualPalette visual = widget.visual;
    final Duration duration = widget.reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: Semantics(
        button: true,
        label: widget.copy.back,
        child: AnimatedContainer(
          duration: duration,
          curve: _kEaseSpringSoft,
          transform: Matrix4.translationValues(
            0,
            _pressed || widget.reducedMotion ? 0 : (_hovered ? -1.5 : 0),
            0,
          ),
          decoration: BoxDecoration(
            color: _hovered ? visual.cardBackground : visual.backButtonBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: _hovered
                  ? visual.accentSolid.withValues(alpha: 0.40)
                  : visual.cardBorderIdle,
            ),
            boxShadow: _hovered ? visual.backHoverShadows : visual.backShadows,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const ValueKey<String>('structured-faq-back'),
              borderRadius: BorderRadius.circular(999),
              onTap: widget.onTap,
              onHighlightChanged: (bool v) {
                if (_pressed != v) setState(() => _pressed = v);
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.arrow_back_rounded,
                        size: 18,
                        color: _hovered ? visual.accentSolid : visual.inkBody,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        widget.copy.back,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: _hovered ? visual.accentSolid : visual.inkBody,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FaqEditorialHeader extends StatelessWidget {
  const _FaqEditorialHeader({
    required this.document,
    required this.copy,
    required this.visual,
    required this.hasOpenItem,
    required this.compact,
    required this.xl,
    required this.entrance,
    required this.reducedMotion,
  });

  final StructuredFaqDocument document;
  final AppCopy copy;
  final _FaqVisualPalette visual;
  final bool hasOpenItem;
  final bool compact;
  final bool xl;
  final Animation<double> entrance;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final bool zh = copy.isChinese;
    final double wordFontSize = compact ? 56 : (xl ? 72 : 64);

    return AnimatedBuilder(
      animation: entrance,
      builder: (BuildContext context, Widget? _) {
        double curveAt(double start, double end, Curve curve) {
          if (reducedMotion) return 1.0;
          final double raw = const Interval(0.0, 1.0).transform(
            ((entrance.value - start) / (end - start)).clamp(0.0, 1.0),
          );
          return curve.transform(raw);
        }

        final double eyebrowT = curveAt(0.12, 0.56, _kEaseOutExpo);
        final double hairlineT = curveAt(0.18, 0.72, _kEaseOutExpo);
        final double titleT = curveAt(0.19, 0.75, _kEaseOutExpo);
        final double hintT = curveAt(0.24, 0.80, _kEaseOutExpo);

        Widget maybeBlur(double sigma, Widget child) {
          if (reducedMotion || sigma <= 0.15) return child;
          return ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: child,
          );
        }

        Widget charMask(
          String ch,
          double start,
          double end, {
          double extraRight = 0.0,
        }) {
          final double t = curveAt(start, end, _kEaseOutExpo);
          final double blurSigma = (1.0 - t) * 9.0;
          final Paint? warmwoodPaint = visual.isWarmwood
              ? (Paint()
                  ..shader = ui.Gradient.linear(
                    Offset(0, wordFontSize * 0.18),
                    Offset(0, wordFontSize * 1.04),
                    const <Color>[
                      Color(0xFF2E1C13),
                      Color(0xFF543626),
                      Color(0xFF7D5743),
                    ],
                    const <double>[0.0, 0.66, 1.0],
                    TileMode.clamp,
                  ))
              : null;
          final Widget glyph = Text(
            ch,
            style: TextStyle(
              fontFamily: 'Faq Display Serif',
              fontFamilyFallback: const <String>[
                'Georgia',
                'Times New Roman',
                'serif',
              ],
              fontSize: wordFontSize,
              fontWeight: FontWeight.w600,
              height: 1.08,
              letterSpacing: -wordFontSize * 0.02,
              foreground: warmwoodPaint,
              color: warmwoodPaint == null ? visual.inkPrimary : null,
            ),
          );
          return ClipRect(
            child: Padding(
              padding: EdgeInsets.only(
                top: wordFontSize * 0.06,
                bottom: wordFontSize * 0.16,
                right: extraRight,
              ),
              child: Opacity(
                opacity: t.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, (1.0 - t) * wordFontSize * 1.08),
                  child: Transform.scale(
                    scale: 0.96 + 0.04 * t,
                    child: maybeBlur(blurSigma, glyph),
                  ),
                ),
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Opacity(
              opacity: eyebrowT,
              child: Transform.translate(
                offset: Offset(0, (1.0 - eyebrowT) * 10.0),
                child: Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: visual.accentSolid,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          document.eyebrowText(zh: zh),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.1,
                            color: visual.eyebrowColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(height: compact ? 8 : 10),
            Semantics(
              label: 'FAQs',
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    charMask('F', 0.02, 0.68),
                    charMask('A', 0.07, 0.73),
                    charMask('Q', 0.12, 0.78, extraRight: wordFontSize * 0.03),
                    charMask('s', 0.17, 0.83),
                  ],
                ),
              ),
            ),
            SizedBox(height: compact ? 6 : 10),
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Transform(
                    alignment: Alignment.centerLeft,
                    transform: Matrix4.diagonal3Values(
                      hairlineT.clamp(0.001, 1.0),
                      1.0,
                      1.0,
                    ),
                    child: AnimatedContainer(
                      duration: reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 500),
                      curve: _kEaseSpringSoft,
                      width: hasOpenItem ? 62 : 36,
                      height: 2,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: LinearGradient(
                          colors: <Color>[
                            visual.accentStart.withValues(alpha: 0.90),
                            visual.accentEnd.withValues(alpha: 0.90),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 14 : 16),
                  ClipRect(
                    child: Opacity(
                      opacity: titleT,
                      child: Transform.translate(
                        offset: Offset(0, (1.0 - titleT) * 26.0),
                        child: maybeBlur(
                          (1.0 - titleT) * 5.0,
                          Text(
                            document.headlineText(zh: zh),
                            style: TextStyle(
                              fontSize: compact ? 16 : 17,
                              fontWeight: FontWeight.w600,
                              height: 1.4,
                              letterSpacing: -0.2,
                              color: visual.inkPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ClipRect(
                    child: Opacity(
                      opacity: hintT,
                      child: Transform.translate(
                        offset: Offset(0, (1.0 - hintT) * 22.0),
                        child: maybeBlur(
                          (1.0 - hintT) * 5.0,
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: xl ? 290 : 260,
                            ),
                            child: Text(
                              copy.localized(
                                '点按右侧任意规则胶囊，展开对应规则细则。',
                                'Select any capsule to expand its official ruling.',
                              ),
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.62,
                                color: visual.inkHint,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StaggeredCapsuleEntrance extends StatelessWidget {
  const _StaggeredCapsuleEntrance({
    required this.controller,
    required this.index,
    required this.child,
  });

  final Animation<double> controller;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double start = (0.16 + index * 0.05).clamp(0.0, 0.52);
    final double end = (start + 0.56).clamp(start + 0.1, 1.0);
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (BuildContext context, Widget? content) {
        final double raw = ((controller.value - start) / (end - start)).clamp(
          0.0,
          1.0,
        );
        final double t = _kEaseOutExpo.transform(raw);
        final double angle = (1.0 - t) * 0.015;
        final double blurSigma = (1.0 - t) * 4.0;
        final double scale = 0.98 + 0.02 * t;
        Widget card = content!;
        if (blurSigma > 0.15) {
          card = ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: blurSigma,
              sigmaY: blurSigma,
            ),
            child: card,
          );
        }
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1.0 - t) * 34.0),
            child: Transform.rotate(
              angle: angle,
              alignment: Alignment.centerLeft,
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.centerLeft,
                child: card,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FaqCapsuleCard extends StatefulWidget {
  final int? revision;
  const _FaqCapsuleCard({
    required this.revision,
    super.key,
    required this.cardKey,
    required this.item,
    required this.displayNumber,
    required this.isOpen,
    required this.dimmed,
    required this.wide,
    required this.copy,
    required this.visual,
    required this.reducedMotion,
    required this.onToggle,
    required this.onHoverChanged,
    required this.onOpenUrl,
  });

  final Key cardKey;
  final StructuredFaqItem item;
  final int displayNumber;
  final bool isOpen;
  final bool dimmed;
  final bool wide;
  final AppCopy copy;
  final _FaqVisualPalette visual;
  final bool reducedMotion;
  final VoidCallback onToggle;
  final ValueChanged<bool> onHoverChanged;
  final ValueChanged<Uri> onOpenUrl;

  @override
  State<_FaqCapsuleCard> createState() => _FaqCapsuleCardState();
}

class _FaqCapsuleCardState extends State<_FaqCapsuleCard>
    with SingleTickerProviderStateMixin {
  final GlobalKey _orbKey = GlobalKey();
  late final AnimationController _expandController;

  bool _hovered = false;
  bool _pressed = false;
  Offset _orbPull = Offset.zero;

  @override
  void initState() {
    super.initState();
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      reverseDuration: const Duration(milliseconds: 400),
      value: widget.isOpen ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant _FaqCapsuleCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isOpen != widget.isOpen) {
      if (widget.reducedMotion) {
        _expandController.value = widget.isOpen ? 1.0 : 0.0;
      } else if (widget.isOpen) {
        unawaited(_expandController.forward());
      } else {
        unawaited(_expandController.reverse());
      }
    } else if (widget.reducedMotion && _expandController.isAnimating) {
      _expandController.value = widget.isOpen ? 1.0 : 0.0;
    }
  }

  @override
  void dispose() {
    _expandController.dispose();
    super.dispose();
  }

  void _updatePointer(PointerHoverEvent event) {
    if (widget.reducedMotion) return;
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Size size = box.size;
    final Offset local = event.localPosition;
    Offset orbCenter = Offset(size.width - 42, 36);
    final RenderBox? orbBox =
        _orbKey.currentContext?.findRenderObject() as RenderBox?;
    if (orbBox != null && orbBox.hasSize) {
      orbCenter = box.globalToLocal(
        orbBox.localToGlobal(orbBox.size.center(Offset.zero)),
      );
    }
    final Offset delta = local - orbCenter;
    final double dist = delta.distance;
    Offset pull = Offset.zero;
    if (dist < 76 && dist > 0.01) {
      final double strength = (1.0 - dist / 76.0) * 4.5;
      pull = Offset((delta.dx / dist) * strength, (delta.dy / dist) * strength);
    }
    if (pull != _orbPull) {
      setState(() {
        _orbPull = pull;
      });
    }
  }

  void _clearPointer() {
    if (!_hovered && !_pressed && _orbPull == Offset.zero) return;
    setState(() {
      _hovered = false;
      _pressed = false;
      _orbPull = Offset.zero;
    });
    widget.onHoverChanged(false);
  }

  @override
  Widget build(BuildContext context) {
    final _FaqVisualPalette visual = widget.visual;
    final bool isOpen = widget.isOpen;
    final bool reduced = widget.reducedMotion;
    final Duration morphDuration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 500);
    final Duration quickDuration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 300);
    final double radius = isOpen ? 18 : 28;
    final bool zh = widget.copy.isChinese;

    final double liftY = !reduced && _hovered && !isOpen && !_pressed
        ? -1.5
        : 0.0;
    final double pressScale = !reduced && _pressed && !isOpen ? 0.994 : 1.0;

    final Color borderColor = isOpen
        ? visual.cardBorderOpen
        : (_hovered ? visual.cardBorderHover : visual.cardBorderIdle);
    final List<BoxShadow> shadows = isOpen
        ? visual.openShadows
        : (_hovered ? visual.hoverShadows : visual.idleShadows);
    final LinearGradient surfaceGradient = isOpen
        ? visual.cardOpenGradient
        : visual.cardIdleGradient;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
        widget.onHoverChanged(true);
      },
      onHover: _updatePointer,
      onExit: (_) => _clearPointer(),
      child: AnimatedOpacity(
        duration: quickDuration,
        curve: Curves.easeOut,
        opacity: widget.dimmed ? 0.56 : 1.0,
        child: AnimatedScale(
          duration: quickDuration,
          curve: _kEaseOutExpo,
          scale: pressScale,
          child: AnimatedContainer(
            key: widget.cardKey,
            duration: morphDuration,
            curve: _kEaseSpringSoft,
            transform: Matrix4.translationValues(0.0, liftY, 0.0),
            decoration: BoxDecoration(
              gradient: surfaceGradient,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: borderColor, width: 1.0),
              boxShadow: shadows,
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: <Widget>[
                if (visual.isWarmwood)
                  Positioned(
                    top: 0,
                    left: 16,
                    right: 16,
                    height: 1,
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: _hovered
                            ? const Color(0xFFFFFFFF)
                            : const Color(0xF2FFFFFF),
                      ),
                    ),
                  ),
                if (visual.isWarmwood)
                  Positioned(
                    right: -90,
                    top: -90,
                    width: 240,
                    height: 240,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: morphDuration,
                        curve: Curves.easeOut,
                        opacity: isOpen ? 1.0 : 0.0,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: <Color>[
                                Color(0x24FF864E),
                                Colors.transparent,
                              ],
                              stops: <double>[0.0, 0.72],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Semantics(
                      button: true,
                      expanded: isOpen,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: ValueKey<String>(
                            'structured-faq-toggle-${widget.item.id}',
                          ),
                          onTap: widget.onToggle,
                          onHighlightChanged: (bool active) {
                            if (_pressed != active) {
                              setState(() => _pressed = active);
                            }
                          },
                          hoverColor: Colors.transparent,
                          splashColor: visual.accentSolid.withValues(
                            alpha: 0.05,
                          ),
                          highlightColor: Colors.transparent,
                          borderRadius: BorderRadius.circular(radius),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: widget.wide ? 24 : 20,
                              vertical: widget.wide ? 15 : 14,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: <Widget>[
                                Expanded(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: <Widget>[
                                      SizedBox(
                                        width: 20,
                                        child: AnimatedDefaultTextStyle(
                                          duration: quickDuration,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                            color: isOpen || _hovered
                                                ? visual.accentSolid
                                                : visual.numberMuted,
                                            fontFeatures: const <FontFeature>[
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                          child: Text(
                                            '${widget.displayNumber}.',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      Expanded(
                                        child: AnimatedContainer(
                                          duration: quickDuration,
                                          curve: _kEaseOutExpo,
                                          transform: Matrix4.translationValues(
                                            !reduced && _hovered ? 4.0 : 0.0,
                                            0,
                                            0,
                                          ),
                                          child: Text(
                                            widget.item.question,
                                            style: TextStyle(
                                              fontSize: widget.wide
                                                  ? 15.0
                                                  : 14.5,
                                              fontWeight: FontWeight.w500,
                                              height: 1.42,
                                              color: _hovered
                                                  ? visual.inkPrimaryStrong
                                                  : visual.inkPrimary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 16),
                                _buildMagneticOrb(
                                  visual: visual,
                                  isOpen: isOpen,
                                  quickDuration: quickDuration,
                                  morphDuration: morphDuration,
                                  reduced: reduced,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    AnimatedBuilder(
                      animation: _expandController,
                      builder: (BuildContext context, Widget? _) {
                        final double raw = _expandController.value;
                        if (!isOpen && raw <= 0.001) {
                          return const SizedBox.shrink();
                        }
                        final double heightT = reduced
                            ? (isOpen ? 1.0 : 0.0)
                            : _kEaseSpringSoft.transform(raw);
                        final double lineT = reduced
                            ? (isOpen ? 1.0 : 0.0)
                            : _kEaseOutExpo.transform(
                                ((raw - 0.06) / 0.72).clamp(0.0, 1.0),
                              );
                        final double contentT = reduced
                            ? (isOpen ? 1.0 : 0.0)
                            : _kEaseOutExpo.transform(
                                ((raw - 0.14) / 0.78).clamp(0.0, 1.0),
                              );
                        final double metaT = reduced
                            ? (isOpen ? 1.0 : 0.0)
                            : _kEaseOutExpo.transform(
                                ((raw - 0.28) / 0.72).clamp(0.0, 1.0),
                              );
                        return ClipRect(
                          child: Align(
                            alignment: Alignment.topCenter,
                            heightFactor: heightT.clamp(0.0, 1.0),
                            child: _buildExpandedBody(
                              zh: zh,
                              lineT: lineT,
                              contentT: contentT,
                              metaT: metaT,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMagneticOrb({
    required _FaqVisualPalette visual,
    required bool isOpen,
    required Duration quickDuration,
    required Duration morphDuration,
    required bool reduced,
  }) {
    final double scale = !reduced && _hovered ? 1.06 : 1.0;
    final Offset pull = reduced ? Offset.zero : _orbPull;
    final double arrowNudge = !reduced && _hovered ? 2.0 : 0.0;
    final double orbSize = widget.wide ? 32 : 28;
    final Color iconColor = isOpen
        ? Colors.white
        : (_hovered ? visual.accentSolid : visual.orbIconIdle);

    return AnimatedScale(
      duration: quickDuration,
      curve: _kEaseSpringSoft,
      scale: scale,
      child: AnimatedContainer(
        key: _orbKey,
        duration: quickDuration,
        curve: _kEaseSpringSoft,
        transform: Matrix4.translationValues(pull.dx, pull.dy, 0.0),
        width: orbSize,
        height: orbSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isOpen
              ? null
              : (_hovered ? visual.orbHoverBg : visual.orbIdleBg),
          gradient: isOpen
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[visual.accentStart, visual.accentEnd],
                )
              : null,
          border: Border.all(
            color: isOpen
                ? Colors.transparent
                : (_hovered ? visual.orbBorderHover : visual.orbBorderIdle),
          ),
          boxShadow: isOpen ? visual.orbOpenShadows : null,
        ),
        child: Center(
          child: AnimatedRotation(
            duration: morphDuration,
            curve: _kEaseSpringSoft,
            turns: isOpen ? -0.25 : 0.0,
            child: AnimatedContainer(
              duration: quickDuration,
              curve: _kEaseSpringSoft,
              transform: Matrix4.translationValues(arrowNudge, 0, 0),
              child: CustomPaint(
                size: const Size.square(14),
                painter: _ThinArrowPainter(color: iconColor),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedBody({
    required bool zh,
    required double lineT,
    required double contentT,
    required double metaT,
  }) {
    final _FaqVisualPalette visual = widget.visual;
    final double leftIndent = widget.wide ? 29.0 : 0.0;
    final String authorityLabel = widget.item.authorityLabel(zh: zh);
    final List<String> editionLabels = widget.item.rulesetLabels
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList(growable: false);
    final bool hasFooter =
        authorityLabel.isNotEmpty ||
        editionLabels.isNotEmpty ||
        widget.item.sources.isNotEmpty;

    return Padding(
      key: ValueKey<String>('structured-faq-body-${widget.item.id}'),
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 24 : 20,
        0,
        widget.wide ? 24 : 20,
        20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Transform(
            alignment: Alignment.centerLeft,
            transform: Matrix4.diagonal3Values(
              lineT.clamp(0.001, 1.0),
              1.0,
              1.0,
            ),
            child: Opacity(
              opacity: lineT.clamp(0.0, 1.0),
              child: Container(
                height: 1,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: <Color>[
                      visual.accentSolid.withValues(alpha: 0.45),
                      visual.dividerColor,
                      Colors.transparent,
                    ],
                    stops: const <double>[0.0, 0.52, 1.0],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.only(left: leftIndent),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Opacity(
                  opacity: contentT.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, (1.0 - contentT) * 8.0),
                    child: FaqMarkdownBody(
                      markdown: widget.item.bodyMarkdown,
                      images: widget.item.images,
                      revision: widget.revision,
                      zh: zh,
                      bodyColor: visual.inkBody,
                      codeBackground: visual.chipBg,
                    ),
                  ),
                ),
                if (hasFooter) ...<Widget>[
                  const SizedBox(height: 16),
                  Opacity(
                    opacity: metaT.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, (1.0 - metaT) * 8.0),
                      child: _FaqProvenanceFooter(
                        authorityLabel: authorityLabel,
                        editionLabels: [
                          ...editionLabels,
                          ...widget.item.badges(zh),
                          if (widget.item.sources.length == 1 &&
                              widget.item.sources.first.author != null)
                            widget.item.sources.first.author!,
                        ],
                        sources: widget.item.sources,
                        copy: widget.copy,
                        visual: visual,
                        reducedMotion: widget.reducedMotion,
                        onOpenUrl: widget.onOpenUrl,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThinArrowPainter extends CustomPainter {
  const _ThinArrowPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double sx = size.width / 16.0;
    final double sy = size.height / 16.0;
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55 * sx
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawLine(
      Offset(3.25 * sx, 8.0 * sy),
      Offset(12.75 * sx, 8.0 * sy),
      paint,
    );
    final Path head = Path()
      ..moveTo(8.75 * sx, 3.75 * sy)
      ..lineTo(13.0 * sx, 8.0 * sy)
      ..lineTo(8.75 * sx, 12.25 * sy);
    canvas.drawPath(head, paint);
  }

  @override
  bool shouldRepaint(covariant _ThinArrowPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _DiagonalExternalArrowPainter extends CustomPainter {
  const _DiagonalExternalArrowPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double sx = size.width / 12.0;
    final double sy = size.height / 12.0;
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * sx
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawLine(
      Offset(3.5 * sx, 8.5 * sy),
      Offset(8.5 * sx, 3.5 * sy),
      paint,
    );
    final Path head = Path()
      ..moveTo(4.25 * sx, 3.5 * sy)
      ..lineTo(8.5 * sx, 3.5 * sy)
      ..lineTo(8.5 * sx, 7.75 * sy);
    canvas.drawPath(head, paint);
  }

  @override
  bool shouldRepaint(covariant _DiagonalExternalArrowPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _FaqSourceLink extends StatefulWidget {
  const _FaqSourceLink({
    super.key,
    required this.label,
    required this.visual,
    required this.reducedMotion,
    required this.onTap,
  });

  final String label;
  final _FaqVisualPalette visual;
  final bool reducedMotion;
  final VoidCallback onTap;

  @override
  State<_FaqSourceLink> createState() => _FaqSourceLinkState();
}

class _FaqSourceLinkState extends State<_FaqSourceLink> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final _FaqVisualPalette visual = widget.visual;
    final Color color = _hovered ? visual.accentSolid : visual.sourceLinkIdle;
    final Duration duration = widget.reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 260);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: widget.onTap,
        hoverColor: Colors.transparent,
        splashColor: visual.accentSolid.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedDefaultTextStyle(
                duration: duration,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: color,
                ),
                child: Text(widget.label),
              ),
              const SizedBox(width: 4),
              AnimatedContainer(
                duration: duration,
                curve: _kEaseSpringSoft,
                transform: Matrix4.translationValues(
                  !widget.reducedMotion && _hovered ? 1.8 : 0.0,
                  !widget.reducedMotion && _hovered ? -1.8 : 0.0,
                  0.0,
                ),
                child: CustomPaint(
                  size: const Size.square(12),
                  painter: _DiagonalExternalArrowPainter(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FaqProvenanceFooter extends StatelessWidget {
  const _FaqProvenanceFooter({
    required this.authorityLabel,
    required this.editionLabels,
    required this.sources,
    required this.copy,
    required this.visual,
    required this.reducedMotion,
    required this.onOpenUrl,
  });

  final String authorityLabel;
  final List<String> editionLabels;
  final List<StructuredFaqSource> sources;
  final AppCopy copy;
  final _FaqVisualPalette visual;
  final bool reducedMotion;
  final ValueChanged<Uri> onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final String singleSourceLabel = copy.localized(
      '查看原网页',
      'View original page',
    );
    return Container(
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: visual.footerBorder)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: <Widget>[
          if (authorityLabel.isNotEmpty || editionLabels.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (authorityLabel.isNotEmpty)
                  Text(
                    authorityLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: visual.footerText,
                    ),
                  ),
                if (authorityLabel.isNotEmpty && editionLabels.isNotEmpty)
                  Text(
                    '·',
                    style: TextStyle(
                      fontSize: 12,
                      color: visual.footerText.withValues(alpha: 0.45),
                    ),
                  ),
                for (final String edition in editionLabels)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: visual.chipBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      edition,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        fontWeight: FontWeight.w400,
                        color: visual.chipText,
                      ),
                    ),
                  ),
              ],
            ),
          if (sources.isNotEmpty)
            _FaqSourceLink(
              key: ValueKey('structured-faq-source-${sources.first.sourceId}'),
              label: singleSourceLabel,
              visual: visual,
              reducedMotion: reducedMotion,
              onTap: () async {
                final selected = sources.length == 1
                    ? sources.single
                    : await showDialog<StructuredFaqSource>(
                        context: context,
                        builder: (context) => SimpleDialog(
                          title: Text(singleSourceLabel),
                          children: [
                            for (final source in sources)
                              SimpleDialogOption(
                                onPressed: () =>
                                    Navigator.of(context).pop(source),
                                child: Text(
                                  [
                                    source.author ?? source.title,
                                    switch (source.role) {
                                      'designer' => copy.localized(
                                        '设计师',
                                        'Designer',
                                      ),
                                      'publisher' => copy.localized(
                                        '发行方',
                                        'Publisher',
                                      ),
                                      'support' => copy.localized(
                                        '官方支持',
                                        'Support',
                                      ),
                                      _ => copy.localized('社区', 'Community'),
                                    },
                                    ?source.postedAt,
                                    ?source.postId,
                                  ].join(' · '),
                                ),
                              ),
                          ],
                        ),
                      );
                if (context.mounted && selected != null) {
                  onOpenUrl(selected.permalink);
                }
              },
            ),
        ],
      ),
    );
  }
}

class _FaqVisualPalette {
  const _FaqVisualPalette({
    required this.isWarmwood,
    required this.canvasBackground,
    required this.leftLampColors,
    required this.rightLampColors,
    required this.dotColor,
    required this.cardBackground,
    required this.cardIdleGradient,
    required this.cardOpenGradient,
    required this.cardBorderIdle,
    required this.cardBorderHover,
    required this.cardBorderOpen,
    required this.backButtonBg,
    required this.orbIdleBg,
    required this.orbHoverBg,
    required this.orbBorderIdle,
    required this.orbBorderHover,
    required this.orbIconIdle,
    required this.dividerColor,
    required this.footerBorder,
    required this.footerText,
    required this.chipBg,
    required this.chipText,
    required this.sourceLinkIdle,
    required this.inkPrimary,
    required this.inkPrimaryStrong,
    required this.inkBody,
    required this.inkHint,
    required this.inkMuted,
    required this.eyebrowColor,
    required this.numberMuted,
    required this.accentStart,
    required this.accentEnd,
    required this.accentSolid,
    required this.idleShadows,
    required this.hoverShadows,
    required this.openShadows,
    required this.orbOpenShadows,
    required this.backShadows,
    required this.backHoverShadows,
  });

  final bool isWarmwood;
  final Color canvasBackground;
  final List<Color> leftLampColors;
  final List<Color> rightLampColors;
  final Color dotColor;
  final Color cardBackground;
  final LinearGradient cardIdleGradient;
  final LinearGradient cardOpenGradient;
  final Color cardBorderIdle;
  final Color cardBorderHover;
  final Color cardBorderOpen;
  final Color backButtonBg;
  final Color orbIdleBg;
  final Color orbHoverBg;
  final Color orbBorderIdle;
  final Color orbBorderHover;
  final Color orbIconIdle;
  final Color dividerColor;
  final Color footerBorder;
  final Color footerText;
  final Color chipBg;
  final Color chipText;
  final Color sourceLinkIdle;
  final Color inkPrimary;
  final Color inkPrimaryStrong;
  final Color inkBody;
  final Color inkHint;
  final Color inkMuted;
  final Color eyebrowColor;
  final Color numberMuted;
  final Color accentStart;
  final Color accentEnd;
  final Color accentSolid;
  final List<BoxShadow> idleShadows;
  final List<BoxShadow> hoverShadows;
  final List<BoxShadow> openShadows;
  final List<BoxShadow> orbOpenShadows;
  final List<BoxShadow> backShadows;
  final List<BoxShadow> backHoverShadows;

  factory _FaqVisualPalette.of(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    if (palette.scheme == ColorSchemeOption.warmwoodStudy) {
      return const _FaqVisualPalette(
        isWarmwood: true,
        canvasBackground: Color(0xFFFCF9F5),
        leftLampColors: <Color>[
          Color(0x2BFFA870),
          Color(0x1FFFE2C6),
          Color(0x00FFE2C6),
        ],
        rightLampColors: <Color>[
          Color(0x16FF744E),
          Color(0x17FFD6B2),
          Color(0x00FFD6B2),
        ],
        dotColor: Color(0x11825230),
        cardBackground: Color(0xFFFFFFFF),
        cardIdleGradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xE0FFFFFF), Color(0xB8FFFAF5)],
        ),
        cardOpenGradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
        ),
        cardBorderIdle: Color(0x249A6038),
        cardBorderHover: Color(0x57FF6B4A),
        cardBorderOpen: Color(0x66FF6B4A),
        backButtonBg: Color(0xC7FFFFFF),
        orbIdleBg: Color(0x8CFFFFFF),
        orbHoverBg: Color(0xD9FFF1E8),
        orbBorderIdle: Color(0x389A6038),
        orbBorderHover: Color(0x73FF6B4A),
        orbIconIdle: Color(0xFF8C7263),
        dividerColor: Color(0x249A6038),
        footerBorder: Color(0x169A6038),
        footerText: Color(0xD1988376),
        chipBg: Color(0x0E9A6038),
        chipText: Color(0xD97C6354),
        sourceLinkIdle: Color(0xE08A7264),
        inkPrimary: Color(0xFF2E1C13),
        inkPrimaryStrong: Color(0xFF1F110A),
        inkBody: Color(0xFF5C463A),
        inkHint: Color(0xFF7C6455),
        inkMuted: Color(0xFF988376),
        eyebrowColor: Color(0xD99A6038),
        numberMuted: Color(0xFFA68D7D),
        accentStart: Color(0xFFFF5B45),
        accentEnd: Color(0xFFFF8E4F),
        accentSolid: Color(0xFFFF6B4A),
        idleShadows: <BoxShadow>[
          BoxShadow(
            color: Color(0x074A2A16),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
          BoxShadow(
            color: Color(0x14663A1C),
            blurRadius: 18,
            spreadRadius: -10,
            offset: Offset(0, 6),
          ),
        ],
        hoverShadows: <BoxShadow>[
          BoxShadow(
            color: Color(0x084A2A16),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
          BoxShadow(
            color: Color(0x21A84C24),
            blurRadius: 28,
            spreadRadius: -12,
            offset: Offset(0, 12),
          ),
        ],
        openShadows: <BoxShadow>[
          BoxShadow(
            color: Color(0x084A2A16),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
          BoxShadow(
            color: Color(0x26BE5226),
            blurRadius: 48,
            spreadRadius: -16,
            offset: Offset(0, 22),
          ),
        ],
        orbOpenShadows: <BoxShadow>[
          BoxShadow(
            color: Color(0x85FF5F45),
            blurRadius: 18,
            spreadRadius: -3,
            offset: Offset(0, 6),
          ),
          BoxShadow(color: Color(0x21FF6B4A), blurRadius: 0, spreadRadius: 4),
        ],
        backShadows: <BoxShadow>[
          BoxShadow(
            color: Color(0x14663A1C),
            blurRadius: 16,
            spreadRadius: -4,
            offset: Offset(0, 4),
          ),
        ],
        backHoverShadows: <BoxShadow>[
          BoxShadow(
            color: Color(0x33FF6B4A),
            blurRadius: 24,
            spreadRadius: -8,
            offset: Offset(0, 10),
          ),
        ],
      );
    }

    final Color accentEnd =
        Color.lerp(palette.primary, Colors.amberAccent, 0.25) ??
        palette.primary;
    return _FaqVisualPalette(
      isWarmwood: false,
      canvasBackground: palette.pageBackground,
      leftLampColors: <Color>[
        palette.primary.withValues(alpha: 0.14),
        palette.primary.withValues(alpha: 0.05),
        Colors.transparent,
      ],
      rightLampColors: <Color>[
        accentEnd.withValues(alpha: 0.10),
        palette.primary.withValues(alpha: 0.04),
        Colors.transparent,
      ],
      dotColor: palette.textSecondary.withValues(alpha: 0.10),
      cardBackground: palette.surface,
      cardIdleGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          palette.surface.withValues(alpha: 0.92),
          palette.surfaceContainer.withValues(alpha: 0.85),
        ],
      ),
      cardOpenGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[palette.surface, palette.surface],
      ),
      cardBorderIdle: palette.outline,
      cardBorderHover: palette.primary.withValues(alpha: 0.42),
      cardBorderOpen: palette.primary.withValues(alpha: 0.58),
      backButtonBg: palette.surfaceContainer,
      orbIdleBg: palette.surfaceContainer.withValues(alpha: 0.55),
      orbHoverBg: palette.primary.withValues(alpha: 0.16),
      orbBorderIdle: palette.outline,
      orbBorderHover: palette.primary.withValues(alpha: 0.48),
      orbIconIdle: palette.textSecondary,
      dividerColor: palette.outline,
      footerBorder: palette.outline.withValues(alpha: 0.65),
      footerText: palette.textSecondary.withValues(alpha: 0.82),
      chipBg: palette.surfaceContainer,
      chipText: palette.textSecondary,
      sourceLinkIdle: palette.textSecondary,
      inkPrimary: palette.textPrimary,
      inkPrimaryStrong: palette.textPrimary,
      inkBody: palette.textSecondary,
      inkHint: palette.textSecondary.withValues(alpha: 0.85),
      inkMuted: palette.textSecondary.withValues(alpha: 0.78),
      eyebrowColor: palette.primary,
      numberMuted: palette.textSecondary,
      accentStart: palette.primary,
      accentEnd: accentEnd,
      accentSolid: palette.primary,
      idleShadows: const <BoxShadow>[
        BoxShadow(
          color: Color(0x22000000),
          blurRadius: 14,
          offset: Offset(0, 4),
        ),
      ],
      hoverShadows: const <BoxShadow>[
        BoxShadow(
          color: Color(0x30000000),
          blurRadius: 20,
          offset: Offset(0, 8),
        ),
      ],
      openShadows: <BoxShadow>[
        const BoxShadow(
          color: Color(0x36000000),
          blurRadius: 26,
          offset: Offset(0, 12),
        ),
        BoxShadow(
          color: palette.primary.withValues(alpha: 0.18),
          blurRadius: 14,
          offset: const Offset(0, 3),
        ),
      ],
      orbOpenShadows: <BoxShadow>[
        BoxShadow(
          color: palette.primary.withValues(alpha: 0.45),
          blurRadius: 16,
          spreadRadius: -2,
          offset: const Offset(0, 5),
        ),
        BoxShadow(
          color: palette.primary.withValues(alpha: 0.18),
          blurRadius: 0,
          spreadRadius: 4,
        ),
      ],
      backShadows: const <BoxShadow>[
        BoxShadow(
          color: Color(0x24000000),
          blurRadius: 12,
          offset: Offset(0, 4),
        ),
      ],
      backHoverShadows: <BoxShadow>[
        BoxShadow(
          color: palette.primary.withValues(alpha: 0.28),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ],
    );
  }
}
