import 'dart:async';
import 'dart:convert';
import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantCitationLink;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode, launchUrl;

import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/services/markdown_rule_sections.dart';
import '../../../features/library/state/document_resolver_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import 'document_failure_view.dart';
import 'document_highlight_target.dart';
import 'markdown_reader_formatter.dart';

class MarkdownDocumentScreen extends ConsumerWidget {
  const MarkdownDocumentScreen({
    super.key,
    required this.remotePath,
    required this.title,
    this.target,
    this.verifiedBytes,
    this.onCollapse,
  });

  final String remotePath, title;
  final List<int>? verifiedBytes;
  final DocumentHighlightTarget? target;
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);
    final copy = ref.read(appSettingsProvider.notifier).copy;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: <Widget>[
          if (onCollapse case final VoidCallback collapse)
            IconButton(
              tooltip: copy.localized('退出全屏', 'Exit full screen'),
              icon: const Icon(Icons.close_fullscreen_rounded),
              onPressed: collapse,
            ),
        ],
      ),
      backgroundColor: AppPalette.of(context).pageBackground,
      body: MarkdownDocumentBody(
        remotePath: remotePath,
        verifiedBytes: verifiedBytes,
        title: title,
        target: target,
        onBack: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}

class MarkdownDocumentBody extends ConsumerStatefulWidget {
  const MarkdownDocumentBody({
    super.key,
    required this.remotePath,
    required this.title,
    this.target,
    this.verifiedBytes,
    this.onBack,
    this.inline = false,
    this.scrollController,
  });

  final String remotePath, title;
  final List<int>? verifiedBytes;
  final DocumentHighlightTarget? target;
  final VoidCallback? onBack;
  final bool inline;
  final ScrollController? scrollController;

  @override
  ConsumerState<MarkdownDocumentBody> createState() =>
      _MarkdownDocumentBodyState();
}

