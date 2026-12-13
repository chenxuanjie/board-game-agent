import '../../../core/localization/app_language.dart';

String ruleDocumentTitle(
  String path, {
  String? title,
  AppLanguage language = AppLanguage.zhHans,
}) {
  final name = path.replaceAll('\\', '/').split('/').last;
  final label = title?.trim();
  if (label != null &&
      label.isNotEmpty &&
      label.toLowerCase() != name.toLowerCase() &&
      label != path &&
      !RegExp(r'\.(md|markdown|pdf)$', caseSensitive: false).hasMatch(label)) {
    return label;
  }
  final zh = language == AppLanguage.zhHans;
  final stem = name.replaceFirst(
    RegExp(r'\.(md|markdown|pdf)$', caseSensitive: false),
    '',
  );
  return switch (stem.toLowerCase()) {
    'rulebook_cn' || 'rulebook_zh' => zh ? '中文规则书' : 'Chinese rulebook',
    'rulebook_en' => zh ? '英文规则书' : 'English rulebook',
    'faq_cn' || 'faq_zh' => zh ? '常见问题 FAQ' : 'FAQ (Chinese)',
    'faq_en' => zh ? '英文 FAQ' : 'FAQ (English)',
    _ => stem.replaceAll('_', ' '),
  };
}
