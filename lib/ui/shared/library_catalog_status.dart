import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/games/state/catalog_provider.dart';
import '../../features/library/state/library_source_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import 'inline_status_notice.dart';

/// Home and content pages share one dismissible, deduplicated catalog lane.
/// Content pages without a catalog use their blocking empty state instead.
class LibraryCatalogStatus extends ConsumerWidget {
  const LibraryCatalogStatus({super.key, this.home = false});

  final bool home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalog = ref.watch(catalogProvider);
    final loading = catalog.phase == LibraryLoadState.loading;
    final failure = catalog.failed;
    if ((!home && catalog.games.isEmpty) ||
        (failure && catalog.dismissed) ||
        (!failure && !loading)) {
      return const SizedBox.shrink();
    }
    final copy = ref.watch(appCopyProvider);
    final message = loading
        ? catalog.games.isNotEmpty
              ? copy.localized(
                  '正在更新桌游资料，当前显示已有资料。',
                  'Updating game data; showing available games.',
                )
              : copy.localized('正在加载桌游资料…', 'Loading game data…')
        : catalog.games.isNotEmpty
        ? copy.localized(
            '当前显示已有资料，更新未完成。',
            'Showing available games; update incomplete.',
          )
        : ref.read(catalogProvider.notifier).gameCatalogFailureMessage;
    return InlineStatusNotice(
      key: const ValueKey('library-catalog-status'),
      keyPrefix: 'catalog',
      message: message,
      revision: catalog.revision,
      loading: loading,
      onRetry: failure
          ? ref.read(catalogProvider.notifier).retryGameCatalog
          : null,
      retryLabel: copy.localized(
        loading ? '重试中' : '重试',
        loading ? 'Retrying' : 'Retry',
      ),
      dismissLabel: copy.localized('关闭提示', 'Dismiss notice'),
      onDismiss: ref.read(catalogProvider.notifier).dismissGameCatalogNotice,
    );
  }
}
