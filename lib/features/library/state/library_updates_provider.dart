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
      await source.remote.restoreCatalog();
      if (!_current(source)) return;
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
                    fields:
                        before.editions[id] != null && next.editions[id] != null
                        ? changedSections(
                            before.editions[id],
                            next.editions[id],
                          )
                        : const [],
                  ),
              ],
            ),
          );

          final present = before.editions.keys.toSet();
          final groups = <int, List<RemoteLibraryChange>>{};
          final lastRevisionById = <String, int>{};
          for (final d in source.remote.lastDelta) {
            if (d.revision <= before.revision || d.revision > next.revision) {
              continue;
            }
            final prev = lastRevisionById[d.id];
            if (prev == null || d.revision > prev) {
              lastRevisionById[d.id] = d.revision;
            }
          }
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
                fields:
                    kind == RemoteLibraryChangeKind.modified &&
                        lastRevisionById[d.id] == d.revision
                    ? changedSections(
                        before.editions[d.id],
                        next.editions[d.id],
                      )
                    : const [],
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
            record(
              kind: AppActivityKind.libraryUpdate,
              targetKey: origin == null
                  ? null
                  : '${catalogScope(origin)}:${b.revision}',
              title: b.title,
              message: b.changes.take(3).map((c) => c.title).join(' · '),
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

List<String> changedSections(Map? old, Map? next) {
  if (old == null || next == null) return const [];
  const order = ['规则书', '常见问题', '扩展', '封面与图集', '资料', '基础信息'];
  const visualKeys = {
    'cover_asset',
    'coverAsset',
    'gallery_assets',
    'galleryAssets',
  };
  Map<String, Object?> sections(Map data) {
    final resourcesByKey = <String, List<Object?>>{
      '扩展': [data['expansions']],
      '封面与图集': [
        for (final key in visualKeys)
          if (data.containsKey(key)) [key, data[key]],
      ],
    };
    for (final r in (data['resources'] as List? ?? const []).whereType<Map>()) {
      final docType = r['document_type'] ?? r['documentType'];
      final key = (r['expansion_id'] ?? r['expansionId']) != null
          ? '扩展'
          : switch (docType) {
              'faq' => '常见问题',
              'rulebook' || 'rules' => '规则书',
              'image' || 'cover' || 'gallery' => '封面与图集',
              _ => '资料',
            };
      (resourcesByKey[key] ??= []).add([
        r['id'],
        r['sha256'],
        r['file_sha256'],
        r['title'],
        r['enabled'],
      ]);
    }
    final metadata = <String, Object?>{};
    for (final entry in data.entries) {
      final k = entry.key.toString();
      if (k == 'resources' ||
          k == 'expansions' ||
          k == 'updated_at' ||
          k == 'updatedAt' ||
          visualKeys.contains(k)) {
        continue;
      }
      metadata[k] = entry.value;
    }
    return {...resourcesByKey, '基础信息': metadata};
  }

  final a = sections(old), b = sections(next);
  final changed = <String>{
    for (final key in {...a.keys, ...b.keys})
      if (canonicalJson(a[key]) != canonicalJson(b[key])) key,
  };
  return [
    for (final key in order)
      if (changed.contains(key)) key,
  ];
}
