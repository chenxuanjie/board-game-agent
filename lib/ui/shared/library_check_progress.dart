import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'workspace_consumer.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/library/state/library_updates_provider.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../app/state/app_controller.dart';
import 'smooth_progress.dart';

/// Keeps the list usable while its shared update check runs in the background.
class LibraryCheckProgress extends StatelessWidget {
  const LibraryCheckProgress({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => WorkspaceConsumer(
    container: controller.providers,
    builder: (context, ref, _) {
      final updates = ref.watch(libraryUpdatesProvider);
      final checking = updates.checking;
      final failed =
          !checking &&
          !ref.watch(catalogProvider.select((s) => s.failed)) &&
          controller.documents.libraryAccessAllowed &&
          updates.error != null;
      final hasGames = ref.watch(
        catalogProvider.select((s) => s.games.isNotEmpty),
      );
      final copy = ref.watch(appCopyProvider);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SmoothProgress(
            visible: checking,
            height: 2,
            key: checking
                ? const ValueKey('library-check-progress-indicator')
                : null,
            label: copy.localized('正在检查桌游更新', 'Checking game updates'),
          ),
          if (failed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      copy.localized(
                        hasGames ? '检查未完成，已有资料仍可浏览' : '资料检查未完成',
                        hasGames
                            ? 'Check incomplete. Saved games are still available.'
                            : 'Library check incomplete.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('library-check-progress-retry'),
                    onPressed: () => unawaited(
                      controller.updates.checkForLibraryUpdatesQuick(),
                    ),
                    child: Text(copy.localized('重试', 'Retry')),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
