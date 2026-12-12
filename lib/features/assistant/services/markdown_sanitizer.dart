import 'package:markdown/markdown.dart' as md;

import '../../../core/localization/app_language.dart';

abstract final class MarkdownSanitizer {
  static String toSpeechPlainText(
    String input, {
    AppLanguage language = AppLanguage.zhHans,
  }) {
    final document = md.Document(
      extensionSet: _speechSyntax,
      encodeHtml: false,
    );
    return _SpeechText(language).render(document.parse(input));
  }

  // GFM autolinks can absorb a Chinese sentence, including emphasis after a
  // full-width comma. Keep bare URLs in text until we can filter them safely.
  static final _speechSyntax = md.ExtensionSet(
    md.ExtensionSet.gitHubFlavored.blockSyntaxes,
    md.ExtensionSet.gitHubFlavored.inlineSyntaxes
        .where((syntax) => syntax is! md.AutolinkExtensionSyntax)
        .toList(),
  );
}

class _SpeechText {
  _SpeechText(AppLanguage language) : _chinese = language == AppLanguage.zhHans;

  final bool _chinese;
  static final _html = md.InlineHtmlSyntax().pattern;
  static final _silentHtml = RegExp(
    r'<(script|style|pre)\b[^>]*>.*?</\1\s*>',
    caseSensitive: false,
    dotAll: true,
  );
  static final _breakTag = RegExp(
    r'^<br\b|^</(?:p|div|li)>',
    caseSensitive: false,
  );
  static final _url = RegExp(
    r'(?:https?://|ftp://|www\.)[^\s<>，。！？；、：）】]*[^\s<>，。！？；、：）】.,!?;:]',
    caseSensitive: false,
  );
  static final _space = RegExp(r'\s+');
  static final _beforePunctuation = RegExp(r' +(?=[，。！？；、：,.!?;:])');
  static final _onlyPunctuation = RegExp(r'^[，。！？；、：,.!?;:… ]+$');
  static final _punctuation = RegExp(r'[。！？；：.!?;:…]$');

  String render(List<md.Node> nodes) {
    final stop = _chinese ? '。' : '.';
    final sentences = _children(nodes)
        .split('\n')
        .map(
          (line) => line
              .trim()
              .replaceAll(_space, ' ')
              .replaceAll(_beforePunctuation, ''),
        )
        .where((line) => line.isNotEmpty && !_onlyPunctuation.hasMatch(line))
        .map((line) => _punctuation.hasMatch(line) ? line : '$line$stop');
    return sentences.join(_chinese ? '' : ' ');
  }

  String _children(List<md.Node> nodes) => nodes.map(_node).join();

  String _text(String text) {
    // A soft line wrap is not a sentence boundary.
    text = text.replaceAll('\n', ' ');
    // Raw HTML blocks and inline tags are text nodes in package:markdown.
    if (text.contains('<')) {
      text = text
          .replaceAll(_silentHtml, ' ')
          .replaceAllMapped(
            _html,
            (match) => _breakTag.hasMatch(match[0]!) ? '\n' : '',
          );
    }
    return text.replaceAll(_url, '');
  }

  String _node(md.Node node) {
    if (node is! md.Element) return _text(node.textContent);
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'pre':
      case 'del':
      case 'section': // GFM footnote definitions
      case 'sup': // GFM footnote references
        return '';
      case 'code':
        return node.textContent;
      case 'img':
        return _text(node.attributes['alt'] ?? '');
      case 'br':
      case 'hr':
        return '\n';
      case 'ol':
      case 'ul':
        return _list(node, children);
      case 'table':
        return _table(children);
      case 'p':
      case 'blockquote':
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        return '\n${_children(children)}\n';
      default:
        // Links, emphasis and tight list items keep their inline text.
        return _children(children);
    }
  }

  String _list(md.Element list, List<md.Node> children) {
    final start = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final items = <String>[];
    for (final (index, item) in children.indexed) {
      final body = _node(item).trim();
      if (body.isEmpty) continue;
      if (list.tag == 'ol') {
        final step = start + index;
        items.add(_chinese ? '第$step步，$body' : 'Step $step, $body');
      } else {
        items.add(body);
      }
    }
    return '\n${items.join('\n')}\n';
  }

  String _table(List<md.Node> sections) {
    final headers = <String>[];
    final rows = <String>[];
    for (final section in sections.whereType<md.Element>()) {
      for (final row in section.children!.whereType<md.Element>()) {
        final fields = <String>[];
        for (final (index, cell) in row.children!.indexed) {
          final value = _node(cell).trim();
          if (section.tag == 'thead') {
            headers.add(value);
          } else if (value.isNotEmpty) {
            final label = headers[index];
            fields.add(label.isEmpty ? value : '$label $value');
          }
        }
        if (fields.isNotEmpty) rows.add(fields.join(_chinese ? '，' : ', '));
      }
    }
    return '\n${rows.join('\n')}\n';
  }
}
