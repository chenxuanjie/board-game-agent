import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../features/library/models/structured_faq.dart';

/// Lossless, safety-constrained Markdown renderer tailored to the editorial FAQ
/// capsule layout:
/// - Opening paragraph is visually emphasized like a rule conclusion (`lead`).
/// - Unordered lists render with coral-gradient circular bullets.
/// - Ordered lists, trailing caveats, bold emphasis, and inline code all render
///   in exact order without dropping content.
/// - Inline links are strictly validated through [parseSafeHttpsUri]; unsafe
///   schemes, credentials, raw HTML, and images degrade safely to plain text.
class FaqMarkdownBody extends StatefulWidget {
  const FaqMarkdownBody({
    super.key,
    required this.markdown,
    required this.leadColor,
    required this.bodyColor,
    required this.accentColor,
    required this.accentGradientEnd,
    required this.codeBackground,
    required this.onOpenUrl,
  });

  final String markdown;
  final Color leadColor;
  final Color bodyColor;
  final Color accentColor;
  final Color accentGradientEnd;
  final Color codeBackground;
  final ValueChanged<Uri> onOpenUrl;

  @override
  State<FaqMarkdownBody> createState() => _FaqMarkdownBodyState();
}

class _FaqMarkdownBodyState extends State<FaqMarkdownBody> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FaqMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.markdown != widget.markdown) {
      _disposeRecognizers();
    }
  }

  void _disposeRecognizers() {
    for (final TapGestureRecognizer recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final List<_FaqMdBlock> blocks = _parseBlocks(widget.markdown);
    if (blocks.isEmpty) return const SizedBox.shrink();

    final TextStyle leadStyle = TextStyle(
      fontSize: 14.5,
      height: 1.78,
      fontWeight: FontWeight.w500,
      color: widget.leadColor,
    );
    final TextStyle bodyStyle = TextStyle(
      fontSize: 13.5,
      height: 1.72,
      fontWeight: FontWeight.w400,
      color: widget.bodyColor,
    );

    final List<Widget> children = <Widget>[];
    for (int i = 0; i < blocks.length; i++) {
      final _FaqMdBlock block = blocks[i];
      if (i > 0) {
        children.add(const SizedBox(height: 12));
      }
      switch (block) {
        case _FaqParagraphBlock(:final String text):
          final bool isLead = i == 0;
          final TextStyle baseStyle = isLead ? leadStyle : bodyStyle;
          children.add(
            Text.rich(
              TextSpan(
                style: baseStyle,
                children: _parseInlineSpans(text, baseStyle),
              ),
            ),
          );
        case _FaqBulletListBlock(:final List<String> items):
          children.add(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int idx = 0; idx < items.length; idx++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: idx == items.length - 1 ? 0 : 9,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.only(top: 10, right: 12),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: <Color>[
                                widget.accentColor,
                                widget.accentGradientEnd,
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              style: bodyStyle,
                              children: _parseInlineSpans(
                                items[idx],
                                bodyStyle,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        case _FaqOrderedListBlock(:final List<({String marker, String text})> items):
          children.add(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int idx = 0; idx < items.length; idx++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: idx == items.length - 1 ? 0 : 9,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 1, right: 9),
                          child: Text(
                            '${items[idx].marker}.',
                            style: bodyStyle.copyWith(
                              color: widget.accentColor,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              style: bodyStyle,
                              children: _parseInlineSpans(
                                items[idx].text,
                                bodyStyle,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  List<InlineSpan> _parseInlineSpans(String input, TextStyle baseStyle) {
    final List<InlineSpan> spans = <InlineSpan>[];
    final RegExp tokenPattern = RegExp(
      r'!\[([^\]]*)\]\(([^)]*)\)|\[([^\]]+)\]\(([^)]*)\)|\*\*([^*]+)\*\*|`([^`]+)`',
    );
    int cursor = 0;
    for (final RegExpMatch match in tokenPattern.allMatches(input)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: input.substring(cursor, match.start)));
      }
      if (match.group(1) != null) {
        // Markdown images are never fetched or embedded inside FAQ bodies.
        final String alt = match.group(1)!.trim();
        if (alt.isNotEmpty) {
          spans.add(TextSpan(text: alt));
        }
      } else if (match.group(3) != null) {
        final String label = match.group(3)!;
        final String rawUrl = match.group(4) ?? '';
        final Uri? safeUri = parseSafeHttpsUri(rawUrl);
        if (safeUri != null) {
          final TapGestureRecognizer recognizer = TapGestureRecognizer()
            ..onTap = () => widget.onOpenUrl(safeUri);
          _recognizers.add(recognizer);
          spans.add(
            TextSpan(
              text: label,
              recognizer: recognizer,
              style: baseStyle.copyWith(
                color: widget.accentColor,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: widget.accentColor.withValues(alpha: 0.45),
              ),
            ),
          );
        } else {
          spans.add(TextSpan(text: label));
        }
      } else if (match.group(5) != null) {
        spans.add(
          TextSpan(
            text: match.group(5),
            style: baseStyle.copyWith(
              color: widget.leadColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      } else if (match.group(6) != null) {
        spans.add(
          TextSpan(
            text: ' ${match.group(6)} ',
            style: baseStyle.copyWith(
              fontSize: (baseStyle.fontSize ?? 14.5) - 1,
              fontWeight: FontWeight.w600,
              color: widget.leadColor,
              backgroundColor: widget.codeBackground,
            ),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < input.length) {
      spans.add(TextSpan(text: input.substring(cursor)));
    }
    return spans;
  }
}

sealed class _FaqMdBlock {
  const _FaqMdBlock();
}

final class _FaqParagraphBlock extends _FaqMdBlock {
  const _FaqParagraphBlock(this.text);
  final String text;
}

final class _FaqBulletListBlock extends _FaqMdBlock {
  const _FaqBulletListBlock(this.items);
  final List<String> items;
}

final class _FaqOrderedListBlock extends _FaqMdBlock {
  const _FaqOrderedListBlock(this.items);
  final List<({String marker, String text})> items;
}

final RegExp _bulletLine = RegExp(r'^\s*(?:[-*+•])\s+(.*)$');
final RegExp _orderedLine = RegExp(r'^\s*(\d+)[.)]\s+(.*)$');
final RegExp _blockquotePrefix = RegExp(r'^\s*>\s?');

List<_FaqMdBlock> _parseBlocks(String raw) {
  final List<String> lines = raw.replaceAll('\r\n', '\n').split('\n');
  final List<_FaqMdBlock> blocks = <_FaqMdBlock>[];
  final List<String> paragraphLines = <String>[];
  final List<String> bulletItems = <String>[];
  final List<({String marker, String text})> orderedItems =
      <({String marker, String text})>[];

  void flushParagraph() {
    if (paragraphLines.isEmpty) return;
    final String joined = paragraphLines.join('\n').trim();
    if (joined.isNotEmpty) {
      blocks.add(_FaqParagraphBlock(joined));
    }
    paragraphLines.clear();
  }

  void flushBullets() {
    if (bulletItems.isEmpty) return;
    blocks.add(_FaqBulletListBlock(List<String>.unmodifiable(bulletItems)));
    bulletItems.clear();
  }

  void flushOrdered() {
    if (orderedItems.isEmpty) return;
    blocks.add(
      _FaqOrderedListBlock(
        List<({String marker, String text})>.unmodifiable(orderedItems),
      ),
    );
    orderedItems.clear();
  }

  for (final String rawLine in lines) {
    final String line = rawLine.replaceFirst(_blockquotePrefix, '').trimRight();
    final String trimmed = line.trim();
    if (trimmed.isEmpty) {
      flushParagraph();
      flushBullets();
      flushOrdered();
      continue;
    }

    final RegExpMatch? bullet = _bulletLine.firstMatch(line);
    if (bullet != null) {
      flushParagraph();
      flushOrdered();
      final String item = bullet.group(1)?.trim() ?? '';
      if (item.isNotEmpty) bulletItems.add(item);
      continue;
    }

    final RegExpMatch? ordered = _orderedLine.firstMatch(line);
    if (ordered != null) {
      flushParagraph();
      flushBullets();
      final String marker = ordered.group(1) ?? '1';
      final String item = ordered.group(2)?.trim() ?? '';
      if (item.isNotEmpty) orderedItems.add((marker: marker, text: item));
      continue;
    }

    flushBullets();
    flushOrdered();
    paragraphLines.add(trimmed);
  }

  flushParagraph();
  flushBullets();
  flushOrdered();
  return blocks;
}
