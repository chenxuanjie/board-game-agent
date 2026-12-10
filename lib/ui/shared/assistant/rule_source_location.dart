import '../../../core/localization/app_copy.dart';
import '../../../features/assistant/models/rule_citation.dart';

String? formatRuleSourceLocation(RuleCitation citation, AppCopy copy) {
  final page = citation.page;
  final first = citation.lineStart;
  final last = citation.lineEnd;
  final section = citation.section?.trim();
  final parts = [
    if (page != null) copy.localized('第 $page 页', 'Page $page'),
    if (first != null)
      last == null || last == first
          ? copy.localized('第 $first 行', 'Line $first')
          : copy.localized('第 $first–$last 行', 'Lines $first–$last'),
    if (section != null && section.isNotEmpty) section,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}
