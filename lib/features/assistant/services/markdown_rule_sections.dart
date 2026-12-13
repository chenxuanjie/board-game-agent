/// Line locations refer to the original Markdown, using one-based indices.
typedef MarkdownRuleSection = ({
  String? section,
  int lineStart,
  int lineEnd,
  String text,
});

List<MarkdownRuleSection> splitMarkdownRuleSections(
  String markdown, {
  int maxChars = 2400,
}) {
  final lines = markdown.split(RegExp(r'\r\n?|\n'));
  final headings = <int, String>{};
  final sections = <MarkdownRuleSection>[];
  final heading = RegExp(r'^ {0,3}(#{1,6})[ \t]+(.+?)\s*#*\s*$');
  final fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
  String? openFence;
  int start = 0;
  int chars = 0;
  int? paragraphEnd;

  void add(int end) {
    while (start < end && lines[start].trim().isEmpty) {
      start++;
    }
    while (end > start && lines[end - 1].trim().isEmpty) {
      end--;
    }
    if (start < end) {
      sections.add((
        section: headings.isEmpty ? null : headings.values.join(' > '),
        lineStart: start + 1,
        lineEnd: end,
        text: lines.getRange(start, end).join('\n'),
      ));
    }
  }

  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    final marker = fence.firstMatch(line)?.group(1);
    final title = openFence == null ? heading.firstMatch(line) : null;
    if (title != null) {
      add(index);
      final level = title.group(1)!.length;
      headings.removeWhere((key, _) => key >= level);
      headings[level] = title.group(2)!.trim();
      start = index;
      chars = 0;
      paragraphEnd = null;
    } else if (openFence == null &&
        chars + line.length > maxChars &&
        index > start) {
      // Keep paragraphs, tables and fenced code together where possible.
      final end = paragraphEnd ?? index;
      add(end);
      start = end;
      chars = lines
          .getRange(start, index)
          .fold(0, (sum, line) => sum + line.length + 1);
      paragraphEnd = null;
    }
    if (marker != null) {
      if (openFence == null) {
        openFence = marker;
      } else if (marker.startsWith(openFence) &&
          line.trim().replaceFirst(marker, '').trim().isEmpty) {
        openFence = null;
      }
    }
    if (openFence == null && line.trim().isEmpty) paragraphEnd = index + 1;
    chars += line.length + 1;
  }
  add(lines.length);
  return sections;
}
