import 'package:flutter/material.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/localization/app_copy.dart';
import '../../../features/assistant/models/evidence_chunk.dart';
import '../../../features/assistant/models/rule_citation.dart';
import '../../../features/library/models/desktop_library_resource.dart';

DesktopLibraryResource? findAssistantReferenceResource(
  Iterable<DesktopLibraryResource> resources, {
  String? path,
  String? sourceId,
}) {
  final normalizedPath = _normalizePath(path);
  final normalizedId = _normalizePath(sourceId);
  return resources.where((resource) {
    if (!resource.enabled || !resource.canOpen) return false;
    final remote = _normalizePath(resource.remotePath);
    return (normalizedPath.isNotEmpty && remote == normalizedPath) ||
        (normalizedId.isNotEmpty &&
            (remote == normalizedId || resource.id == sourceId));
  }).firstOrNull;
}

String _normalizePath(String? value) =>
    (value ?? '').trim().replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');

/// Preserve the message's original reference indices for document navigation.
List<({int index, RuleCitation citation})> assistantReferenceEntries(
  List<RuleCitation> citations,
  List<EvidenceChunk> evidence,
) {
  final entries = <({int index, RuleCitation citation})>[];
  bool sameSource(RuleCitation a, RuleCitation b) {
    final left = _normalizePath(a.path ?? a.url ?? a.sourceId);
    final right = _normalizePath(b.path ?? b.url ?? b.sourceId);
    return left == right || (a.sourceId.isNotEmpty && a.sourceId == b.sourceId);
  }

  bool sameLocation(RuleCitation a, RuleCitation b) =>
      a.page == b.page &&
      a.lineStart == b.lineStart &&
      a.section?.trim().toLowerCase() == b.section?.trim().toLowerCase();
  for (final (index, citation) in citations.indexed) {
    if (citation.page != null ||
        citation.evidenceId != null ||
        !entries.any(
          (entry) =>
              sameSource(entry.citation, citation) &&
              sameLocation(entry.citation, citation),
        )) {
      entries.add((index: index, citation: citation));
    }
  }
  for (final (index, chunk) in evidence.indexed) {
    final citation = RuleCitation(
      sourceType: 'rulebook',
      sourceId: chunk.sourcePath,
      path: chunk.sourcePath,
      title: chunk.title,
      section: chunk.section,
      lineStart: chunk.lineStart,
      lineEnd: chunk.lineEnd,
      quote: chunk.excerpt,
    );
    if (citations.isNotEmpty &&
        !chunk.sourcePath.contains('/') &&
        !RegExp(
          r'\.(md|pdf|markdown)$',
          caseSensitive: false,
        ).hasMatch(chunk.sourcePath)) {
      continue; // Indexed evidence IDs accompany their resolved citations.
    }
    if (!entries.any(
      (entry) =>
          sameSource(entry.citation, citation) &&
          (sameLocation(entry.citation, citation) ||
              (citation.section == null && citation.lineStart == null)),
    )) {
      entries.add((index: citations.length + index, citation: citation));
    }
  }
  return entries;
}

typedef AssistantReferenceEntry = ({int index, RuleCitation citation});

// Keep the indexed heading intact for navigation and evidence matching.
final _englishChapter = RegExp(
  r'''[（(]\s*(?:\d+(?:\.\d+)*[.)、:]?\s*)?[A-Za-z][A-Za-z0-9 &'’.,:!?/-]*[）)]$''',
);

String ruleHeading(RuleCitation citation, String heading, AppCopy copy) {
  if (!copy.isChinese || citation.sourceType != 'rulebook') return heading;
  final suffix = _englishChapter.firstMatch(heading);
  if (suffix == null || !RegExp('[a-z]').hasMatch(suffix[0]!)) return heading;
  final prefix = heading.substring(0, suffix.start).trimRight();
  return RegExp(r'[\u3400-\u9fff]').hasMatch(prefix) ? prefix : heading;
}

