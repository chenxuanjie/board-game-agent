import '../../features/library/state/library_source_provider.dart';
import '../mobile/game_detail_screen.dart';
import '../mobile/game_cover.dart';
import '../../features/library/state/update_history.dart';
import '../../features/library/models/remote_library_update.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/games/models/game_info.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_motion.dart';
import '../../features/library/state/library_updates_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import 'app_modals.dart';
import 'smooth_progress.dart';

Future<void> showLibraryUpdateReview(
  BuildContext context, {
  String? targetKey,
  ValueChanged<GameInfo>? onGame,
  bool history = false,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(libraryUpdatesProvider.notifier).appUpdateInProgress) {
    return;
  }
  final store = container.read(updateHistoryProvider.notifier);
  final scope = store.key;
  if (targetKey != null || history) await store.loaded;
  if (!context.mounted || scope != store.key) return;
  var batch = container
      .read(updateHistoryProvider)
      .where((b) => 'catalog.history.v1.$targetKey' == '$scope:${b.revision}')
      .firstOrNull;
  final parts = targetKey?.split(':');
  if (batch == null &&
      parts != null &&
      parts.length == 2 &&
      scope == 'catalog.history.v1.${parts.first}') {
    final revision = int.tryParse(parts.last);
    if (revision != null) {
      try {
        final delta = await container
            .read(librarySourceProvider)
            .remote
            .recoverChanges(revision);
        if (!context.mounted || scope != store.key) return;
        final names = {
          for (final g in container.read(catalogSnapshotProvider))
            g.id: g.title,
        };
        // Unknown publication time must never reset the NEW clock.
        if (delta.isNotEmpty) {
          batch =
              UpdateBatch(revision, DateTime.fromMillisecondsSinceEpoch(0), [
                for (final e in delta.entries)
                  RemoteLibraryChange(
                    path: 'editions/${e.key}',
                    title: names[e.key] ?? e.key,
                    kind: e.value,
                  ),
              ]);
        }
      } catch (_) {
        /* Offline history still offers access to the current library. */
      }
    }
  }
  if (!context.mounted || scope != store.key) return;
  void open(GameInfo game) {
    if (!context.mounted || scope != store.key) return;
    unawaited(store.viewed(game.id));
    if (onGame != null) {
      onGame(game);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => GameDetailScreen(game: game)),
      );
    }
  }

  final direct = batch?.singleAddition;
  if (direct != null && direct.isNotEmpty) {
    final game = container
        .read(catalogSnapshotProvider)
        .where((g) => g.id == direct)
        .firstOrNull;
    if (game != null) {
      open(game);
      return;
    }
  }
  if (!context.mounted) return;
  final result = await _presentReview(
    context,
    batch,
    history,
    targetKey != null && batch == null,
  );
  if (result != null && context.mounted) open(result);
}

Future<GameInfo?> _presentReview(
  BuildContext context,
  UpdateBatch? batch,
  bool history,
  bool missing,
) {
  final narrow = MediaQuery.sizeOf(context).width < 700;
  Widget page(BuildContext routeContext) => LibraryUpdateReview(
    fullPage: narrow,
    initial: batch,
    history: history,
    missing: missing,
  );
  return narrow
      ? Navigator.of(context).push<GameInfo>(MaterialPageRoute(builder: page))
      : showAppDialog<GameInfo>(
          context: context,
          animationStyle: AppMotion.menuStyle(context),
          builder: page,
        );
}

class LibraryUpdateReview extends ConsumerStatefulWidget {
  const LibraryUpdateReview({
    super.key,
    this.fullPage = false,
    this.initial,
    this.history = false,
    this.missing = false,
  });
  final bool fullPage, history, missing;
  final UpdateBatch? initial;
  @override
  ConsumerState<LibraryUpdateReview> createState() =>
      _LibraryUpdateReviewState();
}

