/// Strips internal citation protocol markers from assistant text while
/// preserving normal brackets, Markdown links, inline code, fenced code blocks,
/// user input, and surrounding punctuation.
///
/// Recognized internal markers:
/// 1. Private-Use-Area `cite` clusters emitted by Responses/tool models, e.g.
///    `\uE200cite\uE202E9f3a1b2c4d01\uE201` or
///    `\uE200cite\uE202turn0search0\uE202turn0search2\uE201`.
/// 2. Double-bracket evidence ID lists, e.g. `[[E01]]`, `[[E9f3a1b2c4d01, E9f3a1b2c4d02]]`,
///    `[[W01]]`, `[[cite:E01]]`.
/// 3. Strict single-bracket system evidence ID lists not followed by `(`, `[`,
///    or `:`, e.g. `[E01]`, `[E9f3a1b2c4d01]`, `[E01, E02]`, `[W01]`,
///    `[turn0search0]`, `[cite:E01]`.
///
/// The streaming [CitationTextSanitizerBuffer] uses a bounded tail buffer so
/// markers split across arbitrary delta boundaries yield the exact same result
/// as full-text [sanitizeAssistantCitationText].
library;

const int _maxPendingMarkerLength = 128;

final RegExp _evidenceIdTokenPattern = RegExp(
  r'^(?:E(?:[0-9a-fA-F]{10})?\d{1,3}|W\d{1,3}|ev_[A-Za-z0-9_-]{1,32}|turn\d+(?:search|view|news|file)\d+)$',
);

final RegExp _puaCiteCompletePattern = RegExp(
  r'^(?:\uE200\s*cite(?:[\uE202\s,;、]+[A-Za-z0-9_.:/-]{1,64})*\s*\uE201|[\uE000-\uF8FF]\s*cite(?:[\uE000-\uF8FF\s,;、]+[A-Za-z0-9_.:/-]{1,64})+\s*[\uE000-\uE201\uE203-\uF8FF])$',
  caseSensitive: false,
);

final RegExp _puaCitePrefixPattern = RegExp(
  r'^[\uE000-\uF8FF](?:\s*(?:c(?:i(?:t(?:e(?:[\uE000-\uF8FF\s,;、]+[A-Za-z0-9_.:/-]{0,64})*\s*)?)?)?)?)?$',
  caseSensitive: false,
);

final RegExp _puaTruncatedTailPattern = RegExp(
  r'^[\uE000-\uF8FF]\s*cite(?:[\uE000-\uF8FF\s,;、]+[A-Za-z0-9_.:/-]{0,64})*\s*$',
  caseSensitive: false,
);

final RegExp _puaControlStartPattern = RegExp(
  r'^[\uE200-\uE20F](?:\s*c(?:i(?:t(?:e)?)?)?)?$',
  caseSensitive: false,
);

final RegExp _doubleBracketCompletePattern = RegExp(
  r'^\[\[\s*(?:cite\s*:\s*)?(?:E(?:[0-9a-fA-F]{10})?\d{1,3}|W\d{1,3}|ev_[A-Za-z0-9_-]{1,32}|turn\d+(?:search|view|news|file)\d+)(?:\s*[,;、]\s*(?:E(?:[0-9a-fA-F]{10})?\d{1,3}|W\d{1,3}|ev_[A-Za-z0-9_-]{1,32}|turn\d+(?:search|view|news|file)\d+))*\s*\]\]$',
);

final RegExp _singleBracketCompletePattern = RegExp(
  r'^\[\s*(?:cite\s*:\s*)?(?:E(?:[0-9a-fA-F]{10})?\d{1,3}|W\d{1,3}|ev_[A-Za-z0-9_-]{1,32}|turn\d+(?:search|view|news|file)\d+)(?:\s*[,;、]\s*(?:E(?:[0-9a-fA-F]{10})?\d{1,3}|W\d{1,3}|ev_[A-Za-z0-9_-]{1,32}|turn\d+(?:search|view|news|file)\d+))*\s*\]$',
);