// Let the complete page label move to the next line as a unit.
String keepCitationPageTogether(String text) => text.replaceFirstMapped(
  RegExp(r' · (第 \d+ 页|Page \d+)$'),
  (m) => ' · ${m[1]!.replaceAll(' ', '\u00a0')}',
);

/// A display-only group. Keep original indices for precise open and highlight
/// actions instead of converting page lists into fabricated evidence ranges.
class AssistantReferenceGroup {
  AssistantReferenceGroup(Iterable<AssistantReferenceEntry> entries)
    : entries = List.unmodifiable(entries);

  final List<AssistantReferenceEntry> entries;

  bool get isMerged => entries.length > 1;

  AssistantReferenceEntry entryFor(int? index) =>
      entries.where((entry) => entry.index == index).firstOrNull ??
      entries.first;

  bool containsIndex(int? index) =>
      index != null && entries.any((entry) => entry.index == index);

  String? title(AppCopy copy) {
    final c = entries.first.citation;
    final source = shortSourceTitle(c, copy);
    if (c.sourceType != 'rulebook' || (source == null && !c.isIndexedPassage)) {
      return source;
    }
    final section = c.section?.split(RegExp(r'\s+[/›>]\s+')).last.trim();
    if (section != null &&
        section.isNotEmpty &&
        !section.contains('整理稿') &&
        !RegExp(r'(说明书|规则书|英文规则|中文规则)$').hasMatch(section)) {
      return section;
    }
    final title = c.title?.trim();
    if (title != null &&
        title.isNotEmpty &&
        !RegExp(
          r'说明书|规则书|整理稿|常见问题|rulebook',
          caseSensitive: false,
        ).hasMatch(title)) {
      return title;
    }
    return source;
  }

  String? pageLabel(AppCopy copy) {
    final page = entries.first.citation.page;
    return page == null || page < 1
        ? null
        : copy.localized('第 $page 页', 'Page $page');
  }

  // Preserve every original index, even when several markers quote one passage.
  Iterable<AssistantReferenceGroup> get passages {
    final grouped = <Object, List<AssistantReferenceEntry>>{};
    for (final entry in entries) {
      final c = entry.citation;
      final quote = [c.excerptMatch, c.quote, c.excerptFull]
          .whereType<String>()
          .map((s) => s.trim().replaceAll(RegExp(r'\s+'), ' '))
          .where((s) => s.isNotEmpty)
          .firstOrNull;
      // PDF positions distinguish repeated wording at different locations.
      final Object key;
      if (c.rects.isNotEmpty) {
        final boxes =
            c.rects
                .map((r) => [r.page, r.x0, r.y0, r.x1, r.y1].join(','))
                .toList()
              ..sort();
        key = ('pdf', boxes.join(';'));
      } else if (c.lineStart != null) {
        key = ('lines', c.lineStart, c.lineEnd);
      } else {
        key = quote ?? (c.section, c.evidenceId ?? entry.index);
      }
      grouped.putIfAbsent(key, () => []).add(entry);
    }
    return grouped.values.map(AssistantReferenceGroup.new);
  }
}

// The catalogue labels carry the publisher in different places across editions.
// Accept a publication imprint, never an arbitrary chapter, game name or file ID.
String? _publisher(RuleCitation c) {
  final imprint = RegExp(
    r'^(?:官方)?([\p{L}\d&.‘’\- ]+?(?:Games|Production|Verlag|Press|Studios|Entertainment|出版社|出版公司)|FFG|CMON|AEG|Days of Wonder)(?=\s|[/（(]|英文|中文|日文|官方|说明书|规则书|$)',
    unicode: true,
    caseSensitive: false,
  );
  for (final value in [c.edition, c.rulesetLabel, c.title, c.section]) {
    if (value == null) continue;
    final name = imprint.firstMatch(value.trim())?.group(1)?.trim();
    if (name != null) return name;
  }
  return null;
}

