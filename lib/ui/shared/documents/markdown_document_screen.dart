import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/library/models/resolved_document.dart';
import '../remote_scroll_view.dart';
import 'document_failure_view.dart';
import 'document_page_intent.dart';

class MarkdownDocumentScreen extends StatefulWidget {
  const MarkdownDocumentScreen({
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
  State<MarkdownDocumentScreen> createState() => _MarkdownDocumentScreenState();
}

class _MarkdownDocumentScreenState extends State<MarkdownDocumentScreen> {
  late final ScrollController _readingScroll;
  bool _reportedReady = false;
  late Future<String?> _contentFuture;

  @override
  void initState() {
    super.initState();
    _readingScroll = ScrollController(
      initialScrollOffset: widget.initialPosition?.offset ?? 0,
      keepScrollOffset: false,
    );
    _contentFuture = widget.controller.loadMarkdownDocument(widget.remotePath);
  }

  @override
  void dispose() {
    _readingScroll.dispose();
    super.dispose();
  }

  void _retryLoad() {
    if (!mounted) {
      return;
    }
    setState(() {
      _reportedReady = false;
      _contentFuture = widget.controller.loadMarkdownDocument(
        widget.remotePath,
      );
    });
  }

  void _reportPosition() {
    if (mounted &&
        ModalRoute.isCurrentOf(context) != false &&
        _readingScroll.hasClients) {
      final offset = _readingScroll.offset;
      if (offset.isFinite && offset >= 0) {
        widget.onPositionChanged?.call((page: null, offset: offset));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final copy = widget.controller.copy;
    final Color cardTextColor = palette.textPrimary;
    final secondaryTextColor = cardTextColor.withValues(alpha: 0.82);
    final screen = Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      backgroundColor: palette.pageBackground,
      body: FutureBuilder<String?>(
        future: _contentFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError ||
              snapshot.data == null ||
              snapshot.data!.trim().isEmpty) {
            return DocumentFailureView(
              copy: copy,
              title: widget.title,
              kind: DocumentFailureKind.load,
              onRetry: _retryLoad,
              autofocus: widget.remoteControl,
              onBack: () => Navigator.of(context).maybePop(),
            );
          }

          final content = Card(
            color: palette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: MarkdownBody(
                data: snapshot.data ?? '',
                selectable: !widget.remoteControl,
                styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                    .copyWith(
                      p: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: cardTextColor,
                        fontSize: widget.remoteControl ? 18 : null,
                      ),
                      h1: Theme.of(
                        context,
                      ).textTheme.titleLarge?.copyWith(color: cardTextColor),
                      h2: Theme.of(
                        context,
                      ).textTheme.titleMedium?.copyWith(color: cardTextColor),
                      h3: Theme.of(
                        context,
                      ).textTheme.titleMedium?.copyWith(color: cardTextColor),
                      code: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: secondaryTextColor,
                      ),
                      blockquote: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(color: secondaryTextColor),
                      strong: TextStyle(
                        color: cardTextColor,
                        fontWeight: FontWeight.w800,
                      ),
                      em: TextStyle(color: secondaryTextColor),
                      listBullet: Theme.of(
                        context,
                      ).textTheme.bodyLarge?.copyWith(color: cardTextColor),
                      a: TextStyle(
                        color: palette.primary,
                        decorationColor: palette.primary,
                      ),
                      codeblockDecoration: BoxDecoration(
                        color: palette.inputSurface.withValues(alpha: 0.38),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      blockquoteDecoration: BoxDecoration(
                        color: palette.inputSurface.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      horizontalRuleDecoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(
                            color: cardTextColor.withValues(alpha: 0.12),
                          ),
                        ),
                      ),
                      tableHead: TextStyle(
                        color: cardTextColor,
                        fontWeight: FontWeight.w800,
                      ),
                      tableBody: TextStyle(color: cardTextColor),
                      tableBorder: TableBorder.all(
                        color: cardTextColor.withValues(alpha: 0.14),
                      ),
                      tableCellsDecoration: BoxDecoration(
                        color: palette.inputSurface.withValues(alpha: 0.18),
                      ),
                      tableColumnWidth: const FlexColumnWidth(),
                      checkbox: TextStyle(color: cardTextColor),
                    ),
              ),
            ),
          );
          const padding = EdgeInsets.all(18);
          if (widget.remoteControl) {
            if (!_reportedReady && widget.onPositionChanged != null) {
              _reportedReady = true;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _reportPosition(),
              );
            }
            return SafeArea(
              minimum: const EdgeInsets.fromLTRB(28, 4, 28, 20),
              child: NotificationListener<ScrollEndNotification>(
                onNotification: (notice) {
                  if (notice.depth == 0) _reportPosition();
                  return false;
                },
                child: RemoteScrollView(
                  controller: _readingScroll,
                  padding: padding,
                  autofocus: true,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 920),
                      child: content,
                    ),
                  ),
                ),
              ),
            );
          }
          return ListView(padding: padding, children: [content]);
        },
      ),
    );
    if (!widget.remoteControl) return screen;
    return Actions(
      actions: {
        DocumentPageIntent: CallbackAction<DocumentPageIntent>(
          onInvoke: (intent) =>
              scrollRemoteViewport(_readingScroll, intent.direction * .9),
        ),
      },
      child: screen,
    );
  }
}
