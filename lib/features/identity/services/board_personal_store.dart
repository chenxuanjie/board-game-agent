import 'dart:async';
import 'dart:convert';
import 'package:app_client/app_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:powersync/powersync.dart';
import 'package:sqlite_async/sqlite_async.dart';
import 'package:uuid/uuid.dart';
import 'package:app_core/http_client.dart';
import 'board_sync_database.dart';

const _fields = <String, List<String>>{
  'favorites': ['game_slug', 'created_at'],
  'recent_games': ['game_slug', 'visited_at'],
  'preferences': [
    'nickname',
    'voice_reply_enabled',
    'assistant_mode',
    'game_answer_mode',
    'global_answer_mode',
    'use_game_knowledge',
    'account_ai_model',
    'account_ai_reasoning_effort',
    'account_ai_response_speed',
    'activity_read_catalog_revision',
    'activity_read_at',
  ],
  'conversations': [
    'title',
    'scope',
    'game_id',
    'created_at',
    'modified_at',
    'opened',
  ],
  'messages': [
    'conversation_id',
    'role',
    'content',
    'created_at',
    'state',
    'source',
    'citations',
    'evidence',
    'can_retry',
    'retry_prompt',
  ],
  'votes': ['campaign', 'game_slug'],
};
const _booleans = {
  'voice_reply_enabled',
  'use_game_knowledge',
  'opened',
  'can_retry',
};
const _integers = {'activity_read_catalog_revision'};
const _jsonFields = {'citations', 'evidence'};
const _dates = {'created_at', 'modified_at', 'visited_at', 'activity_read_at'};
String _utc(Object? value) =>
    DateTime.parse(value as String).toUtc().toIso8601String();
final boardPersonalSchema = Schema([
  for (final entry in _fields.entries)
    Table(
      entry.key,
      [
        const Column.text('dataset_id'),
        for (final field in entry.value)
          if (_booleans.contains(field) || _integers.contains(field))
            Column.integer(field)
          else
            Column.text(field),
        const Column.integer('row_version'),
        const Column.text('updated_at'),
        const Column.text('deleted_at'),
      ],
      trackMetadata: true,
      indexes: entry.key == 'messages'
          ? [
              Index('conversation_created', [
                IndexedColumn('conversation_id'),
                IndexedColumn('created_at'),
              ]),
            ]
          : [],
    ),
  const Table('community_notifications', [
    Column.text('comment_id'),
    Column.text('game_slug'),
    Column.text('kind'),
    Column.text('actor_name'),
    Column.text('excerpt'),
    Column.text('parent_excerpt'),
    Column.text('created_at'),
    Column.text('read_at'),
  ]),
  const Table.localOnly('run_checkpoints', [
    Column.text('payload'),
    Column.text('modified_at'),
  ]),
]);

/// One immutable application/origin/account database. PowerSync owns its only
/// upload queue. Nothing is imported from the retired NAS or preference stores.
class BoardPersonalStore extends ChangeNotifier {
  BoardPersonalStore({required this.database, required this.datasetId});
  final PowerSyncDatabase database;
  final String datasetId;
  late final _connection = SyncConnection(
    disconnect: database.disconnect,
    close: database.close,
  );
  Future<void>? _closing;
  final _baselines = <String, Map<String, Map<String, dynamic>>>{};
  StreamSubscription<dynamic>? _status;
  bool _closed = false;
  String? syncError;

  static const personalTables = {
    'favorites',
    'recent_games',
    'preferences',
    'conversations',
    'messages',
    'votes',
    'run_checkpoints',
  };

  /// SDK table invalidations carry no rows or message bodies. PowerSync maps
  /// native/Web storage notifications back to these logical schema names.
  /// Coalescing and in-flight retries belong to the account's projection lane.
  Stream<Set<String>> watchPersonalChanges() => database
      .onChange(personalTables, throttle: null)
      .map(
        (event) => event.tables.isEmpty
            ? personalTables
            : event.tables.intersection(personalTables),
      );

