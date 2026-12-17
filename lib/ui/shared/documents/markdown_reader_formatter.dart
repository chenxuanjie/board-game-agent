import 'dart:convert';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show AssistantCitationLink;

final RegExp _metaCommentPattern = RegExp(
  r'\s*<!--\s*(?:id:|p\.\d+)[^>]*-->',
  caseSensitive: false,
);

final RegExp _alertHeaderPattern = RegExp(
  r'^>\s*\[!(CONFLICT|DIFF|OVERRIDE)\b[^\]]*\]\s*(.*)$',
);

/// Transforms v3.9 library rule/FAQ Markdown for end-user reading:
/// - Converts fenced ` ```evidence ` blocks into clean source links (never
///   leaking raw JSON metadata or verbatim `quote` excerpts).
/// - Strips internal `<!-- id: ... -->` / `<!-- p.N ... -->` metadata comments
///   outside normal code fences.
/// - Rewrites `[!CONFLICT]` / `[!DIFF]` / `[!OVERRIDE]` callout headers into
///   readable localized titles.
///
/// Ordinary Markdown documents and non-evidence code fences pass through
/// unchanged.
String formatRuleMarkdownForReader(
  String markdown, {
  required bool isChinese,
}) {
  if (markdown.isEmpty) return markdown;
  final List<String> lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final List<String> out = <String>[];

  bool inNormalFence = false;
  String? normalFenceChar;
  int normalFenceLength = 0;

  bool inEvidenceFence = false;
  String? evidenceFenceChar;
  int evidenceFenceLength = 0;
  final List<String> evidenceLines = <String>[];

  for (final String line in lines) {
    final String trimmedLeft = line.trimLeft();

    if (inEvidenceFence) {
      if (_isClosingFence(trimmedLeft, evidenceFenceChar!, evidenceFenceLength)) {
        final List<String> rendered = _formatEvidenceLines(
          evidenceLines,
          isChinese: isChinese,
        );
        if (rendered.isNotEmpty) {
          if (out.isNotEmpty && out.last.trim().isNotEmpty) {
            out.add('');
          }
          out.addAll(rendered);
        } else if (out.isNotEmpty && out.last.trim().isEmpty) {
          out.removeLast();
        }
        evidenceLines.clear();
        inEvidenceFence = false;
        evidenceFenceChar = null;
        evidenceFenceLength = 0;
      } else {
        evidenceLines.add(line);
      }
      continue;
    }

    if (inNormalFence) {
      out.add(line);
      if (_isClosingFence(trimmedLeft, normalFenceChar!, normalFenceLength)) {
        inNormalFence = false;
        normalFenceChar = null;
        normalFenceLength = 0;
      }
      continue;
    }

    final ({String char, int length, String info})? fence = _parseOpeningFence(
      trimmedLeft,
    );
    if (fence != null) {
      if (fence.info.toLowerCase() == 'evidence') {
        inEvidenceFence = true;
        evidenceFenceChar = fence.char;
        evidenceFenceLength = fence.length;
        evidenceLines.clear();
      } else {
        inNormalFence = true;
        normalFenceChar = fence.char;
        normalFenceLength = fence.length;
        out.add(line);
      }
      continue;
    }

    final RegExpMatch? alert = _alertHeaderPattern.firstMatch(line);
    if (alert != null) {
      final String kind = alert.group(1)!;
      final String rest = (alert.group(2) ?? '').trim();
      final String label = switch (kind) {
        'CONFLICT' => isChinese ? '规则冲突' : 'Rule Conflict',
        'DIFF' => isChinese ? '印次差异' : 'Printing Difference',
        'OVERRIDE' => isChinese ? '扩展覆盖' : 'Expansion Override',
        _ => kind,
      };
      out.add(rest.isEmpty ? '> **$label**' : '> **$label**：$rest');
      continue;
    }

    out.add(line.replaceAll(_metaCommentPattern, '').trimRight());
  }

  if (inEvidenceFence && evidenceLines.isNotEmpty) {
    out.addAll(_formatEvidenceLines(evidenceLines, isChinese: isChinese));
  }

  return out.join('\n').trimRight();
}

({String char, int length, String info})? _parseOpeningFence(String trimmed) {
  if (trimmed.length < 3) return null;
  final String first = trimmed[0];
  if (first != '`' && first != '~') return null;
  int len = 0;
  while (len < trimmed.length && trimmed[len] == first) {
    len++;
  }
  if (len < 3) return null;
  final String info = trimmed.substring(len).trim();
  if (first == '`' && info.contains('`')) return null;
  return (char: first, length: len, info: info);
}

