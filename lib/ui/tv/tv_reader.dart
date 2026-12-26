import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/games/models/game_info.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/library/services/tv_reading_history.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../shared/documents/markdown_document_screen.dart';
import '../shared/documents/pdf_document_screen.dart';

/// Twilight Amber darkroom palette so opening a rulebook from TV never flashes
/// a bright light-theme chrome bar in a dark living room.
const AppPalette tvDarkroomPalette = AppPalette(
  scheme: ColorSchemeOption.spatialCinema,
  nameZh: '暮光暗室',
  nameEn: 'Twilight Amber',
  pageBackground: Color(0xFF090706),
  surface: Color(0xFF140F0B),
  surfaceContainer: Color(0xFF1C150F),
  surfaceVariant: Color(0xFF261C14),
  inputSurface: Color(0xFF1E1610),
  textPrimary: Color(0xFFFBF4EC),
  textSecondary: Color(0xFFCAB8A6),
  outline: Color(0x38F8D58A),
  primary: Color(0xFFF6D28B),
  primaryContainer: Color(0xFF3E2814),
  onPrimary: Color(0xFF1A0F07),
  onPrimaryContainer: Color(0xFFFCE8C4),
  secondary: Color(0xFFE5963E),
  secondaryContainer: Color(0xFF2E1E10),
  onSecondary: Color(0xFF1A0F07),
  onSecondaryContainer: Color(0xFFF6D28B),
  success: Color(0xFF5EEAD4),
  onSuccess: Color(0xFF0A2420),
  warning: Color(0xFFF5C97B),
  onWarning: Color(0xFF231608),
  error: Color(0xFFF28B76),
  onError: Color(0xFF2D0D08),
  focusRing: Color(0xFFFCE8C4),
  disabledForeground: Color(0x66CAB8A6),
  disabledBackground: Color(0x18F8D58A),
  shadow: Color(0xFF000000),
);

class TvReader extends ConsumerStatefulWidget {
  const TvReader({
    super.key,
    required this.game,
    required this.scope,
    required this.onBack,
    required this.onPage,
  });
  final GameInfo game;
  final String? scope;
  final VoidCallback onBack;
  final ValueChanged<int> onPage;
  @override
  TvReaderState createState() => TvReaderState();
}

class TvReaderState extends ConsumerState<TvReader> {
  final _pdf = PdfViewerController();
  final _scroll = ScrollController();
  final _history = const TvReadingHistory();
  late Future<ResolvedDocument?> _future;
  int _page = 1;
  int? _currentPdfPage;
  Timer? _save;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<ResolvedDocument?> _load() async {
    final document = await ref
        .read(documentResolverProvider)
        .resolveRulebookDocument(widget.game);
    if (!mounted || document == null) return null;
    try {
      final previous = await _history.load(widget.scope);
      if (mounted &&
          previous != null &&
          previous.gameId == widget.game.id &&
          previous.document == document.remotePath) {
        _page = previous.position.page ?? 1;
        _currentPdfPage = _page;
      }
    } catch (_) {}
    return document;
  }

  void handle(TvRemoteKey key) {
    final delta = switch (key) {
      TvRemoteKey.left || TvRemoteKey.up || TvRemoteKey.previousPage => -1,
      TvRemoteKey.right || TvRemoteKey.down || TvRemoteKey.nextPage => 1,
      _ => 0,
    };
    if (delta == 0) return;
    if (_pdf.isReady) {
      final page = ((_pdf.pageNumber ?? 1) + delta).clamp(
        1,
        _pdf.document.pages.length,
      );
      unawaited(_pdf.goToPage(pageNumber: page));
    } else if (_scroll.hasClients) {
      final pos = _scroll.position;
      _scroll.jumpTo(
        (pos.pixels + delta * pos.viewportDimension * .8).clamp(
          0.0,
          pos.maxScrollExtent,
        ),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _save?.cancel();
    _flush();
    super.dispose();
  }

  TvReadingBookmark? _pending;
  void _flush() {
    final value = _pending;
    _pending = null;
    if (value != null) {
      unawaited(_history.save(widget.scope, value).catchError((Object _) {}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final darkTheme = AppTheme.buildTheme(tvDarkroomPalette);
    return Theme(
      data: darkTheme,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          if (e is KeyUpEvent) return KeyEventResult.ignored;
          final key = {
            LogicalKeyboardKey.arrowLeft: TvRemoteKey.left,
            LogicalKeyboardKey.arrowRight: TvRemoteKey.right,
            LogicalKeyboardKey.arrowUp: TvRemoteKey.up,
            LogicalKeyboardKey.arrowDown: TvRemoteKey.down,
            LogicalKeyboardKey.pageUp: TvRemoteKey.previousPage,
            LogicalKeyboardKey.pageDown: TvRemoteKey.nextPage,
          }[e.logicalKey];
          if (e.logicalKey == LogicalKeyboardKey.escape) {
            widget.onBack();
            return KeyEventResult.handled;
          }
          if (key == null) return KeyEventResult.ignored;
          handle(key);
          return KeyEventResult.handled;
        },
        child: Scaffold(
          backgroundColor: tvDarkroomPalette.pageBackground,
          appBar: AppBar(
            backgroundColor: tvDarkroomPalette.surface,
            foregroundColor: tvDarkroomPalette.textPrimary,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(height: 1, thickness: 1, color: Color(0x2AF6D28B)),
            ),
            leading: IconButton(
              tooltip: '返回牌台',
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: Color(0xFFF6D28B),
              ),
              onPressed: widget.onBack,
            ),
            title: Text(
              widget.game.title,
              style: const TextStyle(
                color: Color(0xFFFBF4EC),
                fontWeight: FontWeight.w500,
                letterSpacing: 0.4,
              ),
            ),
            actions: [
              if (_currentPdfPage != null)
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x1CF6D28B),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x44F6D28B)),
                      ),
                      child: Text(
                        '第 $_currentPdfPage 页',
                        style: const TextStyle(
                          color: Color(0xFFF6D28B),
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          body: FutureBuilder<ResolvedDocument?>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(
                  child: CircularProgressIndicator(color: Color(0xFFF6D28B)),
                );
              }
              final doc = snap.data;
              if (doc?.renderType == DocumentRenderType.pdf) {
                return PdfDocumentBody(
                  remotePath: doc!.remotePath,
                  title: widget.game.title,
                  controller: _pdf,
                  initialPage: _page,
                  verifiedBytes: doc.verifiedBytes,
                  onBack: widget.onBack,
                  onTvPage: (page) {
                    if (mounted && _currentPdfPage != page) {
                      setState(() => _currentPdfPage = page);
                    }
                    widget.onPage(page);
                    _pending = TvReadingBookmark(
                      widget.game.id,
                      doc.remotePath,
                      (page: page, offset: null),
                    );
                    _save?.cancel();
                    _save = Timer(const Duration(milliseconds: 450), _flush);
                  },
                );
              }
              if (doc?.renderType == DocumentRenderType.markdown ||
                  doc?.renderType == DocumentRenderType.text) {
                return MarkdownDocumentBody(
                  remotePath: doc!.remotePath,
                  title: widget.game.title,
                  scrollController: _scroll,
                  verifiedBytes: doc.verifiedBytes,
                  onBack: widget.onBack,
                );
              }
              return Center(
                child: FilledButton(
                  autofocus: true,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFF6D28B),
                    foregroundColor: const Color(0xFF1A0F07),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 14,
                    ),
                  ),
                  onPressed: () => setState(() => _future = _load()),
                  child: const Text('规则书暂不可用，重试'),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
