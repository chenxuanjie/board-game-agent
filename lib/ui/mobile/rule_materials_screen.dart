import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/library/models/game_resource.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/library/models/resource_language.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/catalog_empty_state.dart';
import '../shared/documents/document_viewer_launcher.dart';
import '../shared/library_catalog_status.dart';
import 'keyboard_first_back.dart';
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
    final Set<String> suppressedLegacyFaqs =
        GameResource.suppressedLegacyFaqIds(game.resources);
    final resources = game.resources
        .where(
          (resource) =>
              resource.enabled &&
              resource.isAvailable &&
              !resource.isInOthersDirectory &&
              resource.isRenderableDocument &&
              const {
                'rulebook',
                'how_to_play',
                'faq',
              }.contains(resource.documentType) &&
              !(resource.documentType == 'faq' &&
                  !resource.isStructuredFaq &&
                  suppressedLegacyFaqs.contains(resource.id)),
        )
        .toList();
    resources.sort((a, b) {
      if (a.documentType == 'faq' && b.documentType == 'faq') {
        final int structured = (a.isStructuredFaq ? 0 : 1).compareTo(
          b.isStructuredFaq ? 0 : 1,
        );
        if (structured != 0) return structured;
      }
      return 0;
    });
    final items = resources
        .map(
          (resource) => _RuleMaterial(
            path: resource.assetPathFor(game.slug),
            type: resource.documentType,
            language: resource.language,
            official: resource.sourceClass == 'official',
            structuredFaq: resource.isStructuredFaq,
            sha256: resource.sha256,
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
    if (!RegExp(
          r'\.(md|markdown)$',
          caseSensitive: false,
        ).hasMatch(game.faqAssetPath) &&
        game.faqAssetPath.trim().isNotEmpty &&
        !isOtherStoragePath(game.faqAssetPath)) {
      items.add(
        _RuleMaterial(
          path: game.faqAssetPath,
          type: 'faq',
          language: '',
          official: false,
          structuredFaq: game.faqAssetPath.toLowerCase().endsWith('.json'),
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

    final page = Scaffold(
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
                                      item.structuredFaq
                                          ? Icons.quiz_outlined
                                          : item.path.toLowerCase().endsWith(
                                              '.pdf',
                                            )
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
                                        renderType: item.structuredFaq
                                            ? DocumentRenderType.faqJson
                                            : item.path.toLowerCase().endsWith(
                                                '.pdf',
                                              )
                                            ? DocumentRenderType.pdf
                                            : DocumentRenderType.markdown,
                                        label: item.title(copy.isChinese),
                                        sha256: item.sha256,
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
    return KeyboardFirstBack(child: page);
  }
}

class _RuleMaterial {
  const _RuleMaterial({
    required this.path,
    required this.type,
    required this.language,
    required this.official,
    this.structuredFaq = false,
    this.sha256,
  });

  final String path;
  final String type;
  final String language;
  final bool official;
  final bool structuredFaq;
  final String? sha256;

  String title(bool zh) => switch (type) {
    'faq' => zh ? '常见问题' : 'FAQ',
    'how_to_play' => zh ? '玩法说明' : 'How to play',
    _ => zh ? '规则书' : 'Rulebook',
  };

  String description(bool zh) {
    final languageLabel = resourceLanguageLabel(language, zh: zh, path: path);
    final source = official
        ? (zh ? '官方原件' : 'Official source')
        : (zh ? '整理资料' : 'Prepared material');
    return '$languageLabel · $source';
  }
}
