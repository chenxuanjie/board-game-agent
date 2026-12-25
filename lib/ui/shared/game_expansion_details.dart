import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/app_language.dart';
import '../../core/theme/app_palette.dart';
import '../../features/games/models/game_info.dart';
import '../../features/library/models/game_resource.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../desktop/desktop_resolved_image.dart';
import 'documents/document_viewer_launcher.dart';

class GameExpansionDetails extends ConsumerWidget {
  const GameExpansionDetails(
    this.game, {
    super.key,
    this.compact = false,
    this.onAskAi,
  });
  final GameInfo game;
  final bool compact;
  final VoidCallback? onAskAi;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zh = ref.watch(appLanguageProvider) == AppLanguage.zhHans;
    if (game.expansions.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final scroll = compact && game.expansions.length > 1;
        final columns = compact
            ? 1
            : (box.maxWidth / 320).floor().clamp(1, game.expansions.length);
        final width = scroll
            ? box.maxWidth * .86
            : (box.maxWidth - 12 * (columns - 1)) / columns;
        Widget card(GameExpansion e) {
          final data = _Details(game, e, zh);
          return SizedBox(
            width: width,
            child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              elevation: 0,
              color: AppPalette.of(context).surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: AppPalette.of(context).outline),
              ),
              child: InkWell(
                key: ValueKey('dlc-${e.id}'),
                onTap: () async {
                  final ask = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) =>
                          _ExpansionPage(data: data, canAsk: onAskAi != null),
                    ),
                  );
                  if (ask == true && context.mounted) onAskAi?.call();
                },
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: compact ? 64 : 84,
                        height: compact ? 100 : 118,
                        child: data.image(
                          context,
                          data.cover,
                          fit: BoxFit.contain,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.name(zh),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            if (data.meta.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                child: Text(
                                  data.meta,
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                            if (data.tag.isNotEmpty)
                              Text(
                                data.tag,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        final cards = game.expansions.map(card).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (compact) ...[
              Text(
                'DLC',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
            ],
            if (scroll)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(spacing: 12, children: cards),
              )
            else
              Wrap(spacing: 12, runSpacing: 12, children: cards),
          ],
        );
      },
    );
  }
}

class _Details {
  _Details(this.game, this.expansion, this.zh);
  final GameInfo game;
  final GameExpansion expansion;
  final bool zh;
  late final locale = expansion.locale(zh);
  late final resources =
      game.resources
          .where(
            (r) =>
                r.expansionId == expansion.id &&
                r.enabled &&
                r.isAvailable &&
                !r.isInOthersDirectory,
          )
          .toList()
        ..sort((a, b) => a.priority.compareTo(b.priority));
  late final images = resources
      .where(
        (r) =>
            const {'jpg', 'jpeg', 'png', 'webp'}.contains(r.format) &&
            r.documentType != 'faq_inline' &&
            !r.path.contains('/faq/'),
      )
      .toList();
  GameResource? role(String kind) => images
      .where((r) => r.documentType == kind || r.fileName.startsWith('$kind.'))
      .firstOrNull;
  GameResource? get cover => role('cover') ?? images.firstOrNull;
  late final gallery = <GameResource>{
    ?role('hero'),
    ...images.where((r) => r != cover),
    ?cover,
  }.toList();
  String get summary => locale['summary'] as String? ?? '';
  String get tag => locale['hero_tagline'] as String? ?? summary;
  String get meta => [
    if (expansion.score.isNotEmpty) '★ ${expansion.score}',
    if (expansion.year.isNotEmpty) expansion.year,
    for (final k in ['player_count', 'play_time'])
      if ((locale[k] ?? '') != '') locale[k],
  ].join('  ·  ');
  Widget image(
    BuildContext context,
    GameResource? resource, {
    BoxFit fit = BoxFit.cover,
  }) => resource == null
      ? const Icon(Icons.extension_outlined, size: 36)
      : DesktopResolvedImage(
          assetPath: resource.assetPathFor(game.slug),
          palette: AppPalette.of(context),
          fit: fit,
        );
}