bool _isClosingFence(String trimmed, String fenceChar, int minLength) {
  if (trimmed.length < minLength || !trimmed.startsWith(fenceChar)) {
    return false;
  }
  int len = 0;
  while (len < trimmed.length && trimmed[len] == fenceChar) {
    len++;
  }
  return len >= minLength && trimmed.substring(len).trim().isEmpty;
}

List<String> _formatEvidenceLines(
  List<String> rawLines, {
  required bool isChinese,
}) {
  final List<String> formatted = <String>[];
  final Set<String> seen = <String>{};

  for (final String rawLine in rawLines) {
    String item = rawLine.trim();
    if (item.isEmpty) continue;
    if (item.startsWith('-')) {
      item = item.substring(1).trim();
    }
    if (!item.startsWith('{') || !item.endsWith('}')) continue;

    final Map<String, Object?>? parsed = _parseEvidenceObject(item);
    if (parsed == null) continue;

    final String kind = _str(parsed['kind']);
    final String authority = _authorityLabel(
      _str(parsed['authority']),
      isChinese: isChinese,
    );
    final String suffix = authority.isEmpty
        ? ''
        : (isChinese ? '（$authority）' : ' ($authority)');

    if (kind == 'web_page' || kind == 'web_post') {
      final String linkRaw = _str(parsed['permalink']);
      final Uri? uri = AssistantCitationLink.parse(linkRaw);
      if (uri == null) continue;
      final String title = _escapeLinkText(
        _str(parsed['title']).isNotEmpty ? _str(parsed['title']) : uri.host,
      );
      final String key = 'web:${uri.toString()}';
      if (!seen.add(key)) continue;
      final String prefix = isChinese ? '参考来源：' : 'Source: ';
      formatted.add('> $prefix[$title](${uri.toString()})$suffix');
      continue;
    }

    if (kind == 'pdf') {
      final int? start = _int(parsed['page_start']);
      final int? end = _int(parsed['page_end']);
      final String ruleset = _str(parsed['ruleset_id']);
      final String pageText = start == null
          ? ''
          : (end != null && end > start
                ? (isChinese ? '第 $start–$end 页' : 'pp. $start–$end')
                : (isChinese ? '第 $start 页' : 'p. $start'));
      if (pageText.isEmpty && ruleset.isEmpty) continue;
      final String key = 'pdf:$ruleset:$pageText';
      if (!seen.add(key)) continue;
      final String docLabel = ruleset.isNotEmpty
          ? (isChinese ? '规则原件 $ruleset' : 'Rulebook $ruleset')
          : (isChinese ? '规则原件' : 'Rulebook');
      final String detail = pageText.isEmpty ? docLabel : '$docLabel · $pageText';
      final String prefix = isChinese ? '参考来源：' : 'Source: ';
      formatted.add('> $prefix$detail$suffix');
    }
  }

  return formatted;
}

Map<String, Object?>? _parseEvidenceObject(String raw) {
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.map(
        (Object? key, Object? value) => MapEntry(key.toString(), value),
      );
    }
  } on FormatException {
    // Fall back to lightweight extraction for unquoted YAML flow maps.
  }

  String? extractField(String name) {
    final RegExp quoted = RegExp(
      '(?:^|[,{\\s])$name\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"',
    );
    final RegExpMatch? qMatch = quoted.firstMatch(raw);
    if (qMatch != null) {
      return qMatch.group(1)!.replaceAll(r'\"', '"');
    }
    final RegExp bare = RegExp('(?:^|[,{\\s])$name\\s*:\\s*([^,}\\s]+)');
    final RegExpMatch? bMatch = bare.firstMatch(raw);
    return bMatch?.group(1)?.trim();
  }

  final String? kind = extractField('kind');
  if (kind == null || kind.isEmpty) return null;
  return <String, Object?>{
    'kind': kind,
    'permalink': extractField('permalink'),
    'title': extractField('title'),
    'authority': extractField('authority'),
    'ruleset_id': extractField('ruleset_id'),
    'page_start': int.tryParse(extractField('page_start') ?? ''),
    'page_end': int.tryParse(extractField('page_end') ?? ''),
  };
}

String _str(Object? value) => value is String ? value.trim() : '';

int? _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _authorityLabel(String authority, {required bool isChinese}) =>
    switch (authority.toLowerCase()) {
      'official' => isChinese ? '官方' : 'Official',
      'designer_ruling' => isChinese ? '设计师/发行方裁定' : 'Designer/Publisher',
      'community' => isChinese ? '社区' : 'Community',
      _ => '',
    };

String _escapeLinkText(String text) =>
    text.replaceAll('[', r'\[').replaceAll(']', r'\]');
