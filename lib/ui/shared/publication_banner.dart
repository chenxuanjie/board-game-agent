import 'package:flutter/material.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/palette_registry.dart';
import '../../features/games/models/game_info.dart';
import '../../features/library/models/remote_library_update.dart';
import '../../features/library/state/update_history.dart';
import 'documents/structured_faq_screen.dart';

class PublicationBanner extends StatefulWidget {
  const PublicationBanner({
    super.key,
    required this.game,
    required this.batch,
    required this.rules,
    required this.expansions,
  });

  final GameInfo game;
  final UpdateBatch batch;
  final VoidCallback rules;
  final VoidCallback expansions;

  @override
  State<PublicationBanner> createState() => _PublicationBannerState();
}

final class _BannerChangeItem {
  const _BannerChangeItem({
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.primary = false,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? actionLabel;
  final bool primary;
  final VoidCallback? onAction;
}

class _PublicationBannerState extends State<PublicationBanner> {
  bool _expanded = false;
  bool _dismissed = false;

  AppPalette _paletteOf(BuildContext context) =>
      Theme.of(context).extension<AppPaletteThemeExtension>()?.palette ??
      PaletteRegistry.warmwoodStudy;

  List<_BannerChangeItem> _buildChangeItems(
    BuildContext context,
    GameInfo game,
    List<String> fields,
  ) {
    final faq = game.resources
        .where(
          (r) =>
              r.isStructuredFaq &&
              r.assetPathFor(game.slug) == game.faqAssetPath,
        )
        .firstOrNull;
    final items = <_BannerChangeItem>[];
    var assignedPrimary = false;
    for (final field in fields) {
      switch (field) {
        case '规则书':
          final canJump = game.rulebookAssetPath.isNotEmpty;
          final isPrimary = canJump && !assignedPrimary;
          if (isPrimary) assignedPrimary = true;
          items.add(
            _BannerChangeItem(
              icon: Icons.menu_book_rounded,
              title: '规则书已更新',
              description: '已同步最新版规则书文档',
              actionLabel: canJump ? '阅读规则书' : null,
              primary: isPrimary,
              onAction: canJump ? widget.rules : null,
            ),
          );
        case '常见问题':
          final canJump = faq != null;
          final isPrimary = canJump && !assignedPrimary;
          if (isPrimary) assignedPrimary = true;
          items.add(
            _BannerChangeItem(
              icon: Icons.help_outline_rounded,
              title: '常见问题（FAQ）已更新',
              description: '已更新对局高频判例与常见问题',
              actionLabel: canJump ? '查看 FAQ' : null,
              primary: isPrimary,
              onAction: canJump
                  ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => StructuredFaqScreen(
                          remotePath: game.faqAssetPath,
                          title: '常见问题',
                          sha256: faq.sha256,
                        ),
                      ),
                    )
                  : null,
            ),
          );
        case '扩展':
          final canJump = game.expansions.isNotEmpty;
          final isPrimary = canJump && !assignedPrimary;
          if (isPrimary) assignedPrimary = true;
          items.add(
            _BannerChangeItem(
              icon: Icons.extension_rounded,
              title: '扩展资料已更新',
              description: '已更新扩展模块清单与相关规则入口',
              actionLabel: canJump ? '跳到扩展区' : null,
              primary: isPrimary,
              onAction: canJump ? widget.expansions : null,
            ),
          );
        case '封面与图集':
        case '图片':
          items.add(
            const _BannerChangeItem(
              icon: Icons.image_outlined,
              title: '封面与图集已更新',
              description: '已同步最新的桌游封面或组件预览图',
            ),
          );
        case '资料':
          items.add(
            const _BannerChangeItem(
              icon: Icons.description_outlined,
              title: '参考资料已更新',
              description: '已同步补充文档与辅助资料内容',
            ),
          );
        case '基础信息':
          items.add(
            const _BannerChangeItem(
              icon: Icons.info_outline_rounded,
              title: '基础信息已更新',
              description: '已更新桌游简介、基础属性或配件说明',
            ),
          );
        default:
          items.add(
            _BannerChangeItem(
              icon: Icons.auto_awesome_outlined,
              title: '$field已更新',
              description: '已同步最新发布的桌游资料内容',
            ),
          );
      }
    }
    if (items.isEmpty) {
      items.add(
        const _BannerChangeItem(
          icon: Icons.info_outline_rounded,
          title: '基础信息已更新',
          description: '已同步最新发布的桌游介绍或资料内容',
        ),
      );
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final change = widget.batch.changes
        .where((c) => c.path == 'editions/${game.id}')
        .firstOrNull;
    if (change == null || change.kind == RemoteLibraryChangeKind.disabled) {
      return const SizedBox.shrink();
    }

    final reducedMotion = AppMotion.reduced(context);
    if (_dismissed) {
      return const SizedBox.shrink();
    }

    final palette = _paletteOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fresh = change.kind == RemoteLibraryChangeKind.added;
    final d = widget.batch.date.toLocal();
    final date = d.year > 1970 ? '${d.month} 月 ${d.day} 日' : '';
    final newAccent = palette.success;
    final revisionAccent = isDark ? palette.warning : palette.secondary;
    final revisionLeadIconColor = isDark ? palette.warning : palette.primary;
    final revisionSurfaceAccent = isDark ? palette.warning : palette.primary;

    final bannerBg = fresh
        ? newAccent.withValues(alpha: isDark ? 0.14 : 0.10)
        : (isDark
              ? (_expanded
                    ? Color.alphaBlend(
                        revisionSurfaceAccent.withValues(alpha: 0.08),
                        palette.surfaceContainer,
                      )
                    : Color.alphaBlend(
                        revisionSurfaceAccent.withValues(alpha: 0.10),
                        palette.surfaceContainer,
                      ))
              : (_expanded
                    ? Color.alphaBlend(
                        revisionSurfaceAccent.withValues(alpha: 0.06),
                        palette.surface,
                      )
                    : revisionSurfaceAccent.withValues(alpha: 0.08)));
    final bannerBorder = fresh
        ? newAccent.withValues(alpha: isDark ? 0.30 : 0.24)
        : revisionSurfaceAccent.withValues(alpha: isDark ? 0.28 : 0.22);
    final fields = change.fields
        .map((f) => f.trim())
        .where((f) => f.isNotEmpty)
        .map((f) => f == '图片' ? '封面与图集' : f)
        .toSet()
        .toList();
    if (fields.isEmpty) fields.add('基础信息');
    final changeItems = fresh
        ? const <_BannerChangeItem>[]
        : _buildChangeItems(context, game, fields);

    final Widget content = fresh
        ? Container(
            key: const ValueKey('publication-banner-new'),
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: newAccent.withValues(alpha: isDark ? 0.22 : 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'NEW',
                    style: TextStyle(
                      color: newAccent,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.45,
                      height: 1.25,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '新上架桌游',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: newAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (date.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    '$date入库',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          )
        : Column(
            key: const ValueKey('publication-banner-revision'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                key: const ValueKey('publication-banner-toggle'),
                onTap: () => setState(() => _expanded = !_expanded),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.fromLTRB(13, 8, 10, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 15,
                        color: revisionLeadIconColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                          child: _expanded
                              ? Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 8,
                                  children: [
                                    Text(
                                      date.isEmpty ? '本次更新' : '本次更新 · $date',
                                    ),
                                    Text(
                                      '共 ${changeItems.length} 项',
                                      style: TextStyle(
                                        color: palette.textSecondary,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                )
                              : _Summary(fields),
                        ),
                      ),
                      const SizedBox(width: 6),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 19,
                          color: _expanded
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedSize(
                duration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _expanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 11),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Divider(
                              height: 1,
                              color: palette.outline.withValues(alpha: 0.35),
                            ),
                            const SizedBox(height: 8),
                            for (var i = 0; i < changeItems.length; i++) ...[
                              if (i > 0) const SizedBox(height: 7),
                              _ChangeItemCard(
                                item: changeItems[i],
                                palette: palette,
                                accentColor: revisionAccent,
                                isDark: isDark,
                              ),
                            ],
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                const Spacer(),
                                TextButton(
                                  key: const ValueKey(
                                    'publication-banner-dismiss',
                                  ),
                                  onPressed: () =>
                                      setState(() => _dismissed = true),
                                  style: TextButton.styleFrom(
                                    foregroundColor: revisionAccent,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    minimumSize: const Size(48, 48),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text(
                                    '知道了',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          );

    final body = AnimatedContainer(
      duration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: bannerBg,
        borderRadius: BorderRadius.circular(_expanded ? 16 : 14),
        border: Border.all(color: bannerBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(color: Colors.transparent, child: content),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: reducedMotion
            ? Duration.zero
            : const Duration(milliseconds: 960),
        child: body,
        builder: (context, t, child) {
          final entry = (t * 960 / 380).clamp(0.0, 1.0);
          final v = Curves.easeOutBack.transform(entry);
          final x = (t * 960 - 160) / 800;
          return Opacity(
            opacity: entry,
            child: Transform.translate(
              offset: Offset(0, -8 * (1 - v)),
              child: Transform.scale(
                scale: 0.98 + 0.02 * v,
                child: Stack(
                  children: [
                    child!,
                    if (x > 0 && x < 1)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              _expanded ? 16 : 14,
                            ),
                            child: FractionallySizedBox(
                              alignment: Alignment(x * 3 - 1.5, 0),
                              widthFactor: 0.25,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    transform: const GradientRotation(0.35),
                                    colors: [
                                      Colors.transparent,
                                      (isDark
                                              ? (fresh
                                                    ? newAccent
                                                    : palette.warning)
                                              : Colors.white)
                                          .withValues(
                                            alpha: isDark ? 0.16 : 0.32,
                                          ),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ChangeItemCard extends StatelessWidget {
  const _ChangeItemCard({
    required this.item,
    required this.palette,
    required this.accentColor,
    required this.isDark,
  });

  final _BannerChangeItem item;
  final AppPalette palette;
  final Color accentColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final cardBg = isDark
        ? palette.surface.withValues(alpha: 0.72)
        : palette.surface.withValues(alpha: 0.88);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : palette.outline.withValues(alpha: 0.45);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: palette.surfaceVariant,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(item.icon, size: 15, color: accentColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  item.description,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: palette.textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          if (item.actionLabel != null && item.onAction != null) ...[
            const SizedBox(width: 8),
            InkWell(
              onTap: item.onAction,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: item.primary
                      ? palette.primary
                      : palette.surfaceVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.actionLabel!,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: item.primary
                            ? palette.onPrimary
                            : palette.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: item.primary
                          ? palette.onPrimary
                          : palette.textPrimary,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class ExpansionTarget extends StatefulWidget {
  const ExpansionTarget({super.key, required this.child});
  final Widget child;
  @override
  State<ExpansionTarget> createState() => ExpansionTargetState();
}

class ExpansionTargetState extends State<ExpansionTarget> {
  bool highlighted = false;
  Future<void> reveal() async {
    await Scrollable.ensureVisible(
      context,
      alignment: .15,
      duration: const Duration(milliseconds: 280),
    );
    if (!mounted) return;
    setState(() => highlighted = true);
    await Future<void>.delayed(const Duration(milliseconds: 850));
    if (mounted) setState(() => highlighted = false);
  }

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 180),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      color: Theme.of(
        context,
      ).colorScheme.primary.withValues(alpha: highlighted ? .12 : 0),
    ),
    child: widget.child,
  );
}

void revealExpansion(GlobalKey<ExpansionTargetState> key) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    key.currentState?.reveal();
  });
}

class _Summary extends StatelessWidget {
  const _Summary(this.fields);
  final List<String> fields;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final count = fields.length;
      final options = [
        '已更新 · ${fields.take(2).join('、')}${count > 2 ? ' 等 $count 项' : ''}',
        if (count > 1) '已更新 · ${fields.first} 等 $count 项',
        '已更新 · 共 $count 项',
      ];
      for (final label in options) {
        final painter = TextPainter(
          text: TextSpan(
            text: label,
            style: DefaultTextStyle.of(context).style,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout(maxWidth: constraints.maxWidth);
        final fits = !painter.didExceedMaxLines;
        painter.dispose();
        if (fits) return Text(label);
      }
      return Text('共 $count 项');
    },
  );
}
