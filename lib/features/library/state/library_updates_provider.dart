import 'update_history.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:app_core/canonical_json.dart' show canonicalJson;
import '../../../core/models/app_activity.dart';
import '../../games/state/catalog_provider.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/remote_library_update.dart';
import 'library_source_provider.dart';

typedef LibraryUpdatesState = ({
  RemoteLibraryUpdate? last,
  String? error,
  bool checking,
  bool promptSuspended,
});
final libraryUpdatesProvider =
    NotifierProvider<LibraryUpdates, LibraryUpdatesState>(LibraryUpdates.new);

final class LibraryUpdates extends Notifier<LibraryUpdatesState> {
  late LibrarySource _source;
  Future<void>? _pending;
  int? _requestedRevision;
  bool _fullRequested = false;
  bool _checkingFull = false;
  int _appUpdateInteractions = 0;
  bool initialFullPending = true;
  @override
  LibraryUpdatesState build() {
    _source = ref.watch(librarySourceProvider);
    _pending = null;
    _requestedRevision = null;
    _fullRequested = _checkingFull = false;
    initialFullPending = true;
    return (
      last: null,
      error: null,
      checking: false,
      promptSuspended: appUpdateInProgress,
    );
  }

  void _publish({RemoteLibraryUpdate? update, String? error}) {
    state = (
      last: update ?? state.last,
      error: error,
      checking: _pending != null,
      promptSuspended: appUpdateInProgress,
    );
  }

  RemoteLibraryUpdate? get lastLibraryUpdate => state.last;
  String? get libraryUpdateError => state.error;
  bool get checkingLibraryUpdate => state.checking;
  bool _current(LibrarySource source) =>
      ref.mounted && identical(source, _source);
  Future<void> checkForLibraryUpdates({int? knownRevision}) =>
      _startLibraryCheck(complete: true, knownRevision: knownRevision);

  Future<void> checkForLibraryUpdatesQuick({int? knownRevision}) =>
      _startLibraryCheck(complete: false, knownRevision: knownRevision);

  /// Acknowledge only a publication applied to the same public origin.
  Future<void> refreshPublishedLibrary({int? knownRevision}) async {
    final source = _source;
    await checkForLibraryUpdatesQuick(knownRevision: knownRevision);
    if (!_current(source) ||
        state.error != null ||
        (knownRevision != null &&
            (ref.read(catalogProvider).publishedRevision ?? -1) <
                knownRevision)) {
      throw StateError('Published library refresh incomplete');
    }
  }

  Future<void> _startLibraryCheck({
    required bool complete,
    int? knownRevision,
  }) {
    if (!_source.remote.accessAllowed) {
      _publish(
        error: ref
            .read(appCopyProvider)
            .localized('请先配置应用服务地址', 'Configure the application service first'),
      );
      return Future.value();
    }
    // A user check must read the latest revision even if it joins a
    // startup check using an earlier connectivity probe.
    if (complete && (!_checkingFull || knownRevision == null)) {
      _fullRequested = true;
    }
    if (knownRevision != null && knownRevision > (_requestedRevision ?? -1)) {
      _requestedRevision = knownRevision;
    }
    if (_pending != null) return _pending!;
    final source = _source;
    final done = Completer<void>();
    _pending = done.future;
    _publish();
    unawaited(() async {
      try {
        do {
          final requested = _requestedRevision;
          _requestedRevision = null;
          _checkingFull = _fullRequested;
          _fullRequested = false;
          await _runLibraryCheck(
            source,
            complete: _checkingFull,
            knownRevision: requested,
          );
        } while (_current(source) &&
            (_fullRequested || _requestedRevision != null));
      } finally {
        if (_current(source) && identical(_pending, done.future)) {
          _checkingFull = false;
          _pending = null;
          _publish(error: state.error);
        }
        done.complete();
      }
    }());
    return done.future;
  }