final RegExp _bracketPrefixAllowedBody = RegExp(
  r'^\[(?:\[)?\s*(?:c(?:i(?:t(?:e(?:\s*:\s*)?)?)?)?)?[A-Za-z0-9_,;、:\-\s]*\]?$',
);

bool _isPua(int codeUnit) => codeUnit >= 0xE000 && codeUnit <= 0xF8FF;

bool _isHorizontalSpace(int codeUnit) => codeUnit == 0x20 || codeUnit == 0x09;

bool _isTerminalPunctuation(int codeUnit) {
  switch (codeUnit) {
    case 0x2E: // .
    case 0x2C: // ,
    case 0x3B: // ;
    case 0x3A: // :
    case 0x21: // !
    case 0x3F: // ?
    case 0x29: // )
    case 0x3002: // 。
    case 0xFF0C: // ，
    case 0x3001: // 、
    case 0xFF1B: // ；
    case 0xFF1A: // ：
    case 0xFF01: // ！
    case 0xFF1F: // ？
    case 0xFF09: // ）
    case 0x300B: // 》
    case 0x300D: // 」
    case 0x300F: // 』
    case 0x201D: // ”
      return true;
    default:
      return false;
  }
}

bool _isBracketMarkerPrefix(String candidate) {
  if (candidate.isEmpty || candidate.length > _maxPendingMarkerLength) {
    return false;
  }
  if (!candidate.startsWith('[')) return false;
  if (!_bracketPrefixAllowedBody.hasMatch(candidate)) return false;
  final bool isDouble = candidate.startsWith('[[');
  String inner = candidate.substring(isDouble ? 2 : 1);
  if (inner.endsWith(']')) {
    if (!isDouble) return false;
    // `[[E01]` waiting for the second `]`.
    inner = inner.substring(0, inner.length - 1);
    return _isValidEvidenceList(inner);
  }
  inner = inner.trimLeft();
  if (inner.isEmpty) return true;
  if ('cite:'.startsWith(inner) ||
      (inner.startsWith('cite') &&
          RegExp(r'^cite\s*:?\s*$').hasMatch(inner))) {
    return true;
  }
  if (inner.startsWith('cite')) {
    final Match? prefix = RegExp(r'^cite\s*:\s*').firstMatch(inner);
    if (prefix == null) return false;
    inner = inner.substring(prefix.end);
    if (inner.isEmpty) return true;
  }
  final List<String> parts = inner.split(RegExp(r'[,;、]'));
  for (int i = 0; i < parts.length - 1; i++) {
    if (!_evidenceIdTokenPattern.hasMatch(parts[i].trim())) return false;
  }
  final String tail = parts.last.trim();
  if (tail.isEmpty) return true;
  return _isEvidenceTokenPrefix(tail);
}

bool _isValidEvidenceList(String raw) {
  String inner = raw.trim();
  if (inner.isEmpty) return false;
  final Match? prefix = RegExp(r'^cite\s*:\s*').firstMatch(inner);
  if (prefix != null) {
    inner = inner.substring(prefix.end).trim();
  }
  if (inner.isEmpty) return false;
  for (final String part in inner.split(RegExp(r'[,;、]'))) {
    if (!_evidenceIdTokenPattern.hasMatch(part.trim())) return false;
  }
  return true;
}

bool _isEvidenceTokenPrefix(String token) {
  if (token.isEmpty || token.length > 40) return false;
  if (token.startsWith('E')) {
    if (token.length == 1) return true;
    final String rest = token.substring(1);
    if (RegExp(r'^\d{1,3}$').hasMatch(rest)) return true;
    if (RegExp(r'^[0-9a-fA-F]{1,10}$').hasMatch(rest)) return true;
    if (RegExp(r'^[0-9a-fA-F]{10}\d{1,3}$').hasMatch(rest)) return true;
    return false;
  }
  if (token.startsWith('W')) {
    return RegExp(r'^W\d{0,3}$').hasMatch(token);
  }
  if (token.startsWith('e')) {
    return 'ev_'.startsWith(token) ||
        RegExp(r'^ev_[A-Za-z0-9_-]{0,32}$').hasMatch(token);
  }
  if (token.startsWith('t')) {
    if ('turn'.startsWith(token)) return true;
    final Match? digits = RegExp(r'^turn(\d+)(.*)$').firstMatch(token);
    if (digits == null) return false;
    final String suffix = digits.group(2)!;
    if (suffix.isEmpty) return true;
    for (final String kind in const ['search', 'view', 'news', 'file']) {
      if (kind.startsWith(suffix)) return true;
      if (suffix.startsWith(kind)) {
        return RegExp(r'^\d*$').hasMatch(suffix.substring(kind.length));
      }
    }
    return false;
  }
  return false;
}

