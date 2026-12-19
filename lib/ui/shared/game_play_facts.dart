import 'package:flutter/material.dart';
import '../../core/localization/app_copy.dart';
import '../../features/games/models/game_info.dart';

class GamePlayFacts extends StatelessWidget {
  const GamePlayFacts({
    super.key,
    required this.game,
    required this.copy,
    this.showCredits = false,
  });
  final bool showCredits;
  final GameInfo game;
  final AppCopy copy;

  String _players(List<int> players) {
    if (players.isEmpty) return '';
    final range =
        players.length > 1 &&
        players.last - players.first + 1 == players.length;
    final value = range
        ? '${players.first}–${players.last}'
        : players.join(copy.localized('、', ', '));
    return copy.localized('$value 人', value);
  }

  String _size(num w, num h) {
    String mm(num n) => n == n.round() ? n.round().toString() : n.toString();
    return '${mm(w)} × ${mm(h)} mm';
  }

  @override
  Widget build(BuildContext context) {
    final t = copy.localized;
    final data = game.playDetails;
    final theme = Theme.of(context);
    final children = <Widget>[];
    void section(String title, List<(String, String?)> entries) {
      final values = entries.where(
        (e) => !const {'', '-', '—'}.contains(e.$2?.trim() ?? ''),
      );
      if (values.isEmpty) return;
      if (children.isNotEmpty) children.add(const Divider(height: 26));
      children.add(
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      );
      for (final (label, value) in values) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: Text(
                    value!,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    section(t('游戏信息', 'Game details'), [
      (t('发行年份', 'Released'), game.releaseYear),
      (t('版本', 'Edition'), game.editionLabel),
      if (game.keywords.isNotEmpty) (t('分类', 'Category'), game.categoryLine),
      if (showCredits) ...[
        (t('设计师', 'Designers'), game.designers.join(t('、', ', '))),
        (t('发行', 'Publishers'), game.publishers.join(t('、', ', '))),
      ],
      (t('推荐人数', 'Best with'), _players(data.recommendedPlayers)),
      (t('学习难度', 'Difficulty'), game.learningDifficulty),
      (t('准备时间', 'Setup'), game.setupTime),
      (t('人均时长', 'Per player'), game.perPlayerTime),
      (t('语言需求', 'Language'), game.languageRequirement),
      (t('回合流程', 'Turn order'), game.roundFlow.firstOrNull),
    ]);
    section(t('游玩条件', 'Play requirements'), [
      if (data.minimumAge != null) (t('建议年龄', 'Ages'), '${data.minimumAge}+'),
      (
        t('便携性', 'Portability'),
        switch (data.portability) {
          'portable' => t('方便携带', 'Portable'),
          'moderate' => t('携带一般', 'Moderate'),
          'bulky' => t('不便携带', 'Bulky'),
          _ => null,
        },
      ),
      (
        t('桌面要求', 'Table space'),
        switch (data.tableSpace) {
          'small' => t('小桌', 'Small'),
          'medium' => t('中桌', 'Medium'),
          'large' => t('大桌', 'Large'),
          'extra_large' => t('超大桌', 'Extra large'),
          _ => null,
        },
      ),
    ]);
    final cards = data.cardSizes;
    final knownTotal = cards.isNotEmpty && cards.every((c) => c.count != null)
        ? cards.fold<int>(0, (total, c) => total + c.count!)
        : null;
    section(t('卡牌与配件', 'Cards & components'), [
      for (final c in cards) ...[
        (
          t('卡牌尺寸', 'Card size'),
          [
            _size(c.width, c.height),
            if (c.count != null) t('${c.count} 张', '${c.count} cards'),
          ].join(' · '),
        ),
        (
          t('卡套规格', 'Sleeves'),
          [
            if (c.specification != null) c.specification!,
            if (c.sleeveWidth != null && c.sleeveHeight != null)
              _size(c.sleeveWidth!, c.sleeveHeight!),
          ].join(' · '),
        ),
      ],
      for (final p in data.components)
        if (p.unit != 'card' ||
            p.count != knownTotal ||
            data.components.where((item) => item.unit == 'card').length > 1)
          (p.name[copy.language.name]!, '× ${p.count}'),
    ]);
    if (children.isEmpty) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