class _ExpansionPage extends StatefulWidget {
  const _ExpansionPage({required this.data, required this.canAsk});
  final _Details data;
  final bool canAsk;
  @override
  State<_ExpansionPage> createState() => _ExpansionPageState();
}

class _ExpansionPageState extends State<_ExpansionPage> {
  int index = 0;
  final controller = PageController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final e = d.expansion;
    final zh = d.zh;
    final theme = Theme.of(context);
    final gallery = d.gallery;
    final docs = d.resources.where((r) => r.isRenderableDocument);
    final designers = (d.locale['designers'] as List? ?? []).join('、');
    final names = {
      for (final item in d.game.expansions) item.id: item.name(zh),
    };
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Text(
        text,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    Widget pictures() => Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: AppPalette.of(context).surfaceContainer,
              child: PageView.builder(
                controller: controller,
                itemCount: gallery.length,
                onPageChanged: (n) => setState(() => index = n),
                itemBuilder: (context, i) =>
                    d.image(context, gallery[i], fit: BoxFit.contain),
              ),
            ),
          ),
        ),
        if (gallery.length > 1) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                for (int i = 0; i < gallery.length; i++)
                  Semantics(
                    button: true,
                    selected: index == i,
                    label: '${i + 1} / ${gallery.length}',
                    child: InkWell(
                      onTap: () => controller.jumpToPage(i),
                      child: Container(
                        width: 78,
                        height: 52,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            width: 2,
                            color: index == i
                                ? theme.colorScheme.primary
                                : Colors.transparent,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: d.image(context, gallery[i]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
    Widget intro() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          e.name(zh),
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        if (e.titles['en'] != null && e.titles['en'] != e.name(zh))
          Text(e.titles['en']!, style: theme.textTheme.titleMedium),
        if (d.meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(d.meta, style: theme.textTheme.titleSmall),
          ),
        if (designers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(designers),
          ),
        if (d.summary.isNotEmpty) ...[
          heading(zh ? '扩展介绍' : 'Overview'),
          Text(
            d.summary,
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
          ),
        ],
        if (e.requires.isNotEmpty) ...[
          heading(zh ? '需要同时启用' : 'Requires'),
          Text(e.requires.map((id) => names[id] ?? id).join('、')),
        ],
        if (e.incompatible.isNotEmpty) ...[
          heading(zh ? '不可同时启用' : 'Incompatible'),
          Text(e.incompatible.map((id) => names[id] ?? id).join('、')),
        ],
        if (widget.canAsk)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(zh ? '打开本体 AI 助手' : 'Open base game assistant'),
            ),
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(title: const Text('DLC')),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextButton.icon(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.layers_outlined),
                      label: Text(
                        '${zh ? "所属本体" : "Base game"} · ${d.game.title}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, box) {
                        if (gallery.isEmpty) return intro();
                        if (box.maxWidth < 760) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              pictures(),
                              const SizedBox(height: 20),
                              intro(),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 6, child: pictures()),
                            const SizedBox(width: 32),
                            Expanded(flex: 5, child: intro()),
                          ],
                        );
                      },
                    ),
                    if (docs.isNotEmpty) ...[
                      heading(zh ? '规则资料' : 'Rules'),
                      Card(
                        margin: EdgeInsets.zero,
                        elevation: 0,
                        color: AppPalette.of(context).surfaceContainer,
                        child: Column(
                          children: [
                            for (final r in docs)
                              ListTile(
                                leading: Icon(
                                  r.isStructuredFaq
                                      ? Icons.quiz_outlined
                                      : Icons.menu_book_outlined,
                                ),
                                title: Text(
                                  r.isStructuredFaq ? 'FAQ' : r.fileName,
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () => DocumentViewerLauncher.open(
                                  context,
                                  title: r.isStructuredFaq ? 'FAQ' : r.fileName,
                                  document: ResolvedDocument(
                                    remotePath: r.assetPathFor(d.game.slug),
                                    sha256: r.sha256,
                                    renderType: r.isStructuredFaq
                                        ? DocumentRenderType.faqJson
                                        : r.isMarkdown
                                        ? DocumentRenderType.markdown
                                        : DocumentRenderType.pdf,
                                    label: r.fileName,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