String? shortSourceTitle(RuleCitation c, AppCopy copy) {
  final text = [
    c.title,
    c.section?.split(' > ').first,
    c.sourceId,
  ].whereType<String>().join(' ');
  final official =
      c.sourceAuthority == 'official' ||
      (c.sourceAuthority == null &&
          ((c.title ?? '').startsWith('官方') || text.contains('设计师官方裁定')));
  final prefix = official ? copy.localized('官方', 'Official ') : '';
  final host =
      Uri.tryParse(
        c.permalink ?? c.url ?? '',
      )?.host.replaceFirst(RegExp(r'^www\.'), '') ??
      '';
  if (c.sourceType == 'web_search' || c.sourceType == 'web') {
    return host.isEmpty ? null : '$prefix$host';
  }
  if (const {'designer', 'designer_ruling'}.contains(c.sourceAuthority) ||
      text.contains('设计师官方裁定')) {
    return prefix + copy.localized('设计师裁定', 'Designer ruling');
  }
  if (c.sourceType == 'community' || c.sourceAuthority == 'community') {
    if (host == 'boardgamegeek.com' ||
        host.endsWith('.boardgamegeek.com') ||
        text.contains('BGG')) {
      return copy.localized('BGG 社区讨论', 'BGG discussion');
    }
    return null;
  }
  if (c.sourceType == 'faq' ||
      c.documentType == 'faq' ||
      text.contains('官方常见问题')) {
    return official ? copy.localized('官方 FAQ', 'Official FAQ') : null;
  }
  final expansion =
      c.expansionLabel?.trim() ??
      RegExp(
        r'^(?:官方)?(.+?扩展)(?:英文|中文)?(?:规则书|说明书)',
      ).firstMatch(c.title ?? '')?.group(1);
  if (expansion != null && expansion.isNotEmpty) {
    return prefix + expansion.replaceFirst(RegExp(r'^官方'), '');
  }
  if (c.sourceType != 'rulebook') return null;
  if (!official && text.contains('中文规则整理稿')) {
    return copy.localized('中文规则整理稿', 'Chinese rules summary');
  }
  if (official && copy.isChinese) {
    final publisher = _publisher(c);
    final labels = [
      c.edition,
      c.rulesetLabel,
      c.title,
      c.section,
    ].whereType<String>().join(' ');
    final language = c.sourceLanguage?.trim().toLowerCase();
    final code = language?.startsWith('zh') == true
        ? 'zh'
        : language?.split(RegExp('[-_]')).first;
    final lang =
        const {
          'en': '英文',
          'zh': '中文',
          'ja': '日文',
          'de': '德文',
          'fr': '法文',
          'es': '西班牙文',
          'it': '意大利文',
          'ko': '韩文',
        }[code] ??
        (code == null || code.isEmpty
            ? RegExp('英文|中文|日文|德文|法文|西班牙文|意大利文|韩文').firstMatch(labels)?.group(0)
            : null);
    final name = publisher == null ? '说明书' : '$publisher 说明书';
    return '官方原件 · $name${lang == null ? '' : '（$lang）'}';
  }
  final language =
      (c.sourceLanguage ?? (text.contains('英文') ? 'en' : c.language) ?? '')
          .toLowerCase();
  if (language.startsWith('en') ||
      (!language.startsWith('zh') && text.contains('英文'))) {
    return prefix + copy.localized('英文规则书', 'English rulebook');
  }
  if (language.startsWith('zh') || text.contains('中文')) {
    return prefix + copy.localized('中文规则书', 'Chinese rulebook');
  }
  return official ? copy.localized('官方规则书', 'Official rulebook') : null;
}

