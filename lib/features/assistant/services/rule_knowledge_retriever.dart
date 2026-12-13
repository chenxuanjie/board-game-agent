import '../models/rule_citation.dart';
import '../models/rule_document_title.dart';
import 'markdown_rule_sections.dart';
import '../../library/models/asset_source_config.dart';
import '../models/evidence_chunk.dart';
import '../../games/models/game_info.dart';
import '../../library/models/game_resource.dart';
import '../../library/services/remote_asset_service.dart';

/// Loads and ranks the game’s published Markdown knowledge.
class RuleKnowledgeRetriever {
  const RuleKnowledgeRetriever({
    this.maxCharsPerAsset = 6000,
    this.maxCharsTotal = 24000,
  });

  final int maxCharsPerAsset;
  final int maxCharsTotal;

  Future<List<EvidenceChunk>> retrieve({
    required GameInfo game,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
  }) async {
    if (!remoteAssetService.accessAllowed) return const <EvidenceChunk>[];
    final List<EvidenceChunk> chunks = <EvidenceChunk>[];
    int totalChars = 0;

    for (final String remotePath in game.knowledgeAssetPaths) {
      if (!remotePath.endsWith('.md') || isOtherStoragePath(remotePath)) {
        continue;
      }

      try {
        String? content = await remoteAssetService.loadTextFromAny(
          sources: assetSourceConfigs,
          remotePaths: <String>[remotePath],
        );
        if (content == null) {
          continue;
        }
        if (!remoteAssetService.accessAllowed) return const <EvidenceChunk>[];

        content = _normalizeContent(content);
        if (content.isEmpty) {
          continue;
        }

        final int remaining = maxCharsTotal - totalChars;
        if (remaining <= 0) {
          break;
        }

        if (content.length > maxCharsPerAsset) {
          content =
              '${content.substring(0, maxCharsPerAsset)}\n\n[Truncated for prompt length]';
        }
        if (content.length > remaining) {
          content = content.substring(0, remaining);
        }

        chunks.add(EvidenceChunk(sourcePath: remotePath, content: content));
        totalChars += content.length;
      } catch (_) {
        // A missing or unreadable knowledge file should not block other files.
        continue;
      }
    }

    return List<EvidenceChunk>.unmodifiable(chunks);
  }

  Future<List<EvidenceChunk>> retrieveForQuery({
    required GameInfo game,
    required String query,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    int maxChunks = 6,
    int maxCharsPerChunk = 2400,
    int maxTotalChars = 14000,
  }) async {
    if (!remoteAssetService.accessAllowed ||
        maxChunks <= 0 ||
        maxCharsPerChunk <= 0 ||
        maxTotalChars <= 0) {
      return const [];
    }
    final ranked = <({int score, EvidenceChunk chunk})>[];
    final terms = _queryTerms(query);
    final normalized = query.trim().toLowerCase();
    final overview = RegExp(
      r'^(?:请|能否|可以)?(?:帮我)?(?:讲讲|介绍(?:一下)?|说明(?:一下)?|这款游戏)?(?:完整)?(?:游戏)?(?:规则|怎么玩|怎么上手|玩法|流程|回合|开局|胜利|计分)[吗？?。！!\s]*$|^(?:explain the |what are the )?(?:overview|rules|how to play|setup|turn|scoring)[?.!\s]*$',
    ).hasMatch(normalized);
    final outlines = <String, Set<String>>{};
    for (final path in game.knowledgeAssetPaths.toSet()) {
      if (!RegExp(r'\.(md|markdown)$', caseSensitive: false).hasMatch(path) ||
          isOtherStoragePath(path)) {
        continue;
      }
      String? text;
      try {
        text = await remoteAssetService.loadTextFromAny(
          sources: assetSourceConfigs,
          remotePaths: [path],
        );
      } catch (_) {
        continue; // A missing file does not make the other files unavailable.
      }
      if (!remoteAssetService.accessAllowed) return const [];
      if (text == null) continue;
      for (final block in splitMarkdownRuleSections(
        text,
        maxChars: maxCharsPerChunk,
      )) {
        final title = block.section?.toLowerCase() ?? '';
        final body = block.text.toLowerCase();
        final core = RegExp(
          r'目标|胜利|结束|计分|准备|设置|开局|回合|行动|goal|setup|turn|scoring|end of|objective',
        ).hasMatch(title);
        var score = core ? (overview ? 18 : 1) : 0;
        for (final term in terms) {
          if (title.contains(term)) score += 3;
          if (body.contains(term)) score++;
        }
        if (normalized.length > 2 && body.contains(normalized)) score += 6;
        if (block.section case final section?) {
          (outlines[path] ??= {}).add(section);
        }
        ranked.add((
          score: score,
          chunk: EvidenceChunk(
            sourcePath: path,
            title: ruleDocumentTitle(path),
            content: block.text,
            section: block.section,
            lineStart: block.lineStart,
            lineEnd: block.lineEnd,
            excerpt: _excerpt(block.text),
          ),
        ));
      }
    }
    ranked.sort((a, b) {
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      final path = a.chunk.sourcePath.compareTo(b.chunk.sourcePath);
      return path == 0
          ? a.chunk.lineStart!.compareTo(b.chunk.lineStart!)
          : path;
    });
    final result = <EvidenceChunk>[];
    var remaining = maxTotalChars;
    if (overview && outlines.isNotEmpty && maxChunks > 1) {
      final entry = outlines.entries.firstWhere(
        (entry) => entry.key.toLowerCase().contains('rulebook'),
        orElse: () => outlines.entries.first,
      );
      final outline = _take(
        entry.value.map((section) => '- $section').join('\n'),
        (remaining ~/ 5).clamp(0, maxCharsPerChunk),
      );
      if (outline.isNotEmpty) {
        result.add(
          EvidenceChunk(
            sourcePath: entry.key,
            title: ruleDocumentTitle(entry.key),
            section: '目录 / Contents',
            content: outline,
          ),
        );
        remaining -= outline.length;
      }
    }
    final covered = <(String, String?)>{};
    final ordered = [
      ...ranked.where(
        (item) => covered.add((item.chunk.sourcePath, item.chunk.section)),
      ),
    ];
    final first = ordered.map((item) => item.chunk).toSet();
    ordered.addAll(ranked.where((item) => !first.contains(item.chunk)));
    for (final item in ordered) {
      if (remaining <= 0 || result.length >= maxChunks) break;
      final chunk = item.chunk;
      final content = _take(
        chunk.content,
        remaining.clamp(0, maxCharsPerChunk),
      );
      result.add(
        EvidenceChunk(
          sourcePath: chunk.sourcePath,
          title: chunk.title,
          content: content,
          section: chunk.section,
          lineStart: chunk.lineStart,
          lineEnd: chunk.lineStart! + '\n'.allMatches(content).length,
          excerpt: _excerpt(content),
        ),
      );
      remaining -= content.length;
    }
    return List.unmodifiable(result);
  }

