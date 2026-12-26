import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../features/games/models/game_info.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/library/services/tv_reading_history.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../shared/documents/pdf_document_screen.dart';
import '../shared/documents/markdown_document_screen.dart';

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
  Widget build(BuildContext context) => Focus(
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
      appBar: AppBar(
        leading: BackButton(onPressed: widget.onBack),
        title: Text(widget.game.title),
      ),
      body: FutureBuilder<ResolvedDocument?>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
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
                widget.onPage(page);
                _pending = TvReadingBookmark(widget.game.id, doc.remotePath, (
                  page: page,
                  offset: null,
                ));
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
              onPressed: () => setState(() => _future = _load()),
              child: const Text('规则书暂不可用，重试'),
            ),
          );
        },
      ),
    ),
  );
}