class _MarkdownDocumentBodyState extends ConsumerState<MarkdownDocumentBody> {
  late Future<String?> _contentFuture;
  final _anchor = GlobalKey();
  String? _parsedText;
  late List<MarkdownRuleSection> _sections;
  var _highlighted = <int>{};
  bool _located = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MarkdownDocumentBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.remotePath != widget.remotePath) {
      _load();
    } else if (oldWidget.target != widget.target) {
      _parsedText = null;
      _located = false;
    }
  }

  void _load() {
    _parsedText = null;
    _located = false;
    _contentFuture = widget.verifiedBytes != null
        ? Future.value(utf8.decode(widget.verifiedBytes!))
        : ref
              .read(documentResolverProvider)
              .loadMarkdownDocument(widget.remotePath);
  }

  void _scrollToHighlight() {
    if (_anchor.currentContext case final context?) {
      Scrollable.ensureVisible(context, alignment: .14);
    }
  }

  Future<void> _openLink(String? href) async {
    final Uri? uri = AssistantCitationLink.parse(href);
    if (uri == null) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // System browser handler may be unavailable.
    }
    if (!mounted) return;
    final copy = ref.read(appSettingsProvider.notifier).copy;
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

  void _parse(String markdown) {
    if (_parsedText == markdown) return;
    _parsedText = markdown;
    final target = widget.target;
    _sections = target?.hasMarkdownAnchor == true
        ? splitMarkdownRuleSections(markdown)
        : [(section: null, lineStart: 1, lineEnd: 1, text: markdown)];
    _highlighted = {};
    if (target == null) return;
    String normalize(String? text) =>
        (text ?? '').toLowerCase().replaceAll(RegExp(r'[\s#*`_]+'), '').trim();
    final section = normalize(target.section);
    final quote = normalize(target.quote);
    final start = target.lineStart;
    if (start != null && start > 0) {
      final end = target.lineEnd ?? start;
      _highlighted = {
        for (final (index, block) in _sections.indexed)
          if (block.lineStart <= end && block.lineEnd >= start) index,
      };
    }
    if (_highlighted.isEmpty && section.isNotEmpty) {
      _highlighted = {
        for (final (index, block) in _sections.indexed)
          if (normalize(block.section) == section ||
              normalize(block.section?.split(' > ').last) == section)
            index,
      };
    }
    if (_highlighted.isEmpty && quote.isNotEmpty) {
      for (final (index, block) in _sections.indexed) {
        if (normalize(block.text).contains(quote)) {
          _highlighted.add(index);
          break;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);

    final palette = AppPalette.of(context);
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final cardTextColor = palette.textPrimary;
    final secondaryTextColor = cardTextColor.withValues(alpha: .82);
    final styleSheet = MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: Theme.of(context).textTheme.bodyLarge?.copyWith(color: cardTextColor),
      h1: Theme.of(
        context,
      ).textTheme.titleLarge?.copyWith(color: cardTextColor),
      h2: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(color: cardTextColor),
      h3: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(color: cardTextColor),
      code: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: secondaryTextColor),
      blockquote: Theme.of(
        context,
      ).textTheme.bodyLarge?.copyWith(color: secondaryTextColor),
      strong: TextStyle(color: cardTextColor, fontWeight: FontWeight.w800),
      em: TextStyle(color: secondaryTextColor),
      listBullet: Theme.of(
        context,
      ).textTheme.bodyLarge?.copyWith(color: cardTextColor),
      a: TextStyle(color: palette.primary, decorationColor: palette.primary),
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
          top: BorderSide(color: cardTextColor.withValues(alpha: 0.12)),
        ),
      ),
      tableHead: TextStyle(color: cardTextColor, fontWeight: FontWeight.w800),
      tableBody: TextStyle(color: cardTextColor),
      tableBorder: TableBorder.all(
        color: cardTextColor.withValues(alpha: 0.14),
      ),
      tableCellsDecoration: BoxDecoration(
        color: palette.inputSurface.withValues(alpha: 0.18),
      ),
      tableColumnWidth: const FlexColumnWidth(),
      checkbox: TextStyle(color: cardTextColor),
    );
    return FutureBuilder<String?>(
      future: _contentFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return widget.inline
              ? const Align(
                  alignment: Alignment.topCenter,
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : const Center(child: CircularProgressIndicator());
        }
        final content = snapshot.data;
        if (snapshot.hasError || content == null || content.trim().isEmpty) {
          return DocumentFailureView(
            copy: copy,
            title: widget.title,
            kind: DocumentFailureKind.load,
            onRetry: () => setState(_load),
            onBack: widget.onBack ?? () {},
          );
        }
        _parse(content);
        final found = _highlighted.firstOrNull;
        if (found != null && !_located) {
          _located = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scrollToHighlight();
          });
        }
        return Column(
          children: [
            if (found != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _sections[found].section ??
                            copy.localized('已定位规则依据', 'Located rule reference'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: _scrollToHighlight,
                      child: Text(copy.localized('回到高亮处', 'Back to highlight')),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: ListView(
                controller: widget.scrollController,
                padding: EdgeInsets.all(widget.inline ? 10 : 18),
                children: [
                  Card(
                    color: palette.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(widget.inline ? 12 : 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (index, section) in _sections.indexed)
                            Padding(
                              padding: EdgeInsets.only(
                                bottom: _sections.length > 1 ? 12 : 0,
                              ),
                              child: _highlighted.contains(index)
                                  ? KeyedSubtree(
                                      key: index == found ? _anchor : null,
                                      child: Container(
                                        key: ValueKey(
                                          'markdown-highlight-${section.lineStart}',
                                        ),
                                        padding: const EdgeInsets.all(9),
                                        decoration: BoxDecoration(
                                          color: palette.primary.withValues(
                                            alpha:
                                                Theme.of(context).brightness ==
                                                    Brightness.dark
                                                ? .16
                                                : .10,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        foregroundDecoration: BoxDecoration(
                                          border: Border(
                                            left: BorderSide(
                                              color: palette.primary,
                                              width: 3,
                                            ),
                                          ),
                                        ),
                                        child: MarkdownBody(
                                          data: formatRuleMarkdownForReader(
                                            section.text,
                                            isChinese: copy.isChinese,
                                          ),
                                          selectable: true,
                                          styleSheet: styleSheet,
                                          onTapLink: (_, href, _) =>
                                              unawaited(_openLink(href)),
                                        ),
                                      ),
                                    )
                                  : MarkdownBody(
                                      data: formatRuleMarkdownForReader(
                                        section.text,
                                        isChinese: copy.isChinese,
                                      ),
                                      selectable: true,
                                      styleSheet: styleSheet,
                                      onTapLink: (_, href, _) =>
                                          unawaited(_openLink(href)),
                                    ),
                            ),
                        ],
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