  static Future<BoardPersonalStore> open(String scope, String datasetId) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope)) {
      throw ArgumentError('Invalid account scope');
    }
    final workspace = sha256
        .convert(utf8.encode('$scope|$datasetId'))
        .toString();
    final filename = 'board-personal-v1-$workspace.sqlite';
    final db = await openBoardSyncDatabase(filename, boardPersonalSchema);
    return BoardPersonalStore(database: db, datasetId: datasetId);
  }

  Future<void> connect(
    BoardSyncConnector connector, {
    HttpClientFactory? httpClient,
  }) async {
    if (_closed) throw StateError('Personal store closed');
    await _connection.connect((isCurrent) async {
      await _status?.cancel();
      if (!isCurrent()) return;
      _status = database.statusStream.listen((status) {
        if (!isCurrent()) return;
        acceptSyncStatus(status);
      });
      await database.connect(
        connector: connector.forConnection(isCurrent),
        options: SyncOptions(httpClient: httpClient ?? createAppHttpClient),
      );
    }, isCurrent: () => !_closed && connector.active());
  }

  @visibleForTesting
  void acceptSyncStatus(SyncStatus status) {
    final nextError = status.anyError == null ? null : '个人数据已保存在本机，同步未完成';
    if (syncError == nextError) return;
    syncError = nextError;
    notifyListeners();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    try {
      await Future.wait([
        if (_status case final status?) status.cancel(),
        _connection.close(),
      ]);
    } finally {
      dispose();
    }
  }

  Map<String, dynamic> _record(String table, Map<String, dynamic> row) => {
    'id': row['id'],
    for (final key in _fields[table]!)
      key: _booleans.contains(key)
          ? row[key] == 1
          : _integers.contains(key)
          ? (row[key] as num?)?.toInt() ?? 0
          : _jsonFields.contains(key)
          ? jsonDecode(row[key] as String? ?? '[]')
          : _dates.contains(key) && row[key] != null
          ? _utc(row[key])
          : row[key],
  };

  Future<List<Map<String, dynamic>>> records(String table) async {
    if (!_fields.containsKey(table) || _closed) {
      throw StateError('Personal store unavailable');
    }
    return (await database.getAll(
      'SELECT * FROM $table WHERE deleted_at IS NULL',
    )).map((row) => _record(table, row)).toList();
  }

  Future<List<Map<String, dynamic>>> loadCollection(
    String table, {
    void Function(VoidCallback)? stage,
  }) async {
    final rows = await records(table);
    final baseline = {for (final row in rows) row['id'] as String: row};
    void commit() {
      _baselines[table] = baseline;
    }

    if (stage == null) {
      commit();
    } else {
      stage(commit);
    }
    return rows;
  }

  /// Only change rows the UI actually changed. A stale snapshot must never
  /// delete an unseen row arriving from another device.
  Future<void> saveCollection(
    String table,
    List<Map<String, dynamic>> rows,
  ) async {
    if (!_fields.containsKey(table) || _closed) {
      throw StateError('Personal store unavailable');
    }
    final before = _baselines[table];
    if (before == null) {
      throw StateError('Read personal data before editing it');
    }
    final next = {for (final r in rows) r['id'] as String: r};
    await database.writeTransaction((tx) async {
      for (final r in rows) {
        if (!_same(r, before[r['id']])) await _put(tx, table, r);
      }
      for (final id in before.keys.where((id) => !next.containsKey(id))) {
        await _put(tx, table, before[id]!, delete: true);
      }
    });
    _baselines[table] = next;
  }

  static bool _same(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          List.generate(a.length, (i) => i).every((i) => _same(a[i], b[i]));
    }
    return a == b;
  }

  Future<void> _put(
    SqliteWriteContext tx,
    String table,
    Map<String, dynamic> r, {
    bool delete = false,
    List<String>? changedFields,
  }) async {
    final fields = _fields[table]!;
    final metadata = _validatedMutation(
      table,
      r,
      delete: delete,
      changedFields: changedFields,
    );
    await tx.execute(
      'INSERT OR REPLACE INTO $table('
      'id,dataset_id,${fields.join(',')},deleted_at,_metadata) '
      'VALUES(${List.filled(fields.length + 4, '?').join(',')})',
      [
        r['id'],
        datasetId,
        for (final field in fields)
          _booleans.contains(field)
              ? (r[field] == true ? 1 : 0)
              : _jsonFields.contains(field)
              ? jsonEncode(r[field] ?? [])
              : r[field],
        delete ? DateTime.now().toUtc().toIso8601String() : null,
        jsonEncode(metadata),
      ],
    );
  }

  /// Validate the exact row/envelope budget before accepting a user prompt.
  static void validateConversationMessage(
    String conversationId,
    Map<String, dynamic> message,
  ) {
    _validatedMutation('messages', _messageRecord(conversationId, message));
  }

  static Map<String, dynamic> _validatedMutation(
    String table,
    Map<String, dynamic> r, {
    bool delete = false,
    List<String>? changedFields,
  }) {
    void validateJson(Object? value, [int depth = 0]) {
      if (depth > 20 || value is String && value.contains('\u0000')) {
        throw const FormatException('个人数据包含不可保存的字符或结构');
      }
      if (value is Map) {
        for (final entry in value.entries) {
          validateJson(entry.key, depth + 1);
          validateJson(entry.value, depth + 1);
        }
      } else if (value is List) {
        for (final entry in value) {
          validateJson(entry, depth + 1);
        }
      }
    }

    validateJson(r);
    if ((r['id'] as String).length > 200 ||
        table == 'conversations' && (r['title'] as String).length > 200 ||
        table == 'preferences' &&
            ((r['nickname'] as String).length > 80 ||
                (r['account_ai_model'] as String).length > 128) ||
        table == 'messages' &&
            ((r['citations'] as List).length > 200 ||
                (r['evidence'] as List).length > 200)) {
      throw const FormatException('个人数据超过单条记录限制');
    }
    final metadata = {
      'id': const Uuid().v4(),
      'entity': table,
      'record_id': r['id'],
      'record': delete ? null : r,
      'changed_fields': ?changedFields,
    };
    // Keep uploads inside the service's bounded request size, measured in UTF-8.
    if (utf8.encode(jsonEncode(metadata)).length > 480 * 1024) {
      throw StateError('单条个人数据过大，尚未保存');
    }
    return metadata;
  }

  static Map<String, dynamic> _messageRecord(
    String conversationId,
    Map<String, dynamic> message,
  ) => {
    'id': '$conversationId|${message['id']}',
    'conversation_id': conversationId,
    'role': message['role'],
    'content': message['text'],
    'created_at': _utc(message['timestamp']),
    // Cloud sync schema accepts only complete/failed; never promote unfinished
    // or interrupted drafts (streaming/cancelled/incomplete) to complete.
    'state': (message['state'] == null || message['state'] == 'complete')
        ? 'complete'
        : 'failed',
    'source': message['source'],
    'citations': message['citations'] ?? [],
    'evidence': message['evidence'] ?? [],
    'can_retry': message['canRetry'] == true,
    'retry_prompt': message['retryPrompt'],
  };

  static const preferenceDefaults = <String, dynamic>{
    'id': 'profile',
    'nickname': '',
    'voice_reply_enabled': false,
    'assistant_mode': 'text_and_dictation',
    'game_answer_mode': 'smart_supplement',
    'global_answer_mode': 'smart_supplement',
    'use_game_knowledge': false,
    'account_ai_model': '',
    'account_ai_reasoning_effort': 'low',
    'account_ai_response_speed': 'standard',
    'activity_read_catalog_revision': 0,
    'activity_read_at': null,
  };
  Map<String, dynamic> _mergePreferenceDefaults(Map<String, dynamic>? row) => {
    ...preferenceDefaults,
    if (row != null)
      for (final entry in row.entries)
        if (entry.value != null) entry.key: entry.value,
  };
  Future<Map<String, dynamic>> preferences() async =>
      _mergePreferenceDefaults((await records('preferences')).firstOrNull);
  Future<void> setPreference(String key, Object value) =>
      setPreferences({key: value});

  Future<void> setPreferences(Map<String, Object> values) async {
    if (!values.keys.every(_fields['preferences']!.contains)) {
      throw ArgumentError('Not a cloud preference');
    }
    await database.writeTransaction((tx) async {
      final old = await tx.getOptional(
        "SELECT * FROM preferences WHERE id='profile' AND deleted_at IS NULL",
      );
      final r = {
        ..._mergePreferenceDefaults(
          old == null ? null : _record('preferences', old),
        ),
        ...values,
      };
      await _put(tx, 'preferences', r, changedFields: values.keys.toList());
    });
  }

  /// Monotonically advances cross-device system activity read watermarks.
  /// No-ops if neither watermark moves forward.
  Future<void> advanceActivityReadWatermark({
    int? catalogRevision,
    DateTime? readAt,
  }) async {
    if (_closed) return;
    if (catalogRevision == null && readAt == null) return;
    await database.writeTransaction((tx) async {
      final oldRow = await tx.getOptional(
        "SELECT * FROM preferences WHERE id='profile' AND deleted_at IS NULL",
      );
      final merged = _mergePreferenceDefaults(
        oldRow == null ? null : _record('preferences', oldRow),
      );
      final currentRev =
          (merged['activity_read_catalog_revision'] as num?)?.toInt() ?? 0;
      final currentAtRaw = merged['activity_read_at'] as String?;
      final currentAt = currentAtRaw == null
          ? null
          : DateTime.tryParse(currentAtRaw)?.toUtc();
      final changed = <String>[];
      final next = Map<String, dynamic>.of(merged);
      if (catalogRevision != null && catalogRevision > currentRev) {
        next['activity_read_catalog_revision'] = catalogRevision;
        changed.add('activity_read_catalog_revision');
      }
      if (readAt != null) {
        final targetAt = readAt.toUtc();
        if (currentAt == null || targetAt.isAfter(currentAt)) {
          next['activity_read_at'] = targetAt.toIso8601String();
          changed.add('activity_read_at');
        }
      }
      if (changed.isEmpty) return;
      await _put(tx, 'preferences', next, changedFields: changed);
    });
  }

  Future<List<String>> loadVotes(
    String campaign, {
    void Function(VoidCallback)? stage,
  }) async => [
    for (final r in await loadCollection('votes', stage: stage))
      if (r['campaign'] == campaign) r['game_slug'] as String,
  ];
  Future<void> saveVotes(String campaign, Iterable<String> games) async {
    final baseline = _baselines['votes'];
    if (baseline == null) throw StateError('Read votes before editing');
    await saveCollection('votes', [
      ...baseline.values.where((r) => r['campaign'] != campaign),
      for (final game in games)
        {'id': '$campaign|$game', 'campaign': campaign, 'game_slug': game},
    ]);
  }

  Future<void> waitForUpload() async {
    await database
        .watch('SELECT count(*) n FROM ps_crud')
        .firstWhere((rows) => rows.single['n'] == 0)
        .timeout(const Duration(seconds: 20));
  }

  Map<String, String> _conversationHeaders = {},
      _messageHeaders = {},
      _checkpointHeaders = {};
  // Compare the complete, ordered header vector for each parent in Dart.
  // This keeps deletes, moves and identical timestamps observable without
  // transferring a Map per message across the SQLite isolate boundary.
  static const messageHeadersSql = '''
    SELECT conversation_id, json_group_array(
      json_array(id,row_version,updated_at,deleted_at) ORDER BY id
    ) AS headers FROM messages GROUP BY conversation_id
  ''';
  final Map<String, dynamic> _conversationViews = {};

  /// Read small version headers first, then materialize only changed sessions.
  /// Message-only changes and tombstones count even when the parent is unchanged.
  Future<({Map<String, dynamic> updated, Set<String> deleted})>
  loadConversationChanges({void Function(VoidCallback)? stage}) async {
    final result = await database.readTransaction((tx) async {
      final conversations = await tx.getAll(
        'SELECT id,row_version,updated_at,deleted_at FROM conversations',
      );
      final messages = await tx.getAll(messageHeadersSql);
      final checkpoints = await tx.getAll(
        'SELECT id,modified_at FROM run_checkpoints',
      );
      String signature(Map<String, dynamic> r) =>
          '${r['row_version']}|${r['updated_at']}|${r['deleted_at']}';
      final cHeaders = {
        for (final r in conversations) r['id'] as String: signature(r),
      };
      final mHeaders = {
        for (final r in messages)
          r['conversation_id'] as String: r['headers'] as String,
      };
      final pHeaders = {
        for (final r in checkpoints) r['id'] as String: '${r['modified_at']}',
      };
      final changed = <String>{
        for (final id in {...cHeaders.keys, ..._conversationHeaders.keys})
          if (cHeaders[id] != _conversationHeaders[id]) id,
        for (final id in {...mHeaders.keys, ..._messageHeaders.keys})
          if (mHeaders[id] != _messageHeaders[id]) id,
        for (final id in {...pHeaders.keys, ..._checkpointHeaders.keys})
          if (pHeaders[id] != _checkpointHeaders[id]) id,
      };
      final updated = <String, dynamic>{};
      final deleted = <String>{};
      final cRows = <String, Map<String, dynamic>>{};
      final mRows = <String, Map<String, dynamic>>{};
      for (final id in changed) {
        final row = await tx.getOptional(
          'SELECT * FROM conversations WHERE id=? AND deleted_at IS NULL',
          [id],
        );
        if (row == null) {
          deleted.add(id);
          continue;
        }
        final c = _record('conversations', row);
        cRows[id] = c;
        final rows = await tx.getAll(
          'SELECT * FROM messages WHERE conversation_id=? AND deleted_at IS NULL',
          [id],
        );
        // ISO strings can use different fractional precision or offsets. Older
        // clients can also give a question and its answer the same timestamp.
        final orderedMessages =
            [
              for (final row in rows)
                (
                  row: row,
                  timestamp: DateTime.parse(row['created_at'] as String),
                ),
            ]..sort((a, b) {
              final chronological = a.timestamp.compareTo(b.timestamp);
              if (chronological != 0) return chronological;
              final aUser = a.row['role'] == 'user';
              final bUser = b.row['role'] == 'user';
              if (aUser != bUser) return aUser ? -1 : 1;
              return (a.row['id'] as String).compareTo(b.row['id'] as String);
            });
        final checkpoint = await tx.getOptional(
          'SELECT * FROM run_checkpoints WHERE id=?',
          [id],
        );
        final localRun =
            checkpoint != null &&
            DateTime.parse(c['modified_at'] as String).isAtSameMomentAs(
              DateTime.parse(checkpoint['modified_at'] as String),
            );
        Object? decodedCheckpoint;
        if (checkpoint != null) {
          try {
            decodedCheckpoint = jsonDecode(checkpoint['payload'] as String);
          } catch (_) {
            decodedCheckpoint = null;
          }
        }
        Map<String, dynamic>? localLastRun;
        Map<String, dynamic> localMessageMeta = const <String, dynamic>{};
        bool localPinned = false;
        bool localCustomTitle = false;
        String? localAgentThreadVersion;
        if (decodedCheckpoint is Map<String, dynamic> &&
            decodedCheckpoint['_localMetaV2'] == true) {
          if (localRun && decodedCheckpoint['lastRun'] is Map) {
            localLastRun = Map<String, dynamic>.from(
              decodedCheckpoint['lastRun'] as Map,
            );
          }
          if (decodedCheckpoint['messages'] is Map) {
            localMessageMeta = Map<String, dynamic>.from(
              decodedCheckpoint['messages'] as Map,
            );
          }
          localPinned = decodedCheckpoint['pinned'] == true;
          localCustomTitle = decodedCheckpoint['customTitle'] == true;
          final Object? rawThreadVersion =
              decodedCheckpoint['agentThreadVersion'];
          if (rawThreadVersion is String && rawThreadVersion.isNotEmpty) {
            localAgentThreadVersion = rawThreadVersion;
          }
        } else if (localRun && decodedCheckpoint is Map) {
          localLastRun = Map<String, dynamic>.from(decodedCheckpoint);
        }
        updated[id] = {
          'id': id,
          'title': c['title'],
          'scope': c['scope'],
          'gameId': c['game_id'],
          'createdAt': c['created_at'],
          'updatedAt': c['modified_at'],
          'opened': c['opened'],
          if (localPinned) 'pinned': true,
          if (localCustomTitle) 'customTitle': true,
          'agentThreadVersion': ?localAgentThreadVersion,
          'lastRun': ?localLastRun,
          'messages': [
            for (final message in orderedMessages)
              (() {
                final m = _record('messages', message.row);
                mRows[m['id'] as String] = m;
                final String shortId = (m['id'] as String).substring(
                  '$id|'.length,
                );
                final Object? rawMeta = localMessageMeta[shortId];
                final Map<String, dynamic>? meta = rawMeta is Map
                    ? Map<String, dynamic>.from(rawMeta)
                    : null;
                final String? localState = meta?['state'] as String?;
                final String effectiveState =
                    (m['state'] != 'complete' &&
                        (localState == 'streaming' ||
                            localState == 'cancelled' ||
                            localState == 'incomplete'))
                    ? localState!
                    : (m['state'] as String? ?? 'complete');
                return {
                  'id': shortId,
                  'role': m['role'],
                  'text': m['content'],
                  'timestamp': m['created_at'],
                  'source': m['source'],
                  'state': effectiveState,
                  'citations': m['citations'],
                  'evidence': m['evidence'],
                  'canRetry': m['can_retry'],
                  'retryPrompt': m['retry_prompt'],
                  if (meta?['runSummary'] is Map)
                    'runSummary': meta!['runSummary'],
                };
              })(),
          ],
        };
      }
      return (
        updated: updated,
        deleted: deleted,
        changed: changed,
        c: cRows,
        m: mRows,
        cHeaders: cHeaders,
        mHeaders: mHeaders,
        pHeaders: pHeaders,
      );
    });
    void commit() {
      final cBaseline = _baselines.putIfAbsent('conversations', () => {});
      final mBaseline = _baselines.putIfAbsent('messages', () => {});
      cBaseline.removeWhere((id, _) => result.changed.contains(id));
      mBaseline.removeWhere(
        (_, row) => result.changed.contains(row['conversation_id']),
      );
      cBaseline.addAll(result.c);
      mBaseline.addAll(result.m);
      _conversationHeaders = result.cHeaders;
      _messageHeaders = result.mHeaders;
      _checkpointHeaders = result.pHeaders;
      for (final id in result.deleted) {
        _conversationViews.remove(id);
      }
      _conversationViews.addAll(result.updated);
    }

    if (stage == null) {
      commit();
    } else {
      stage(commit);
    }
    return (updated: result.updated, deleted: result.deleted);
  }

  Future<String> loadConversations() async {
    await loadConversationChanges();
    return jsonEncode({'version': 4, 'conversations': _conversationViews});
  }

  Future<void> saveConversationChanges(
    Map<String, dynamic> updated,
    Set<String> deleted,
  ) => _saveConversations(
    {'conversations': updated},
    onlyIds: {...updated.keys, ...deleted},
  );

  Future<void> saveConversations(String payload) =>
      _saveConversations(jsonDecode(payload) as Map<String, dynamic>);

  Future<void> _saveConversations(
    Map<String, dynamic> envelope, {
    Set<String>? onlyIds,
  }) async {
    final sessions = (envelope['conversations'] as Map).values
        .cast<Map<String, dynamic>>();
    final c = <Map<String, dynamic>>[], m = <Map<String, dynamic>>[];
    for (final s in sessions) {
      c.add({
        'id': s['id'],
        'title': s['title'],
        'scope': s['scope'],
        'game_id': s['gameId'],
        'created_at': _utc(s['createdAt']),
        'modified_at': _utc(s['updatedAt']),
        'opened': s['opened'] == true,
      });
      for (final message
          in (s['messages'] as List).cast<Map<String, dynamic>>()) {
        m.add(_messageRecord(s['id'] as String, message));
      }
    }
    // Parent rows are queued before children. Each upload is independently
    // replayable; a failure cannot acknowledge the remaining local mutations.
    final beforeConversations = _baselines['conversations'];
    final beforeMessages = _baselines['messages'];
    if (beforeConversations == null || beforeMessages == null) {
      throw StateError('Read conversations before editing');
    }
    final nextC = {for (final row in c) row['id'] as String: row};
    final nextM = {for (final row in m) row['id'] as String: row};
    final removedM = beforeMessages.keys
        .where(
          (id) =>
              !nextM.containsKey(id) &&
              (onlyIds == null ||
                  onlyIds.contains(beforeMessages[id]!['conversation_id'])),
        )
        .toList();
    final removedC = beforeConversations.keys
        .where(
          (id) =>
              !nextC.containsKey(id) &&
              (onlyIds == null || onlyIds.contains(id)),
        )
        .toList();
    await database.writeTransaction((tx) async {
      for (final r in c) {
        if (!_same(r, beforeConversations[r['id']])) {
          await _put(tx, 'conversations', r);
        }
      }
      for (final r in m) {
        if (!_same(r, beforeMessages[r['id']])) await _put(tx, 'messages', r);
      }
      for (final id in removedM) {
        await _put(tx, 'messages', beforeMessages[id]!, delete: true);
      }
      for (final id in removedC) {
        await _put(tx, 'conversations', beforeConversations[id]!, delete: true);
        await tx.execute('DELETE FROM run_checkpoints WHERE id=?', [id]);
      }
      for (final s in sessions) {
        final Map<String, Map<String, dynamic>> localMeta =
            <String, Map<String, dynamic>>{};
        for (final Map<String, dynamic> message
            in (s['messages'] as List).cast<Map<String, dynamic>>()) {
          final String? msgId = message['id'] as String?;
          if (msgId == null || msgId.isEmpty) continue;
          final String? state = message['state'] as String?;
          final bool keepLocalState =
              state == 'streaming' ||
              state == 'cancelled' ||
              state == 'incomplete';
          final Object? summary = message['runSummary'];
          if (keepLocalState || summary is Map) {
            localMeta[msgId] = <String, dynamic>{
              if (keepLocalState) 'state': state,
              if (summary is Map) 'runSummary': summary,
            };
          }
        }
        final bool pinned = s['pinned'] == true;
        final bool customTitle = s['customTitle'] == true;
        final String? agentThreadVersion =
            s['agentThreadVersion'] is String &&
                (s['agentThreadVersion'] as String).isNotEmpty
            ? s['agentThreadVersion'] as String
            : null;
        final bool hasExtraLocalMeta =
            localMeta.isNotEmpty ||
            pinned ||
            customTitle ||
            agentThreadVersion != null;
        if (s['lastRun'] != null || hasExtraLocalMeta) {
          final Object payload = !hasExtraLocalMeta
              ? s['lastRun']!
              : <String, dynamic>{
                  '_localMetaV2': true,
                  if (s['lastRun'] != null) 'lastRun': s['lastRun'],
                  if (pinned) 'pinned': true,
                  if (customTitle) 'customTitle': true,
                  'agentThreadVersion': ?agentThreadVersion,
                  if (localMeta.isNotEmpty) 'messages': localMeta,
                };
          await tx.execute(
            'INSERT OR REPLACE INTO run_checkpoints(id,payload,modified_at) VALUES(?,?,?)',
            [s['id'], jsonEncode(payload), s['updatedAt']],
          );
        } else {
          await tx.execute('DELETE FROM run_checkpoints WHERE id=?', [s['id']]);
        }
      }
    });
    for (final id in removedC) {
      beforeConversations.remove(id);
    }
    for (final id in removedM) {
      beforeMessages.remove(id);
    }
    beforeConversations.addAll(nextC);
    beforeMessages.addAll(nextM);
    // Local edits can have the same null SDK version header before upload.
    // Invalidate only affected parents so a subsequent read observes the write.
    for (final id in {...nextC.keys, ...removedC}) {
      _conversationHeaders.remove(id);
    }
  }
}