  Set<String> _queryTerms(String query) {
    final terms = <String>{
      for (final word in RegExp(r'[a-z0-9]+').allMatches(query.toLowerCase()))
        if (!const {
          'how',
          'to',
          'the',
          'a',
          'is',
          'of',
          'and',
          'what',
        }.contains(word.group(0)))
          word.group(0)!,
    };
    for (final match in RegExp(r'[\u3400-\u9fff]+').allMatches(query)) {
      final text = match.group(0)!;
      for (final size in [2, 3]) {
        for (var index = 0; index <= text.length - size; index++) {
          terms.add(text.substring(index, index + size));
        }
      }
    }
    return terms;
  }

  String _take(String text, int limit) {
    if (text.length <= limit) return text;
    var end = limit;
    if (end > 0 &&
        text.codeUnitAt(end - 1) >= 0xd800 &&
        text.codeUnitAt(end - 1) <= 0xdbff) {
      end--;
    }
    return text.substring(0, end);
  }

  String _excerpt(String text) {
    final lines = text
        .split('\n')
        .where(
          (line) => line.trim().isNotEmpty && !line.trimLeft().startsWith('#'),
        );
    return _take(lines.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim(), 140);
  }

  RuleCitation citationFor(GameInfo game, EvidenceChunk chunk) {
    final resource = game.resources
        .where(
          (resource) => resource.assetPathFor(game.slug) == chunk.sourcePath,
        )
        .firstOrNull;
    return RuleCitation(
      sourceType: resource?.sourceClass ?? 'rulebook',
      sourceId: chunk.sourcePath,
      path: chunk.sourcePath,
      title: chunk.title,
      section: chunk.section,
      lineStart: chunk.lineStart,
      lineEnd: chunk.lineEnd,
      quote: chunk.excerpt,
      fileSha256: resource?.sha256,
    );
  }

  /// Formats evidence for a prompt, applying an optional total character cap.
  String formatForPrompt(
    List<EvidenceChunk> chunks, {
    int? maxChars,
    bool numberEvidence = false,
  }) {
    final StringBuffer buffer = StringBuffer();
    int totalChars = 0;
    final int? limit = maxChars;

    for (final (index, chunk) in chunks.indexed) {
      if (limit != null && totalChars >= limit) {
        break;
      }

      String content = chunk.content;
      if (limit != null) {
        final int remaining = limit - totalChars;
        if (content.length > remaining) {
          content =
              '${content.substring(0, remaining)}\n\n[Truncated for prompt length]';
        }
      }

      buffer.writeln(
        '### ${numberEvidence ? '[${index + 1}] ' : ''}${chunk.sourceName}${chunk.section == null ? '' : ' · ${chunk.section}'}',
      );
      buffer.writeln(content);
      buffer.writeln();
      totalChars += content.length;
    }

    return buffer.toString().trim();
  }

  String _normalizeContent(String input) {
    return input
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}
