import 'package:flutter/material.dart';
import '../../features/games/models/game_info.dart';
import '../../features/library/state/update_history.dart';
import '../../features/library/models/remote_library_update.dart';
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
  final VoidCallback rules, expansions;
  @override
  State<PublicationBanner> createState() => _PublicationBannerState();
}

class _PublicationBannerState extends State<PublicationBanner> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final c = widget.batch.changes
        .where((c) => c.path == 'editions/${game.id}')
        .firstOrNull;
    if (c == null || c.kind == RemoteLibraryChangeKind.disabled) {
      return const SizedBox.shrink();
    }
    final fresh = c.kind == RemoteLibraryChangeKind.added;
    final d = widget.batch.date.toLocal();
    final date = d.year > 1970 ? '${d.month} 月 ${d.day} 日' : '';
    final scheme = Theme.of(context).colorScheme;
    final color = fresh
        ? (scheme.brightness == Brightness.dark
              ? const Color(0xff90dbaf)
              : const Color(0xff236749))
        : scheme.primary;
    final faq = game.resources
        .where(
          (r) =>
              r.isStructuredFaq &&
              r.assetPathFor(game.slug) == game.faqAssetPath,
        )
        .firstOrNull;
    final body = Material(
      color: color.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle(
        style: TextStyle(color: color, fontSize: 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: fresh ? null : () => setState(() => expanded = !expanded),
              child: Container(
                constraints: BoxConstraints(minHeight: fresh ? 36 : 42),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: fresh
                    ? Wrap(
                        spacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: color,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  'NEW',
                                  style: TextStyle(
                                    color: scheme.surface,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const Text('新上架桌游'),
                            ],
                          ),
                          if (date.isNotEmpty) Text('$date入库'),
                        ],
                      )
                    : Row(
                        children: [
                          Icon(
                            Icons.auto_awesome_outlined,
                            size: 16,
                            color: color,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              c.fields.isEmpty
                                  ? '资料已更新'
                                  : '已更新 · ${c.fields.join('、')}',
                            ),
                          ),
                          Icon(
                            expanded ? Icons.expand_less : Icons.expand_more,
                            color: color,
                          ),
                        ],
                      ),
              ),
            ),
            if (!fresh && expanded)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (date.isNotEmpty) Text(date),
                    if (c.fields.contains('规则书') &&
                        game.rulebookAssetPath.isNotEmpty)
                      TextButton(
                        onPressed: widget.rules,
                        child: const Text('阅读规则书'),
                      ),
                    if (c.fields.contains('常见问题') && faq != null)
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => StructuredFaqScreen(
                              remotePath: game.faqAssetPath,
                              title: '常见问题',
                              sha256: faq.sha256,
                            ),
                          ),
                        ),
                        child: const Text('查看 FAQ'),
                      ),
                    if (c.fields.contains('扩展') && game.expansions.isNotEmpty)
                      TextButton(
                        onPressed: widget.expansions,
                        child: const Text('查看扩展'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: MediaQuery.disableAnimationsOf(context)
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
                scale: .98 + .02 * v,
                child: Stack(
                  children: [
                    child!,
                    if (fresh && x > 0 && x < 1)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: FractionallySizedBox(
                              alignment: Alignment(x * 3 - 1.5, 0),
                              widthFactor: .25,
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    transform: GradientRotation(.35),
                                    colors: [
                                      Colors.transparent,
                                      Color(0x44ffffff),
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
