import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/library/models/game_resource.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/catalog_empty_state.dart';
import '../shared/documents/document_viewer_launcher.dart';
import '../shared/library_catalog_status.dart';
import 'game_cover.dart';

/// A document index, rather than another filtered game search.
class MobileRuleMaterialsScreen extends ConsumerStatefulWidget {
  const MobileRuleMaterialsScreen({super.key});

  @override
  ConsumerState<MobileRuleMaterialsScreen> createState() =>
      _MobileRuleMaterialsScreenState();
}

class _MobileRuleMaterialsScreenState
    extends ConsumerState<MobileRuleMaterialsScreen> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<_RuleMaterial> _materials(GameInfo game) {
    final resources = game.resources.where(
      (resource) =>
          resource.enabled &&
          resource.isAvailable &&
          !resource.isInOthersDirectory &&
          resource.isRenderableDocument &&
          const {
            'rulebook',
            'how_to_play',
            'faq',
          }.contains(resource.documentType),
    );
    final items = resources
        .map(
          (resource) => _RuleMaterial(
            path: resource.assetPathFor(game.slug),
            type: resource.documentType,
            language: resource.language,
            official: resource.sourceClass == 'official',
          ),
        )
        .where((item) => item.path.isNotEmpty)
        .toList();
    if (items.isNotEmpty) return items;
    if (game.rulebookAssetPath.trim().isNotEmpty &&
        !isOtherStoragePath(game.rulebookAssetPath)) {
      items.add(
        _RuleMaterial(
          path: game.rulebookAssetPath,
          type: 'rulebook',
          language: '',
          official: false,
        ),
      );
    }
    if (game.faqAssetPath.trim().isNotEmpty &&
        !isOtherStoragePath(game.faqAssetPath)) {
      items.add(
        _RuleMaterial(
          path: game.faqAssetPath,
          type: 'faq',
          language: '',
          official: false,
        ),
      );
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(catalogProvider);
    ref.watch(catalogSnapshotProvider);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final palette = AppPalette.of(context);
    final query = _search.text.trim().toLowerCase();
    final entries = ref
        .read(catalogSnapshotProvider)
        .map((game) => (game: game, materials: _materials(game)))
        .where((entry) => entry.materials.isNotEmpty)
        .where(
          (entry) =>
              query.isEmpty ||
              <String>[
                entry.game.title,
                entry.game.subtitle,
                ...entry.game.aliases,
                ...entry.materials.map((item) => item.path),
              ].any((value) => value.toLowerCase().contains(query)),
        )
        .toList(growable: false);

    return Scaffold(
      key: const ValueKey('mobile-rule-materials-root'),
      backgroundColor: palette.pageBackground,
      appBar: AppBar(title: Text(copy.localized('规则资料', 'Rule materials'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: TextField(
                  key: const ValueKey('mobile-rule-materials-search'),
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: copy.localized(
                      '搜索游戏或资料',
                      'Search games or documents',
                    ),
                    prefixIcon: const Icon(Icons.search_rounded),
                  ),
                ),
              ),
              if (ref.read(catalogProvider.notifier).gameCatalogFailed &&
                  ref.read(catalogSnapshotProvider).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: LibraryCatalogStatus(),
                ),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: CatalogEmptyState(
                          emptyMessage: copy.localized(
                            query.isEmpty ? '暂无规则资料' : '没有找到规则资料',
                            query.isEmpty
                                ? 'No rule materials yet'
                                : 'No rule materials found',
                          ),
                          onClear: query.isEmpty
                              ? null
                              : () => setState(_search.clear),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: entries.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          return Card(
                            child: ExpansionTile(
                              key: ValueKey(
                                'mobile-rule-game-${entry.game.id}',
                              ),
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: SizedBox(
                                  width: 38,
                                  height: 46,
                                  child: MobileGameCover(game: entry.game),
                                ),
                              ),
                              title: Text(entry.game.title),
                              subtitle: Text(
                                copy.localized(
                                  '${entry.materials.length} 份资料',
                                  '${entry.materials.length} documents',
                                ),
                              ),
                              children: [
                                for (final item in entry.materials)
                                  ListTile(
                                    key: ValueKey(
                                      'mobile-rule-document-${item.path}',
                                    ),
                                    leading: Icon(
                                      item.path.toLowerCase().endsWith('.pdf')
                                          ? Icons.picture_as_pdf_outlined
                                          : Icons.article_outlined,
                                    ),
                                    title: Text(item.title(copy.isChinese)),
                                    subtitle: Text(
                                      item.description(copy.isChinese),
                                    ),
                                    trailing: const Icon(
                                      Icons.chevron_right_rounded,
                                    ),
                                    onTap: () => DocumentViewerLauncher.open(
                                      context,

                                      document: ResolvedDocument(
                                        remotePath: item.path,
                                        renderType:
                                            item.path.toLowerCase().endsWith(
                                              '.pdf',
                                            )
                                            ? DocumentRenderType.pdf
                                            : DocumentRenderType.markdown,
                                        label: item.title(copy.isChinese),
                                      ),
                                      title:
                                          '${entry.game.title} · ${item.title(copy.isChinese)}',
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RuleMaterial {
  const _RuleMaterial({
    required this.path,
    required this.type,
    required this.language,
    required this.official,
  });

  final String path;
  final String type;
  final String language;
  final bool official;

  String title(bool zh) => switch (type) {
    'faq' => zh ? '常见问题' : 'FAQ',
    'how_to_play' => zh ? '玩法说明' : 'How to play',
    _ => zh ? '规则书' : 'Rulebook',
  };

  String description(bool zh) {
    final languageLabel = switch (language.toLowerCase()) {
      'cn' || 'zh' => zh ? '中文' : 'Chinese',
      'en' => zh ? '英文' : 'English',
      'de' => zh ? '德文' : 'German',
      _ => zh ? '未标注语言' : 'Language unspecified',
    };
    final source = official
        ? (zh ? '官方原件' : 'Official source')
        : (zh ? '整理资料' : 'Prepared material');
    return '$languageLabel · $source';
  }
}
