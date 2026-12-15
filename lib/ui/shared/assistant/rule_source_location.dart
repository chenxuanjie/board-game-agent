import '../../../core/localization/app_copy.dart';
import '../../../features/assistant/models/rule_citation.dart';

String? formatRuleSourceLocation(RuleCitation citation, AppCopy copy) {
  final page = citation.page;
  final first = citation.lineStart;
  final last = citation.lineEnd;
  final section = citation.section?.trim();
  final end = citation.pageEnd;
  final pages = end != null && end != page ? '$page–$end' : '$page';
  final parts = [
    if (citation.sourceType == 'web_search')
      copy.localized('联网补充', 'Web supplement')
    else if (citation.sourceAuthority == 'official')
      citation.sourceType == 'faq'
          ? copy.localized('官方 FAQ', 'Official FAQ')
          : citation.contentOrigin == 'local_translation'
          ? copy.localized(
              '官方原件·本地中文整理',
              'Official source · local Chinese summary',
            )
          : copy.localized('官方原件', 'Official source')
    else if (citation.sourceAuthority == 'designer_ruling' ||
        citation.sourceAuthority == 'designer')
      copy.localized('设计师裁定', 'Designer ruling')
    else if (citation.sourceAuthority != null)
      copy.localized('社区', 'Community'),
    if (citation.editionScope == 'unknown')
      copy.localized('未标印次', 'Printing unspecified'),
    if (citation.expansionId != null)
      copy.localized(
        '扩展规则 · ${citation.expansionLabel ?? citation.expansionId}',
        'Expansion · ${citation.expansionLabel ?? citation.expansionId}',
      ),
    ?(citation.rulesetLabel ?? citation.edition),
    ?citation.author,
    if (citation.postedAt ?? citation.retrievedAt case final date?)
      date.split('T').first,
    if (page != null) copy.localized('第 $pages 页', 'Page $pages'),
    if (first != null)
      last == null || last == first
          ? copy.localized('第 $first 行', 'Line $first')
          : copy.localized('第 $first–$last 行', 'Lines $first–$last'),
    if (section != null && section.isNotEmpty) section,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}