List<AssistantReferenceGroup> groupAssistantReferenceEntries(
  List<AssistantReferenceEntry> references,
) {
  final groups = <List<AssistantReferenceEntry>>[];
  final byDocument = <Object, List<AssistantReferenceEntry>>{};
  for (final entry in references) {
    final citation = entry.citation;
    // Different FAQ items and external web posts have separate open actions.
    final canMerge =
        citation.page != null &&
        citation.page! > 0 &&
        (citation.sourceType == 'rulebook' || citation.sourceType == 'faq') &&
        !citation.isStructuredFaqCitation &&
        citation.faqItemId == null &&
        citation.permalink == null;
    final resource = _normalizePath(citation.resourceId);
    final path = _normalizePath(citation.path);
    final source = _normalizePath(citation.sourceId);
    final section = citation.section?.split(' > ');
    final documentSection = section != null && section.length > 1
        ? section.first.trim()
        : '';
    if (!canMerge ||
        (resource.isEmpty &&
            path.isEmpty &&
            (source.isEmpty ||
                (documentSection.isEmpty &&
                    citation.publicationRevision == null)))) {
      groups.add([entry]);
      continue;
    }
    // An archive source ID like "rules-en" is edition-local and can collide
    // across games. Its labelled document section is needed as a namespace.
    final key = (
      resource.isNotEmpty
          ? resource
          : path.isNotEmpty
          ? path
          : source,
      resource.isEmpty && path.isEmpty && citation.publicationRevision == null
          ? documentSection
          : '',
      citation.page,
      citation.knowledgeReleaseId,
      citation.sourceType,
      citation.rulesetId,
      citation.edition,
      citation.editionScope,
      citation.expansionId,
      citation.publicationRevision,
      citation.fileSha256,
      citation.sourceLanguage,
      citation.sourceAuthority,
      citation.contentOrigin,
    );
    byDocument
        .putIfAbsent(key, () {
          final group = <AssistantReferenceEntry>[];
          groups.add(group);
          return group;
        })
        .add(entry);
  }
  return groups.map(AssistantReferenceGroup.new).toList(growable: false);
}

List<AssistantReferenceGroup> referencePassages(
  List<AssistantReferenceEntry> entries, {
  int? selected,
}) {
  final groups =
      groupAssistantReferenceEntries(entries).expand((g) => g.passages).toList()
        ..sort(
          (a, b) => a.entries.first.index.compareTo(b.entries.first.index),
        );
  if (selected != null) {
    for (final group in groups) {
      if (group.containsIndex(selected)) return [group];
    }
  }
  return groups;
}

/// Content and authority determine the glyph, independently of navigation.
enum CitationKind {
  book(Icons.menu_book_rounded),
  expansion(Icons.extension_rounded),
  faq(Icons.help_rounded),
  ruling(Icons.verified_rounded),
  community(Icons.forum_rounded),
  web(Icons.language_rounded);

  const CitationKind(this.icon);
  final IconData icon;
  Color color(BuildContext context, AppPalette palette) {
    if (MediaQuery.highContrastOf(context)) return palette.textPrimary;
    final dark =
        ThemeData.estimateBrightnessForColor(palette.surface) ==
        Brightness.dark;
    return switch (this) {
      book => palette.primary,
      faq => dark ? const Color(0xff91c185) : const Color(0xff3b7a62),
      ruling => dark ? const Color(0xffefc487) : const Color(0xffb07326),
      community => dark ? const Color(0xff9ebad6) : const Color(0xff566b82),
      web => dark ? const Color(0xff7cb6eb) : const Color(0xff39729c),
      expansion => dark ? const Color(0xfff29d63) : const Color(0xffd4652f),
    };
  }

  static CitationKind resolve(RuleCitation c) {
    if (c.documentType == 'faq' || c.sourceType == 'faq') return faq;
    if (const {'designer', 'designer_ruling'}.contains(c.sourceAuthority) ||
        (c.sourceAuthority == null &&
            [c.title, c.section].any((s) => s?.contains('设计师官方裁定') ?? false))) {
      return ruling;
    }
    if (c.sourceType == 'community' || c.sourceAuthority == 'community') {
      return community;
    }
    if (c.sourceType == 'web' || c.sourceType == 'web_search') return web;
    final local =
        c.sourceType == 'rulebook' ||
        c.resourceId != null ||
        c.isIndexedPassage ||
        c.path != null;
    if (!local && c.permalink != null) return web;
    if ((c.expansionId?.trim().isNotEmpty ?? false) ||
        (c.expansionLabel?.trim().isNotEmpty ?? false) ||
        RegExp(r'扩展(?:英文|中文)?(?:规则书|说明书)').hasMatch(c.title ?? '')) {
      return expansion;
    }
    return book;
  }
}