class _LibraryUpdateReviewState extends ConsumerState<LibraryUpdateReview> {
  bool _starting = true;
  late UpdateBatch? selected = widget.initial;
  late bool history = widget.history;
  late bool missing = widget.missing;
  late final String scope;
  @override
  void initState() {
    super.initState();
    scope = ref.read(updateHistoryProvider.notifier).key;
    if (history || selected != null || missing) {
      _starting = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _starting = false);
      unawaited(
        ref.read(libraryUpdatesProvider.notifier).checkForLibraryUpdates(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(appCopyProvider);
    final updates = ref.watch(libraryUpdatesProvider);
    final busy = _starting || updates.checking;
    final batches = ref.watch(updateHistoryProvider);
    if (scope != ref.read(updateHistoryProvider.notifier).key) {
      return Center(
        child: FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy.localized('关闭', 'Close')),
        ),
      );
    }
    final batch = selected ?? batches.firstOrNull;
    final games = {
      for (final game in ref.watch(catalogSnapshotProvider)) game.id: game,
    };
    final changes =
        batch?.changes ??
        updates.last?.changes ??
        const <RemoteLibraryChange>[];
    final showStatus = !history && !missing && selected == null;
    final error = updates.error;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          history
              ? copy.localized('更新历史', 'Update history')
              : selected != null
              ? '${copy.localized('资料更新', 'Library updates')} · #${batch!.revision}'
              : copy.localized('资料更新', 'Library updates'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 16),
        SmoothProgress(
          visible: busy,
          label: copy.localized('正在检查资料更新', 'Checking library updates'),
        ),
        if (busy)
          Text(
            copy.localized(
              '正在读取最新资料版本…',
              'Checking the latest library version…',
            ),
          ),
        if (showStatus && !busy && error == null)
          Text(copy.localized('当前资料已是最新。', 'Your library is up to date.')),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (history) ...[
          if (batches.isEmpty) Text(copy.localized('暂无更新记录', 'No updates yet')),
          for (final item in batches)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${item.date.toLocal().toString().substring(0, 10)}  ·  #${item.revision}',
              ),
              subtitle: Text(
                item.changes.take(3).map((c) => c.title).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                selected = item;
                history = false;
                missing = false;
              }),
            ),
        ] else if (missing)
          Text(copy.localized('历史更新明细不可用', 'Update details unavailable'))
        else
          for (final kind in RemoteLibraryChangeKind.values)
            if (changes.any((c) => c.kind == kind)) ...[
              const SizedBox(height: 16),
              Text(switch (kind) {
                RemoteLibraryChangeKind.added => copy.localized(
                  '新上桌游',
                  'New games',
                ),
                RemoteLibraryChangeKind.modified => copy.localized(
                  '资料更新',
                  'Updated games',
                ),
                RemoteLibraryChangeKind.disabled => copy.localized(
                  '已下架',
                  'Removed',
                ),
              }, style: Theme.of(context).textTheme.titleSmall),
              for (final change in changes.where((c) => c.kind == kind))
                Builder(
                  builder: (context) {
                    final game = kind == RemoteLibraryChangeKind.disabled
                        ? null
                        : games[change.path.split('/').last];
                    return Card(
                      elevation: 0,
                      margin: const EdgeInsets.only(top: 8),
                      child: ListTile(
                        leading: SizedBox(
                          width: 36,
                          height: 48,
                          child: game == null
                              ? const Icon(Icons.hide_image_outlined)
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(5),
                                  child: MobileGameCover(game: game),
                                ),
                        ),
                        title: Text(game?.title ?? change.title),
                        subtitle: game == null
                            ? Text(copy.localized('当前不可用', 'Unavailable'))
                            : null,
                        trailing: game == null
                            ? null
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: game == null
                            ? null
                            : () => Navigator.of(context).pop(game),
                      ),
                    );
                  },
                ),
            ],
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (!history)
              TextButton.icon(
                icon: const Icon(Icons.history_rounded),
                label: Text(copy.localized('更新历史', 'History')),
                onPressed: () => setState(() {
                  history = true;
                }),
              ),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () {
                      setState(() {
                        selected = null;
                        missing = false;
                        history = false;
                      });
                      unawaited(
                        ref
                            .read(libraryUpdatesProvider.notifier)
                            .checkForLibraryUpdates(),
                      );
                    },
              child: Text(copy.localized('重新检查', 'Check again')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(copy.localized('关闭', 'Close')),
            ),
          ],
        ),
      ],
    );
    return widget.fullPage
        ? Scaffold(
            appBar: AppBar(
              title: Text(copy.localized('资料更新', 'Library updates')),
            ),
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: content,
            ),
          )
        : Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: content,
              ),
            ),
          );
  }
}