class BoardSyncConnector extends PowerSyncBackendConnector {
  BoardSyncConnector({
    required this.client,
    required this.store,
    required this.token,
    required this.active,
    required this.userId,
  });
  final AppJsonClient client;
  final BoardPersonalStore store;
  final Future<String> Function() token;
  final bool Function() active;
  final String userId;
  late final _scope = WorkspaceScope(
    active,
    cancelled: () => StateError('Account scope changed'),
  );

  BoardSyncConnector forConnection(bool Function() isCurrent) =>
      BoardSyncConnector(
        client: client,
        store: store,
        token: token,
        active: isCurrent,
        userId: userId,
      );

  @override
  Future<PowerSyncCredentials?> fetchCredentials() => _scope.run(() async {
    final credential = await _scope.run(token);
    final data = await client.request(
      '/v1/sync/credentials',
      body: {},
      token: credential,
    );
    return boardSyncCredentials(client, data, userId: userId);
  });

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    if (!identical(database, store.database)) {
      throw StateError('Personal database changed');
    }
    final batch = await _scope.run(() => database.getCrudBatch(limit: 1));
    if (batch == null) return;
    final entry = batch.crud.single;
    if (!_fields.containsKey(entry.table) || entry.metadata == null) {
      throw StateError('Unmapped mutation retained');
    }
    final mutation = jsonDecode(entry.metadata!) as Map<String, dynamic>;
    if (mutation['record_id'] != entry.id ||
        mutation['entity'] != entry.table) {
      throw StateError('Mutation identity mismatch');
    }
    final credential = await _scope.run(token);
    final data = await _scope.run(
      () => client.request(
        '/v1/sync/upload',
        token: credential,
        body: {
          'dataset_id': store.datasetId,
          'mutations': [mutation],
        },
      ),
    );
    final results = data['results'] as List;
    if (results.length != 1 ||
        results.single['id'] != mutation['id'] ||
        results.single['status'] != 'applied') {
      throw StateError('Invalid upload acknowledgement');
    }
    _scope.check();
    await batch.complete();
  }
}
