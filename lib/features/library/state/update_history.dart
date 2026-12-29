import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/remote_library_update.dart';
import 'library_source_provider.dart';

String catalogScope(String origin) =>
    sha256.convert(utf8.encode(origin)).toString();

class UpdateBatch {
  const UpdateBatch(
    this.revision,
    this.date,
    this.changes, {
    this.seen = const {},
  });
  final int revision;
  final DateTime date;
  final List<RemoteLibraryChange> changes;
  final Set<String> seen;
  String get title => publicationTitle({
    for (final kind in RemoteLibraryChangeKind.values)
      kind.name: changes.where((c) => c.kind == kind).length,
  }, changes.length == 1 ? changes.first.title : null);
  Map<String, dynamic> toJson() => {
    'revision': revision,
    'date': date.toUtc().toIso8601String(),
    'seen': seen.toList(),
    'items': [
      for (final c in changes) [c.path, c.title, c.kind.name, c.fields],
    ],
  };
  factory UpdateBatch.parse(Map raw) => UpdateBatch(
    raw['revision'] as int,
    DateTime.parse(raw['date'] as String),
    [
      for (final v in raw['items'] as List)
        RemoteLibraryChange(
          path: v[0] as String,
          title: v[1] as String,
          fields: v.length > 3 ? (v[3] as List).cast<String>() : const [],
          kind: RemoteLibraryChangeKind.values.byName(v[2] as String),
        ),
    ],
    seen: (raw['seen'] as List).cast<String>().toSet(),
  );
}

List<UpdateBatch> boundedHistory(
  Iterable<UpdateBatch> batches, {
  int bytes = 512 * 1024,
}) {
  final result = <UpdateBatch>[], revisions = <int>{};
  for (final b in batches) {
    if (!revisions.add(b.revision) || b.changes.isEmpty) continue;
    bytes -= utf8.encode(jsonEncode(b)).length + 1;
    if (bytes < 2) break;
    result.add(b);
    if (result.length >= 100) break;
  }
  return List.unmodifiable(result);
}

bool isNewGame(List<UpdateBatch> batches, String id, DateTime now) {
  for (final b in batches) {
    final age = now.difference(b.date);
    if (age >= const Duration(days: 7)) break;
    if (b.seen.contains(id)) return false;
    for (final c in b.changes) {
      if (c.path != 'editions/$id') continue;
      if (c.kind == RemoteLibraryChangeKind.disabled) return false;
      if (c.kind == RemoteLibraryChangeKind.added) return !age.isNegative;
    }
  }
  return false;
}

final updateHistoryProvider =
    NotifierProvider<UpdateHistory, List<UpdateBatch>>(UpdateHistory.new);

class UpdateHistory extends Notifier<List<UpdateBatch>> {
  late String key;
  late Future<void> loaded;
  Future<void> _writes = Future.value();
  int generation = 0;
  Timer? _expiry;
  @override
  List<UpdateBatch> build() {
    final origin = ref
        .watch(librarySourceProvider)
        .remote
        .serviceOrigin
        ?.origin;
    generation++;
    key = origin == null ? '' : 'catalog.history.v1.${catalogScope(origin)}';
    ref.onDispose(() {
      _expiry?.cancel();
    });
    loaded = key.isEmpty ? Future.value() : _restore(generation, key);
    return const [];
  }

  Future<void> _restore(int epoch, String storage) async {
    try {
      await _writes;
      final raw = (await SharedPreferences.getInstance()).getString(storage);
      if (!ref.mounted || generation != epoch || raw == null) return;
      final list = <UpdateBatch>[];
      for (final entry in jsonDecode(raw) as List) {
        try {
          list.add(UpdateBatch.parse(entry as Map));
        } catch (_) {
          continue;
        }
      }
      state = boundedHistory(list);
      _expire();
    } catch (_) {
      /* Recover from unavailable local history. */
    }
  }

  void _expire() {
    _expiry?.cancel();
    final now = DateTime.now();
    final next = state
        .map((b) => b.date.add(const Duration(days: 7)))
        .where((d) => d.isAfter(now))
        .lastOrNull;
    if (next != null) {
      _expiry = Timer(next.difference(now), () {
        if (ref.mounted) {
          state = List.unmodifiable(state);
          _expire();
        }
      });
    }
  }

  Future<void> _store() {
    final raw = jsonEncode(state), storage = key;
    return _writes = _writes
        .then((_) async {
          final prefs = await SharedPreferences.getInstance();
          if (!await prefs.setString(storage, raw)) {
            throw StateError('History unavailable');
          }
        })
        .catchError((Object _) {});
  }

  Future<void> add(List<UpdateBatch> batches) async {
    final epoch = generation;
    await loaded;
    if (!ref.mounted || epoch != generation || key.isEmpty || batches.isEmpty) {
      return;
    }
    final old = state.map((b) => b.revision).toSet();
    state = boundedHistory(
      [...state, ...batches.where((b) => !old.contains(b.revision))]
        ..sort((a, b) => b.revision.compareTo(a.revision)),
    );
    _expire();
    await _store();
  }

  Future<void> viewed(String id, {int? revision}) async {
    final epoch = generation;
    await loaded;
    if (!ref.mounted ||
        epoch != generation ||
        (revision == null && !isNewGame(state, id, DateTime.now()))) {
      return;
    }
    state = boundedHistory([
      for (final b in state)
        if (b.changes.any(
          (c) =>
              c.path == 'editions/$id' &&
              (c.kind == RemoteLibraryChangeKind.added ||
                  b.revision == revision),
        ))
          UpdateBatch(
            b.revision,
            b.date,
            b.changes,
            seen: {
              ...b.seen,
              id,
              if (b.revision == revision) 'tap:editions/$id',
            },
          )
        else
          b,
    ]);
    await _store();
  }
}

String publicationTitle(Map counts, String? name) {
  final a = counts['added'] ?? 0,
      m = counts['modified'] ?? 0,
      d = counts['disabled'] ?? 0;
  if (a + m + d == 0) return '桌游资料有更新';
  if (a + m == 0) return '$d 款桌游已下架';
  if (m + d == 0) return a == 1 && name != null ? '上新桌游《$name》' : '上新了 $a 款桌游';
  if (a + d == 0) {
    return m == 1 && name != null ? '《$name》资料已更新' : '$m 款桌游资料已更新';
  }
  return [
    if (a > 0) '上新 $a 款',
    if (m > 0) '更新 $m 款',
    if (d > 0) '下架 $d 款',
  ].join('，');
}
