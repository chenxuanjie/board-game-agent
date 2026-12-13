import 'dart:convert';

import 'package:board_game_agent/features/assistant/services/app_agent_tools.dart';
import 'package:board_game_agent/features/assistant/services/markdown_rule_sections.dart';
import 'package:board_game_agent/features/assistant/services/rule_knowledge_retriever.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/asset_fakes.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';

void main() {
  test('rule tool caps the UTF-8 envelope without splitting matches', () {
    final result = buildRuleEvidenceToolResult([
      for (var i = 0; i < 12; i++)
        {
          'excerpt': '规则📘"\n' * 1200,
          'citations': [
            {'sourceId': 'doc-$i', 'lineStart': i + 1},
          ],
        },
    ]);
    expect(result.succeeded, isTrue);
    expect(
      utf8.encode(jsonEncode(result.toJson())).length,
      lessThanOrEqualTo(72 * 1024),
    );
    final matches = result.data!['matches'] as List;
    expect(matches, isNotEmpty);
    expect(matches.length, lessThan(12));
    expect(matches.first['citations'].single['sourceId'], 'doc-0');
  });

  test(
    'long rulebook retrieves late rules by query and recalls core overview sections',
    () async {
      final game = _game();
      final rules = [
        '# 游戏背景',
        for (var i = 0; i < 90; i++) ...['背景故事${'和角色传说' * 40}', ''],
        '# 开局设置',
        '每人领取指定手牌。',
        '',
        '# 回合流程',
        '玩家抽牌后选择保留或弃掉。',
        '',
        '# 结束与计分',
        '紫色奖章每枚抵扣三分。',
      ];
      final source = _Rules(rules.join('\r\n'));
      const retriever = RuleKnowledgeRetriever();
      Future<List<String?>> sections(String query) async {
        final hits = await retriever.retrieveForQuery(
          game: game,
          query: query,
          assetSourceConfigs: [],
          remoteAssetService: source,
        );
        if (query.startsWith('请问')) {
          expect(hits.first.section, '结束与计分');
          expect(hits.first.lineStart, rules.indexOf('# 结束与计分') + 1);
          expect(hits.first.lineEnd, rules.length);
          expect(
            retriever.citationFor(game, hits.first).quote,
            contains('紫色奖章'),
          );
        }
        return hits.map((hit) => hit.section).toList();
      }

      await sections('请问紫色奖章如何抵扣分数？');
      expect(
        await sections('讲讲游戏规则'),
        containsAll(['目录 / Contents', '开局设置', '回合流程', '结束与计分']),
      );
    },
  );

  test(
    'fenced headings do not alter the section path or source line numbers',
    () {
      final blocks = splitMarkdownRuleSections(
        '# 规则\n\n```txt\n# code\n```\n\n## 回合\n动作',
      );
      expect(blocks.map((block) => block.section), ['规则', '规则 > 回合']);
      expect(blocks.last.lineStart, 7);
      expect(blocks.last.lineEnd, 8);
    },
  );
}

class _Rules extends OfflineAssets {
  _Rules(this.text);
  final String text;
  @override
  bool get accessAllowed => true;
  @override
  Future<String?> loadTextFromAny({
    required List<AssetSourceConfig> sources,
    required List<String> remotePaths,
  }) async => remotePaths.single.contains('rulebook') ? text : null;
}

GameInfo _game() {
  return GameInfo(
    id: 'cabo',
    slug: 'cabo',
    title: 'Cabo',
    subtitle: 'Cabo',
    coverAssetPath: 'assets/games/cabo/images/cover.jpg',
    bannerAssetPath: 'assets/games/cabo/images/background.jpg',
    cardAccent: 0xFFCC6A2F,
    score: '7.0',
    scoreCountLabel: 'test',
    releaseYear: '2010',
    categoryLine: '竞争 / 记忆 / 卡牌',
    learningDifficulty: '3/10',
    perPlayerTime: '15-30 分钟',
    setupTime: '2 分钟',
    languageRequirement: '低',
    supportedPlayers: const <int>[2, 3, 4, 5],
    recommendedPlayer: 4,
    rankBadges: const <String>['2-5 人'],
    rulebookAssetPath: 'assets/games/cabo/docs/local/knowledge/rulebook_cn.md',
    faqAssetPath: 'assets/games/cabo/docs/local/knowledge/faq_cn.md',
    knowledgeAssetPaths: const <String>[
      'assets/games/cabo/docs/local/knowledge/rulebook_cn.md',
      'assets/games/cabo/docs/local/knowledge/faq_cn.md',
    ],
    heroTagline: '记住低分牌。',
    assistantIntro: '《Cabo》是一款节奏很快的记忆与推理卡牌游戏。',
    summary: '一款轻量记忆卡牌游戏。',
    mentorPitch: '适合边玩边问。',
    playTime: '15-30 分钟',
    playerCount: '2-5 人',
    complexity: '轻',
    roundFlow: const <String>['每位玩家有 4 张盖牌。', '轮到你时抽牌、替换或宣告 Cabo。'],
    assistantSkills: const <String>['解释 Cabo 宣告和配对规则'],
    quickPrompts: const <String>['喊 Cabo 后其他玩家还会行动吗？'],
  );
}
