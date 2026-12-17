import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/app_language.dart';
import '../../core/theme/app_palette.dart';
import '../../features/games/models/game_info.dart';
import '../../features/library/models/resolved_document.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../desktop/desktop_resolved_image.dart';
import 'documents/document_viewer_launcher.dart';

class GameExpansionDetails extends ConsumerWidget {
  const GameExpansionDetails(this.game, {super.key});
  final GameInfo game;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zh = ref.watch(appLanguageProvider) == AppLanguage.zhHans;
    return Column(
      children: [
        for (final expansion in game.expansions)
          ExpansionTile(
            title: Text(expansion.title(zh)),
            leading: const Icon(Icons.extension_outlined),
            children: [
              for (final r in game.resources.where(
                (r) =>
                    r.expansionId == expansion.id &&
                    r.enabled &&
                    r.isAvailable &&
                    !r.isInOthersDirectory,
              ))
                if (r.isRenderableDocument)
                  ListTile(
                    leading: const Icon(Icons.menu_book_outlined),
                    title: Text(r.fileName),
                    onTap: () => DocumentViewerLauncher.open(
                      context,
                      title: r.fileName,
                      document: ResolvedDocument(
                        remotePath: r.assetPathFor(game.slug),
                        renderType: r.isMarkdown
                            ? DocumentRenderType.markdown
                            : DocumentRenderType.pdf,
                        label: r.fileName,
                      ),
                    ),
                  )
                else if (const {
                  'jpg',
                  'jpeg',
                  'webp',
                  'png',
                }.contains(r.format))
                  SizedBox(
                    height: 170,
                    child: DesktopResolvedImage(
                      key: ValueKey((r.id, r.sha256)),
                      assetPath: r.assetPathFor(game.slug),
                      palette: AppPalette.of(context),
                    ),
                  ),
            ],
          ),
      ],
    );
  }
}
