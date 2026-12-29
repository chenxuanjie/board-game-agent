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

import '../../features/library/state/library_updates_provider.dart';
import '../../features/activities/state/activities_provider.dart';
import '../../core/models/app_activity.dart';

typedef OpenPublication = void Function(GameInfo, UpdateBatch);

void _read(ProviderContainer container, String? key) {
  if (key == null) return;
  for (final a in container.read(activitiesProvider).items) {
    if (a.kind == AppActivityKind.libraryUpdate && a.targetKey == key) {
      unawaited(
        container.read(activitiesProvider.notifier).markActivityRead(a.id),
      );
      break;
    }
  }
}

GameInfo? _game(ProviderContainer container, RemoteLibraryChange c) =>
    c.kind == RemoteLibraryChangeKind.disabled
    ? null
    : container
          .read(catalogSnapshotProvider)
          .where((g) => c.path == 'editions/${g.id}')
          .firstOrNull;
void _missing(BuildContext context) => ScaffoldMessenger.maybeOf(
  context,
)?.showSnackBar(const SnackBar(content: Text('该资料暂不可用')));
Future<void> showLibraryUpdateReview(
  BuildContext context, {
  String? targetKey,
  ValueChanged<GameInfo>? onGame,
  String? editionId,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(libraryUpdatesProvider.notifier).appUpdateInProgress) {
    return;
  }
  final store = container.read(updateHistoryProvider.notifier);
  final scope = store.key;
  await store.loaded;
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

  if (batch == null) {
    _missing(context);
    return;
  }
  final selected = batch;
  final change = editionId == null
      ? selected.changes.singleOrNull
      : selected.changes
            .where((c) => c.path == 'editions/$editionId')
            .firstOrNull;
  void open(GameInfo game, UpdateBatch b) {
    if (onGame != null) {
      onGame(game);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GameDetailScreen(game: game, publication: b),
        ),
      );
    }
    unawaited(
      store.viewed(game.id, revision: editionId == null ? null : b.revision),
    );
  }

  if (change != null) {
    final game = _game(container, change);
    if (game == null) {
      if (change.kind == RemoteLibraryChangeKind.disabled &&
          editionId == null) {
        _read(container, targetKey);
      }
      _missing(context);
      return;
    }
    open(game, selected);
    if (selected.changes.every(
      (c) => c == change || selected.seen.contains('tap:${c.path}'),
    )) {
      _read(container, targetKey);
    }
    return;
  }
  if (editionId != null) {
    _missing(context);
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => FractionallySizedBox(
      heightFactor: .78,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: [
            Text('系统动态', style: Theme.of(sheet).textTheme.titleLarge),
            Expanded(
              child: SystemPanel(
                initial: selected,
                initialKey: targetKey,
                onGame: (g, b) {
                  Navigator.pop(sheet);
                  open(g, b);
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class SystemPanel extends ConsumerStatefulWidget {
  const SystemPanel({
    super.key,
    required this.onGame,
    this.onActivity,
    this.initial,
    this.initialKey,
  });
  final OpenPublication onGame;
  final ValueChanged<AppActivity>? onActivity;
  final UpdateBatch? initial;
  final String? initialKey;
  @override
  ConsumerState<SystemPanel> createState() => _SystemPanelState();
}

class _SystemPanelState extends ConsumerState<SystemPanel> {
  late bool history = widget.initial != null;
  late String? expanded = widget.initialKey;
  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            expanded == widget.initialKey &&
            widget.initialKey?.startsWith(_prefix) == true) {
          _read(ProviderScope.containerOf(context, listen: false), expanded);
        }
      });
    }
  }

  String get _prefix =>
      "${ref.read(updateHistoryProvider.notifier).key.replaceFirst('catalog.history.v1.', '')}:";
  @override
  Widget build(BuildContext context) {
    final batches = ref.watch(updateHistoryProvider);
    final activities = ref.watch(activitiesProvider);
    final prefix = _prefix;
    final byKey = {for (final b in batches) '$prefix${b.revision}': b};
    final initial = widget.initialKey;
    if (initial != null &&
        initial.startsWith(prefix) &&
        widget.initial != null) {
      byKey[initial] = widget.initial!;
    }
    final items = <Widget>[];
    final games = {
      for (final g in ref.watch(catalogSnapshotProvider)) 'editions/${g.id}': g,
    };
    final container = ProviderScope.containerOf(context, listen: false);
    Widget publication(String key, UpdateBatch batch) {
      final unread = activities.items.any(
        (a) => a.targetKey == key && !a.isRead,
      );
      final multi = batch.changes.length > 1;
      final open = expanded == key;
      void visit(RemoteLibraryChange change) {
        final game = _game(container, change);
        if (game == null) {
          if (change.kind == RemoteLibraryChangeKind.disabled) {
            _read(container, key);
          }
          _missing(context);
          return;
        }
        widget.onGame(game, batch);
        _read(container, key);
      }

      final date = batch.date.toLocal();
      return Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              batch.title,
              style: TextStyle(
                fontWeight: unread ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            subtitle: date.year > 1970
                ? Text('${date.month} 月 ${date.day} 日')
                : null,
            trailing:
                !multi &&
                    batch.changes.first.kind == RemoteLibraryChangeKind.disabled
                ? null
                : Icon(
                    multi
                        ? (open ? Icons.expand_less : Icons.expand_more)
                        : Icons.chevron_right,
                  ),
            onTap: () {
              if (!multi) {
                visit(batch.changes.first);
                return;
              }
              setState(() => expanded = open ? null : key);
              if (!open) _read(container, key);
            },
          ),
          if (multi && open)
            for (final c in batch.changes)
              Builder(
                builder: (context) {
                  final g = c.kind == RemoteLibraryChangeKind.disabled
                      ? null
                      : games[c.path];
                  return ListTile(
                    contentPadding: const EdgeInsets.only(left: 10),
                    leading: g == null
                        ? const Icon(Icons.hide_image_outlined)
                        : SizedBox.square(
                            dimension: 40,
                            child: MobileGameCover(game: g),
                          ),
                    title: Text(g?.title ?? c.title),
                    subtitle: Text(
                      c.kind == RemoteLibraryChangeKind.disabled
                          ? '已下架'
                          : g == null
                          ? '暂不可用'
                          : c.kind == RemoteLibraryChangeKind.added
                          ? (isNewGame(batches, g.id, DateTime.now())
                                ? 'NEW'
                                : '新上架')
                          : c.fields.isEmpty
                          ? '资料已更新'
                          : c.fields.join('、'),
                    ),
                    onTap: g == null ? null : () => visit(c),
                  );
                },
              ),
        ],
      );
    }

    if (history) {
      if (initial != null && byKey.containsKey(initial)) {
        items.add(publication(initial, byKey[initial]!));
      }
      for (final e in byKey.entries) {
        if (e.key != initial) items.add(publication(e.key, e.value));
      }
    } else {
      for (final a in activities.items) {
        final b = byKey[a.targetKey];
        if (b != null) {
          items.add(publication(a.targetKey!, b));
          continue;
        }
        items.add(
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              a.title,
              style: TextStyle(
                fontWeight: a.isRead ? FontWeight.normal : FontWeight.bold,
              ),
            ),
            subtitle: a.kind == AppActivityKind.libraryUpdate
                ? null
                : Text(a.message),
            onTap: () {
              if (a.kind == AppActivityKind.libraryUpdate) {
                showLibraryUpdateReview(context, targetKey: a.targetKey);
                return;
              }
              if (a.kind == AppActivityKind.info ||
                  a.kind == AppActivityKind.serviceRefresh) {
                ref.read(activitiesProvider.notifier).markActivityRead(a.id);
                return;
              }
              widget.onActivity?.call(a);
            },
          ),
        );
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final filter in [
                if (widget.onActivity != null || widget.initial == null) false,
                true,
              ])
                TextButton(
                  onPressed: () => setState(() => history = filter),
                  child: Text(
                    filter ? '更新历史' : '全部',
                    style: TextStyle(
                      fontWeight: history == filter
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              if (activities.unread > 0)
                TextButton(
                  onPressed: () => ref
                      .read(activitiesProvider.notifier)
                      .markActivitiesRead(),
                  child: const Text('全部已读'),
                ),
            ],
          ),
        ),
        Flexible(
          child: items.isEmpty
              ? const Padding(padding: EdgeInsets.all(16), child: Text('暂无动态'))
              : ListView(shrinkWrap: true, children: items),
        ),
      ],
    );
  }
}
