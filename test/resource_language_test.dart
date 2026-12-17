import 'package:board_game_agent/features/library/models/resource_language.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps common BCP-47, legacy, and regional language codes in zh and en', () {
    const cases = <(String, String, String)>[
      ('zh-Hans', '简体中文', 'Simplified Chinese'),
      ('zh_CN', '简体中文', 'Simplified Chinese'),
      ('zh-Hant', '繁体中文', 'Traditional Chinese'),
      ('zh-TW', '繁体中文', 'Traditional Chinese'),
      ('zh-HK', '繁体中文', 'Traditional Chinese'),
      ('zh', '中文', 'Chinese'),
      ('cn', '中文', 'Chinese'),
      ('en', '英文', 'English'),
      ('en-US', '英文', 'English'),
      ('ja', '日文', 'Japanese'),
      ('jp', '日文', 'Japanese'),
      ('ko', '韩文', 'Korean'),
      ('de-DE', '德文', 'German'),
      ('fr-CA', '法文', 'French'),
      ('es-419', '西班牙文', 'Spanish'),
      ('it', '意大利文', 'Italian'),
      ('pt-BR', '葡萄牙文', 'Portuguese'),
      ('ru', '俄文', 'Russian'),
      ('nl', '荷兰文', 'Dutch'),
      ('pl', '波兰文', 'Polish'),
      ('sv', '瑞典文', 'Swedish'),
      ('da', '丹麦文', 'Danish'),
      ('nb', '挪威文', 'Norwegian'),
      ('fi', '芬兰文', 'Finnish'),
      ('cs', '捷克文', 'Czech'),
      ('hu', '匈牙利文', 'Hungarian'),
      ('uk', '乌克兰文', 'Ukrainian'),
      ('th', '泰文', 'Thai'),
      ('vi', '越南文', 'Vietnamese'),
      ('ar', '阿拉伯文', 'Arabic'),
      ('tr', '土耳其文', 'Turkish'),
      ('el', '希腊文', 'Greek'),
      ('he', '希伯来文', 'Hebrew'),
      ('id', '印尼文', 'Indonesian'),
      ('ms', '马来文', 'Malay'),
      ('mul', '多语言', 'Multilingual'),
      ('multi', '多语言', 'Multilingual'),
    ];
    for (final (code, zhLabel, enLabel) in cases) {
      expect(resourceLanguageLabel(code, zh: true), zhLabel, reason: code);
      expect(resourceLanguageLabel(code, zh: false), enLabel, reason: code);
      // Cached Chinese labels round-trip to English cleanly as well.
      expect(
        resourceLanguageLabel(zhLabel, zh: false),
        enLabel,
        reason: 'round-trip $zhLabel',
      );
    }
  });

  test('falls back to path hints and handles unspecified tags cleanly', () {
    expect(
      resourceLanguageLabel(
        'none',
        zh: true,
        path: 'raw/original-zh-hant-2019-ekek01cnt.pdf',
      ),
      '繁体中文',
    );
    expect(
      resourceLanguageLabel(
        '',
        zh: false,
        path: 'docs/official/rules/rulebook_ja.pdf',
      ),
      'Japanese',
    );
    expect(resourceLanguageLabel('und', zh: true), '未标注语言');
    expect(
      resourceLanguageLabel('und', zh: true, compactUnknown: true),
      '未标注',
    );
    expect(resourceLanguageLabel('', zh: false), 'Language unspecified');
    expect(
      resourceLanguageLabel('', zh: false, compactUnknown: true),
      'Unspecified',
    );
  });

  test('ranks zh-Hans, zh-Hant, mul, en, and other languages consistently', () {
    expect(resourceLanguageRank('zh-Hans', preferChinese: true), 0);
    expect(resourceLanguageRank('zh-Hant', preferChinese: true), 1);
    expect(resourceLanguageRank('mul', preferChinese: true), 2);
    expect(resourceLanguageRank('en-US', preferChinese: true), 3);
    expect(resourceLanguageRank('ja', preferChinese: true), 4);

    expect(resourceLanguageRank('en-GB', preferChinese: false), 0);
    expect(resourceLanguageRank('mul', preferChinese: false), 1);
    expect(resourceLanguageRank('zh-Hans', preferChinese: false), 2);
    expect(resourceLanguageRank('zh-Hant', preferChinese: false), 3);
    expect(resourceLanguageRank('de', preferChinese: false), 4);
  });
}
