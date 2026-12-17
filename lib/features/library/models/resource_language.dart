/// Canonical normalization, display labels, and preference ranking for
/// board-game library resource language tags (BCP-47 and legacy codes).
library;

const Map<String, ({String zh, String en})> _resourceLanguageLabels =
    <String, ({String zh, String en})>{
      'zh-Hans': (zh: '简体中文', en: 'Simplified Chinese'),
      'zh-Hant': (zh: '繁体中文', en: 'Traditional Chinese'),
      'zh': (zh: '中文', en: 'Chinese'),
      'en': (zh: '英文', en: 'English'),
      'ja': (zh: '日文', en: 'Japanese'),
      'ko': (zh: '韩文', en: 'Korean'),
      'de': (zh: '德文', en: 'German'),
      'fr': (zh: '法文', en: 'French'),
      'es': (zh: '西班牙文', en: 'Spanish'),
      'it': (zh: '意大利文', en: 'Italian'),
      'pt': (zh: '葡萄牙文', en: 'Portuguese'),
      'ru': (zh: '俄文', en: 'Russian'),
      'nl': (zh: '荷兰文', en: 'Dutch'),
      'pl': (zh: '波兰文', en: 'Polish'),
      'sv': (zh: '瑞典文', en: 'Swedish'),
      'da': (zh: '丹麦文', en: 'Danish'),
      'no': (zh: '挪威文', en: 'Norwegian'),
      'fi': (zh: '芬兰文', en: 'Finnish'),
      'cs': (zh: '捷克文', en: 'Czech'),
      'hu': (zh: '匈牙利文', en: 'Hungarian'),
      'uk': (zh: '乌克兰文', en: 'Ukrainian'),
      'th': (zh: '泰文', en: 'Thai'),
      'vi': (zh: '越南文', en: 'Vietnamese'),
      'ar': (zh: '阿拉伯文', en: 'Arabic'),
      'tr': (zh: '土耳其文', en: 'Turkish'),
      'el': (zh: '希腊文', en: 'Greek'),
      'he': (zh: '希伯来文', en: 'Hebrew'),
      'id': (zh: '印尼文', en: 'Indonesian'),
      'ms': (zh: '马来文', en: 'Malay'),
      'mul': (zh: '多语言', en: 'Multilingual'),
    };

const Map<String, String> _chineseLabelToCanonical = <String, String>{
  '简体中文': 'zh-Hans',
  '繁体中文': 'zh-Hant',
  '繁體中文': 'zh-Hant',
  '中文': 'zh',
  '英文': 'en',
  '英语': 'en',
  '日文': 'ja',
  '日语': 'ja',
  '韩文': 'ko',
  '韩语': 'ko',
  '德文': 'de',
  '德语': 'de',
  '法文': 'fr',
  '法语': 'fr',
  '西班牙文': 'es',
  '西班牙语': 'es',
  '意大利文': 'it',
  '意大利语': 'it',
  '葡萄牙文': 'pt',
  '葡萄牙语': 'pt',
  '俄文': 'ru',
  '俄语': 'ru',
  '荷兰文': 'nl',
  '荷兰语': 'nl',
  '波兰文': 'pl',
  '波兰语': 'pl',
  '瑞典文': 'sv',
  '丹麦文': 'da',
  '挪威文': 'no',
  '芬兰文': 'fi',
  '捷克文': 'cs',
  '匈牙利文': 'hu',
  '乌克兰文': 'uk',
  '泰文': 'th',
  '越南文': 'vi',
  '阿拉伯文': 'ar',
  '土耳其文': 'tr',
  '希腊文': 'el',
  '希伯来文': 'he',
  '印尼文': 'id',
  '马来文': 'ms',
  '多语言': 'mul',
};

const Map<String, String> _englishLabelToCanonical = <String, String>{
  'simplified chinese': 'zh-Hans',
  'traditional chinese': 'zh-Hant',
  'chinese': 'zh',
  'english': 'en',
  'japanese': 'ja',
  'korean': 'ko',
  'german': 'de',
  'french': 'fr',
  'spanish': 'es',
  'italian': 'it',
  'portuguese': 'pt',
  'russian': 'ru',
  'dutch': 'nl',
  'polish': 'pl',
  'swedish': 'sv',
  'danish': 'da',
  'norwegian': 'no',
  'finnish': 'fi',
  'czech': 'cs',
  'hungarian': 'hu',
  'ukrainian': 'uk',
  'thai': 'th',
  'vietnamese': 'vi',
  'arabic': 'ar',
  'turkish': 'tr',
  'greek': 'el',
  'hebrew': 'he',
  'indonesian': 'id',
  'malay': 'ms',
  'multilingual': 'mul',
};