/// Sanitizes complete assistant text in a single pass. Idempotent.
String sanitizeAssistantCitationText(String input) {
  if (input.isEmpty) return input;
  final CitationTextSanitizerBuffer buffer = CitationTextSanitizerBuffer();
  final String head = buffer.add(input);
  final String tail = buffer.finish();
  if (head.isEmpty) return tail;
  if (tail.isEmpty) return head;
  return '$head$tail';
}

/// Streaming sanitizer with a bounded tail buffer that handles citation tokens
/// split across arbitrary delta boundaries without corrupting Markdown code
/// spans, fenced code blocks, links, or ordinary bracketed text.
final class CitationTextSanitizerBuffer {
  final StringBuffer _pending = StringBuffer();
  String _heldSpace = '';
  bool _hadNonSpaceBeforeHeldSpace = false;
  bool _removedSinceLastEmit = false;

  // Fenced code block state.
  bool _atLineStart = true;
  int _lineIndent = 0;
  int? _fenceChar;
  int _fenceLength = 0;
  final StringBuffer _fenceCandidate = StringBuffer();

  // Inline code span state.
  int _inlineCodeTicks = 0;
  int _tickRun = 0;
  bool _inlineCodePrevNewline = false;

  /// Consumes the next streamed chunk and returns the safe, sanitized text
  /// that can be emitted immediately.
  String add(String chunk) {
    if (chunk.isEmpty) return '';
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < chunk.length; i++) {
      _processCodeUnit(chunk.codeUnitAt(i), out);
    }
    return out.toString();
  }

  /// Flushes any bounded pending state at stream termination.
  String finish() {
    final StringBuffer out = StringBuffer();
    if (_fenceCandidate.isNotEmpty) {
      final String raw = _fenceCandidate.toString();
      _fenceCandidate.clear();
      _emitLiteral(raw, out);
    }
    if (_tickRun > 0) {
      final String ticks = '`' * _tickRun;
      _tickRun = 0;
      _emitLiteral(ticks, out);
    }
    if (_pending.isNotEmpty) {
      final String candidate = _pending.toString();
      _pending.clear();
      if (_isCompleteRemovableMarker(candidate) ||
          _puaTruncatedTailPattern.hasMatch(candidate) ||
          _puaControlStartPattern.hasMatch(candidate)) {
        _markRemoved();
      } else {
        _emitLiteral(candidate, out);
      }
    }
    if (_heldSpace.isNotEmpty) {
      // Drop a trailing space only if it solely preceded a stripped marker at
      // the end of the text.
      if (!_removedSinceLastEmit) {
        out.write(_heldSpace);
      }
      _heldSpace = '';
      _hadNonSpaceBeforeHeldSpace = false;
    }
    _removedSinceLastEmit = false;
    return out.toString();
  }

  void _processCodeUnit(int cu, StringBuffer out) {
    final String ch = String.fromCharCode(cu);

    // 1. Inside a fenced code block: emit verbatim, only track closing fence.
    if (_fenceChar != null) {
      _flushPendingAsLiteral(out);
      _flushHeldSpace(out);
      out.write(ch);
      if (cu == 0x0A) {
        _checkClosingFence();
        _atLineStart = true;
        _lineIndent = 0;
        _fenceCandidate.clear();
      } else if (_atLineStart) {
        if (cu == 0x20 && _fenceCandidate.isEmpty && _lineIndent < 4) {
          _lineIndent++;
        } else if (cu == _fenceChar && _lineIndent <= 3) {
          _fenceCandidate.write(ch);
        } else if (_fenceCandidate.isNotEmpty &&
            (cu == 0x20 || cu == 0x09 || cu == 0x0D)) {
          // Trailing whitespace after closing fence is allowed.
        } else {
          _atLineStart = false;
          _fenceCandidate.clear();
        }
      }
      return;
    }

    // 2. Inside an inline code span: emit verbatim until matching backticks or
    // paragraph break.
    if (_inlineCodeTicks > 0) {
      _flushPendingAsLiteral(out);
      _flushHeldSpace(out);
      if (cu == 0x60) {
        _tickRun++;
        out.write('`');
        return;
      }
      if (_tickRun > 0) {
        if (_tickRun == _inlineCodeTicks) {
          _inlineCodeTicks = 0;
        }
        _tickRun = 0;
      }
      if (_inlineCodeTicks > 0) {
        out.write(ch);
        if (cu == 0x0A) {
          if (_inlineCodePrevNewline) {
            // CommonMark inline code spans cannot cross blank lines.
            _inlineCodeTicks = 0;
            _inlineCodePrevNewline = false;
          } else {
            _inlineCodePrevNewline = true;
          }
          _atLineStart = true;
          _lineIndent = 0;
        } else if (cu != 0x0D) {
          _inlineCodePrevNewline = false;
          _atLineStart = false;
        }
        return;
      }
      // Inline code just closed on the previous tick run; continue processing
      // the current code unit normally.
    }

    // 3. Handle buffered backtick run outside code spans (could open inline
    // code or fenced code block).
    if (_tickRun > 0) {
      if (cu == 0x60) {
        _tickRun++;
        return;
      }
      final int run = _tickRun;
      _tickRun = 0;
      if (_atLineStart && _lineIndent <= 3 && run >= 3) {
        _fenceChar = 0x60;
        _fenceLength = run;
        _atLineStart = false;
        _flushHeldSpace(out);
        out.write('`' * run);
        out.write(ch);
        if (cu == 0x0A) {
          _atLineStart = true;
          _lineIndent = 0;
        }
        return;
      }
      _inlineCodeTicks = run;
      _flushHeldSpace(out);
      out.write('`' * run);
      _atLineStart = false;
      out.write(ch);
      if (cu == 0x0A) {
        _atLineStart = true;
        _lineIndent = 0;
      }
      return;
    }

    // 4. Handle tilde fence opening at line start.
    if (_fenceCandidate.isNotEmpty) {
      if (cu == 0x7E) {
        _fenceCandidate.write('~');
        return;
      }
      final String tildes = _fenceCandidate.toString();
      _fenceCandidate.clear();
      if (tildes.length >= 3) {
        _fenceChar = 0x7E;
        _fenceLength = tildes.length;
        _atLineStart = false;
        _flushHeldSpace(out);
        out.write(tildes);
        out.write(ch);
        if (cu == 0x0A) {
          _atLineStart = true;
          _lineIndent = 0;
        }
        return;
      }
      _emitLiteral(tildes, out);
      // Fall through to process current cu.
    }

    // 5. If we are accumulating a potential marker in _pending, advance it.
    if (_pending.isNotEmpty) {
      final String current = _pending.toString();
      // Special case: a complete single-bracket marker like `[E01]` is held
      // for 1 lookahead char to distinguish it from Markdown links `[E01](url)`
      // or `[E01][ref]` or `[E01]: url`.
      if (_singleBracketCompletePattern.hasMatch(current)) {
        _pending.clear();
        if (cu == 0x28 || cu == 0x5B || cu == 0x3A) {
          // Markdown link / reference link / reference definition: keep literal.
          _emitLiteral(current, out);
          _processCodeUnit(cu, out);
          return;
        }
        // Confirmed standalone system evidence marker -> strip!
        _markRemoved();
        _processCodeUnit(cu, out);
        return;
      }

      final String next = '$current$ch';
      if (next.length <= _maxPendingMarkerLength) {
        if (_puaCiteCompletePattern.hasMatch(next) ||
            _doubleBracketCompletePattern.hasMatch(next)) {
          _pending.clear();
          _markRemoved();
          return;
        }
        if (_singleBracketCompletePattern.hasMatch(next)) {
          // Hold for 1 lookahead character.
          _pending.write(ch);
          return;
        }
        if ((_isPua(current.codeUnitAt(0)) &&
                _puaCitePrefixPattern.hasMatch(next)) ||
            (current.startsWith('[') && _isBracketMarkerPrefix(next))) {
          _pending.write(ch);
          return;
        }
      }

      // Not a valid marker; flush pending literally and reprocess `cu` (or if
      // `cu` itself starts a new marker, let normal handling pick it up).
      _pending.clear();
      _emitLiteral(current, out);
      _processCodeUnit(cu, out);
      return;
    }

    // 6. Check for opening code delimiters outside pending markers.
    if (cu == 0x60) {
      _tickRun = 1;
      return;
    }
    if (cu == 0x7E && _atLineStart && _lineIndent <= 3) {
      _fenceCandidate.write('~');
      return;
    }

    // 7. Check for potential start of an internal citation marker.
    if (_isPua(cu) || cu == 0x5B) {
      _pending.write(ch);
      return;
    }

    // 8. Normal text emission with boundary-space cleanup around stripped
    // markers only.
    _emitNormalChar(cu, ch, out);
  }

  void _checkClosingFence() {
    if (_fenceCandidate.length >= _fenceLength) {
      _fenceChar = null;
      _fenceLength = 0;
    }
  }

  bool _isCompleteRemovableMarker(String text) =>
      _puaCiteCompletePattern.hasMatch(text) ||
      _doubleBracketCompletePattern.hasMatch(text) ||
      _singleBracketCompletePattern.hasMatch(text);

  void _markRemoved() {
    _removedSinceLastEmit = true;
  }

  void _flushPendingAsLiteral(StringBuffer out) {
    if (_pending.isEmpty) return;
    final String text = _pending.toString();
    _pending.clear();
    _emitLiteral(text, out);
  }

  void _flushHeldSpace(StringBuffer out) {
    if (_heldSpace.isEmpty) return;
    out.write(_heldSpace);
    _heldSpace = '';
    _hadNonSpaceBeforeHeldSpace = false;
  }

  void _emitLiteral(String text, StringBuffer out) {
    for (int i = 0; i < text.length; i++) {
      final int cu = text.codeUnitAt(i);
      _emitNormalChar(cu, String.fromCharCode(cu), out);
    }
  }

  void _emitNormalChar(int cu, String ch, StringBuffer out) {
    if (cu == 0x0A) {
      if (_heldSpace.isNotEmpty) {
        if (!_removedSinceLastEmit) {
          out.write(_heldSpace);
        }
        _heldSpace = '';
      }
      _removedSinceLastEmit = false;
      _hadNonSpaceBeforeHeldSpace = false;
      _atLineStart = true;
      _lineIndent = 0;
      out.write('\n');
      return;
    }

    if (_atLineStart && cu == 0x20) {
      _lineIndent++;
      out.write(' ');
      return;
    }

    if (_isHorizontalSpace(cu)) {
      if (_removedSinceLastEmit && _heldSpace.isNotEmpty) {
        // Collapse extra space right after a removed marker when there was
        // already a space right before the marker.
        return;
      }
      if (_removedSinceLastEmit && _atLineStart) {
        // E.g. `- [E01] item` -> keep the single list space already emitted.
        return;
      }
      if (!_atLineStart && _heldSpace.isEmpty) {
        _heldSpace = ch;
        _hadNonSpaceBeforeHeldSpace = true;
        return;
      }
      _flushHeldSpace(out);
      out.write(ch);
      return;
    }

    if (_heldSpace.isNotEmpty) {
      final bool dropSpaceBeforePunctuation =
          _removedSinceLastEmit &&
          _hadNonSpaceBeforeHeldSpace &&
          _isTerminalPunctuation(cu);
      if (!dropSpaceBeforePunctuation) {
        out.write(_heldSpace);
      }
      _heldSpace = '';
      _hadNonSpaceBeforeHeldSpace = false;
    }

    _removedSinceLastEmit = false;
    _atLineStart = false;
    out.write(ch);
  }
}
