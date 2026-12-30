enum AiAnswerMode {
  officialOnly('official_only'),
  libraryAll('library_all'),
  smartSupplement('smart_supplement');

  const AiAnswerMode(this.code);
  final String code;
}

extension AiAnswerModeX on AiAnswerMode {
  static AiAnswerMode fromCode(
    String? code, {
    required AiAnswerMode fallback,
  }) => switch (code) {
    'knowledge_only' || 'library_all' => AiAnswerMode.libraryAll,
    'official_only' => AiAnswerMode.officialOnly,
    'knowledge_then_direct' ||
    'smart_supplement' => AiAnswerMode.smartSupplement,
    _ => fallback,
  };
}

const webSearchPrefixZh = '联网搜索：';
const webSearchPrefixEn = 'Web search: ';