  Future<void> _runLibraryCheck(
    LibrarySource source, {
    required bool complete,
    int? knownRevision,
  }) async {
    final record = ref.read(libraryActivityProvider)();
    final copy = ref.read(appCopyProvider);
    _publish();
    try {
      final before = source.remote.catalog;
      final changed = await source.remote.refreshCatalog(
        knownRevision: knownRevision,
      );
      if (!_current(source)) return;
      final catalog = ref.read(catalogProvider.notifier);
      if (changed ||
          ref.read(catalogProvider).publishedRevision !=
              source.remote.catalog?.revision ||
          catalog.gameCatalogFailed ||
          catalog.gameCatalogLoadState == LibraryLoadState.idle) {
        await catalog.reloadGames();
        if (!_current(source)) return;
        final next = source.remote.catalog;
        if (before != null &&
            next != null &&
            before.revision != next.revision) {
          final ids = {...before.editions.keys, ...next.editions.keys}
              .where(
                (id) =>
                    canonicalJson(before.editions[id]) !=
                    canonicalJson(next.editions[id]),
              )
              .toList();
          final titles = {
            for (final game in before.games)
              game.id: game.toGameInfo(ref.read(appLanguageProvider)).title,
            for (final game in ref.read(catalogSnapshotProvider))
              game.id: game.title,
          };
          _publish(
            update: RemoteLibraryUpdate(
              changedPaths: [for (final id in ids) 'editions/$id'],
              changedGameTitles: [for (final id in ids) titles[id] ?? id],
              changes: [
                for (final id in ids)
                  RemoteLibraryChange(
                    path: 'editions/$id',
                    title: titles[id] ?? id,
                    kind: next.editions[id] == null
                        ? RemoteLibraryChangeKind.disabled
                        : before.editions[id] == null
                        ? RemoteLibraryChangeKind.added
                        : RemoteLibraryChangeKind.modified,
                  ),
              ],
            ),
          );

          final present = before.editions.keys.toSet();
          final groups = <int, List<RemoteLibraryChange>>{};
          for (final d in source.remote.lastDelta) {
            if (d.revision <= before.revision || d.revision > next.revision) {
              continue;
            }
            final kind = d.removed
                ? RemoteLibraryChangeKind.disabled
                : present.contains(d.id)
                ? RemoteLibraryChangeKind.modified
                : RemoteLibraryChangeKind.added;
            if (d.removed) {
              present.remove(d.id);
            } else {
              present.add(d.id);
            }
            (groups[d.revision] ??= []).add(
              RemoteLibraryChange(
                path: 'editions/${d.id}',
                title: titles[d.id] ?? d.id,
                kind: kind,
              ),
            );
          }
          if (groups.isEmpty && ids.isNotEmpty) {
            groups[next.revision] = state.last!.changes;
          }
          final batches = [
            for (final e in groups.entries)
              UpdateBatch(e.key, DateTime.now(), e.value),
          ];
          final origin = source.remote.serviceOrigin?.origin;
          await ref.read(updateHistoryProvider.notifier).add(batches);
          if (!_current(source)) return;
          for (final b in batches.reversed.take(50).toList().reversed) {
            final added = b.changes
                .where((c) => c.kind == RemoteLibraryChangeKind.added)
                .toList();
            record(
              kind: AppActivityKind.libraryUpdate,
              targetKey: origin == null
                  ? null
                  : '${catalogScope(origin)}:${b.revision}',
              title: added.isEmpty
                  ? copy.localized('资料已更新', 'Library updated')
                  : copy.localized(
                      '上新桌游 · ${added.length} 款',
                      'New games · ${added.length}',
                    ),
              message:
                  '${(added.isEmpty ? b.changes : added).take(3).map((c) => c.title).join(' · ')}  ·  #${b.revision}',
            );
          }
        }
      }
      if (complete && _current(source)) initialFullPending = false;
    } catch (_) {
      if (_current(source)) {
        _publish(
          error: copy.localized(
            '无法检查资料更新，请检查连接后重试。',
            'Could not check for updates. Check your connection and retry.',
          ),
        );
      }
    }
  }

  bool get appUpdateInProgress => _appUpdateInteractions > 0;

  /// Holds unsolicited library prompts while an app update is being reviewed,
  /// downloaded or installed. Releasing does not consume the pending update.
  VoidCallback suspendLibraryUpdatePrompts() {
    _appUpdateInteractions++;
    if (ref.mounted) _publish(error: state.error);
    var released = false;
    return () {
      if (released) return;
      released = true;
      _appUpdateInteractions--;
      if (ref.mounted) _publish(error: state.error);
    };
  }
}