const Map<String, String> _aliasToCanonical = <String, String>{
  'cn': 'zh',
  'zh': 'zh',
  'zh-cn': 'zh-Hans',
  'zh-sg': 'zh-Hans',
  'zh-hans': 'zh-Hans',
  'zhhans': 'zh-Hans',
  'z-hans': 'zh-Hans',
  'zh-tw': 'zh-Hant',
  'zh-hk': 'zh-Hant',
  'zh-mo': 'zh-Hant',
  'zh-hant': 'zh-Hant',
  'zhhant': 'zh-Hant',
  'z-hant': 'zh-Hant',
  'jp': 'ja',
  'jpn': 'ja',
  'kr': 'ko',
  'kor': 'ko',
  'ger': 'de',
  'deu': 'de',
  'fre': 'fr',
  'fra': 'fr',
  'spa': 'es',
  'ita': 'it',
  'por': 'pt',
  'rus': 'ru',
  'dut': 'nl',
  'nld': 'nl',
  'pol': 'pl',
  'swe': 'sv',
  'dan': 'da',
  'nb': 'no',
  'nn': 'no',
  'nor': 'no',
  'fin': 'fi',
  'cz': 'cs',
  'ces': 'cs',
  'hun': 'hu',
  'ukr': 'uk',
  'tha': 'th',
  'vie': 'vi',
  'ara': 'ar',
  'tur': 'tr',
  'gre': 'el',
  'ell': 'el',
  'iw': 'he',
  'heb': 'he',
  'in': 'id',
  'ind': 'id',
  'msa': 'ms',
  'may': 'ms',
  'mul': 'mul',
  'multi': 'mul',
  'mixed': 'mul',
};

const Set<String> _unspecifiedTokens = <String>{
  '',
  'none',
  'unknown',
  'und',
  'unspecified',
  '未标注',
  '未标注语言',
  'language unspecified',
};

/// Normalizes an explicit language code (or previously cached localized label)
/// to a canonical key in [_resourceLanguageLabels], or returns `null` when
/// unspecified/unrecognized.
String? normalizeResourceLanguageCode(String? raw, {String? path}) {
  final String trimmed = raw?.trim() ?? '';
  if (trimmed.isNotEmpty) {
    final String? fromZh = _chineseLabelToCanonical[trimmed];
    if (fromZh != null) return fromZh;

    final String lower = trimmed.toLowerCase();
    if (!_unspecifiedTokens.contains(lower)) {
      final String? fromEn = _englishLabelToCanonical[lower];
      if (fromEn != null) return fromEn;

      final String hyphenated = lower.replaceAll('_', '-');
      final String? exactAlias = _aliasToCanonical[hyphenated];
      if (exactAlias != null) return exactAlias;
      if (_resourceLanguageLabels.containsKey(hyphenated)) return hyphenated;

      final List<String> parts = hyphenated
          .split('-')
          .where((String part) => part.isNotEmpty)
          .toList(growable: false);
      if (parts.isNotEmpty) {
        final String primary = parts.first;
        if (primary == 'zh') {
          if (parts.contains('hant') ||
              parts.contains('tw') ||
              parts.contains('hk') ||
              parts.contains('mo')) {
            return 'zh-Hant';
          }
          if (parts.contains('hans') ||
              parts.contains('cn') ||
              parts.contains('sg')) {
            return 'zh-Hans';
          }
          return 'zh';
        }
        final String? primaryAlias = _aliasToCanonical[primary];
        if (primaryAlias != null) return primaryAlias;
        if (_resourceLanguageLabels.containsKey(primary)) return primary;
      }
    }
  }

  if (path != null && path.trim().isNotEmpty) {
    return _inferLanguageFromPath(path);
  }
  return null;
}

String? _inferLanguageFromPath(String path) {
  final String lower = path.replaceAll('\\', '/').toLowerCase();
  if (RegExp(r'(^|[/_.-])(zh[_-]?hant|zh[_-]?tw|zh[_-]?hk|z[_-]?hant)([/_.-]|$)')
      .hasMatch(lower)) {
    return 'zh-Hant';
  }
  if (RegExp(r'(^|[/_.-])(zh[_-]?hans|zh[_-]?cn|z[_-]?hans)([/_.-]|$)')
      .hasMatch(lower)) {
    return 'zh-Hans';
  }
  if (RegExp(r'(^|[/_.-])(zh|cn)([/_.-]|$)').hasMatch(lower)) {
    return 'zh';
  }
  if (RegExp(r'(^|[/_.-])en([/_.-]|$)').hasMatch(lower)) {
    return 'en';
  }
  for (final String code in const <String>[
    'ja',
    'ko',
    'de',
    'fr',
    'es',
    'it',
    'pt',
    'ru',
    'nl',
    'pl',
    'sv',
    'da',
    'no',
    'fi',
    'cs',
    'hu',
    'uk',
    'th',
    'vi',
    'ar',
    'tr',
    'mul',
  ]) {
    if (RegExp('(^|[/_.-])$code([/_.-]|\$)').hasMatch(lower)) {
      return code;
    }
  }
  return null;
}

/// Returns the user-facing localized label for a resource language tag.
String resourceLanguageLabel(
  String? raw, {
  required bool zh,
  bool compactUnknown = false,
  String? path,
}) {
  final String? canonical = normalizeResourceLanguageCode(raw, path: path);
  if (canonical != null) {
    final ({String zh, String en})? entry = _resourceLanguageLabels[canonical];
    if (entry != null) {
      return zh ? entry.zh : entry.en;
    }
  }
  if (compactUnknown) {
    return zh ? '未标注' : 'Unspecified';
  }
  return zh ? '未标注语言' : 'Language unspecified';
}

/// Preference rank used when selecting default documents (lower is preferred).
int resourceLanguageRank(String? raw, {required bool preferChinese}) {
  final String? canonical = normalizeResourceLanguageCode(raw);
  if (preferChinese) {
    return switch (canonical) {
      'zh-Hans' || 'zh' => 0,
      'zh-Hant' => 1,
      'mul' => 2,
      'en' => 3,
      _ => 4,
    };
  }
  return switch (canonical) {
    'en' => 0,
    'mul' => 1,
    'zh-Hans' || 'zh' => 2,
    'zh-Hant' => 3,
    _ => 4,
  };
}
