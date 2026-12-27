import '../models/remote_library_update.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:app_core/http_client.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/models/connectivity_status.dart';
import '../models/asset_source_config.dart';
import '../models/cached_asset.dart';
import '../models/game_resource.dart';
import '../models/published_catalog.dart';
import 'cancellable_asset_bytes.dart';
import 'browser_asset_cache_stub.dart'
    if (dart.library.js_interop) 'browser_asset_cache_web.dart';

/// Anonymous SQL publications and content-addressed, origin-scoped caches.
/// Account credentials and legacy JSON manifests never enter this transport.
class RemoteAssetService {
  static const _snapshotMaxBytes = 16 * 1024 * 1024;
  static const _publishedMaxBytes = 64 * 1024 * 1024;
  RemoteAssetService({
    http.Client? client,
    Uri? Function()? serviceOrigin,
    this.requestTimeout = const Duration(seconds: 20),
    this.browser = kIsWeb,
    this.cacheDirectory,
  }) : _client = client ?? createAppHttpClient(),
       _origin = serviceOrigin ?? (() => kIsWeb ? Uri.base : null);

  final http.Client _client;
  final Uri? Function() _origin;
  final bool browser;
  final Directory? cacheDirectory;
  final Duration requestTimeout;
  final _active = <Completer<void>>{};
  final _pending = <String, Future<Uint8List?>>{};
  final _downloads = <String, Future<void>>{};
  final _readConsumers = <Future<void>, Set<Future<void>>>{};
  String? _scope;
  PublishedCatalog? _catalog;
  Future<void>? _restoreTask;
  Future<bool>? _catalogTask;
  List<({int revision, String id, bool removed})> lastDelta = const [];
  bool _closed = false;
  int _sequence = 0;

  bool get usesPublishedLibrary => _origin() != null;
  bool get accessAllowed => true;
  Uri? get serviceOrigin => _currentOrigin();
  PublishedCatalog? get catalog => _currentOrigin() == null ? null : _catalog;

  Uri? _currentOrigin() {
    if (_closed) return null;
    final value = _origin();
    final next = value?.origin;
    if (_scope != next) {
      for (final abort in _active.toList()) {
        if (!abort.isCompleted) abort.complete();
      }
      _scope = next;
      _catalog = null;
      lastDelta = const [];
      _restoreTask = null;
      _catalogTask = null;
    }
    return value == null ? null : Uri.parse(value.origin);
  }

  Uri _base(Uri origin) => origin.resolve(
    '${browser ? '/api' : ''}/v1/apps/board_game_agent/catalog',
  );
  String _prefix(Uri origin) =>
      'board-catalog-v1/${sha256.convert(utf8.encode(origin.origin))}';
  String _objectKey(Uri origin, GameResource resource) =>
      '${_prefix(origin)}/objects/${resource.sha256}.${resource.format}';
  bool _current(Uri origin) => _currentOrigin()?.origin == origin.origin;
  bool _sameResource(Uri origin, String path, GameResource resource) =>
      _current(origin) && _catalog?.files[path]?.sha256 == resource.sha256;

  void dispose() {
    _closed = true;
    for (final abort in _active.toList()) {
      if (!abort.isCompleted) abort.complete();
    }
    _client.close();
  }

  static bool validPath(String path) => validCatalogPath(path);

  Uri? resourceUri(String path) {
    final origin = _currentOrigin();
    final resource = _catalog?.files[path];
    if (origin == null || resource == null || !validPath(path)) return null;
    return origin.resolve('${browser ? '/api' : ''}${resource.contentUrl!}');
  }

  Future<http.Response> _request(
    Uri uri, {
    String method = 'GET',
    Completer<void>? abort,
    Future<void>? abortTrigger,
    String? jsonBody,
    Map<String, String>? headers,
    Duration? timeout,
    int maxBytes = 4 * 1024 * 1024,
    void Function(int received, int? total)? onProgress,
  }) async {
    if (_closed || abort?.isCompleted == true) {
      throw StateError('Request cancelled');
    }
    final cancellation = Completer<void>();
    _active.add(cancellation);
    final timer = Timer(timeout ?? requestTimeout, () {
      if (!cancellation.isCompleted) cancellation.complete();
    });
    (abortTrigger ?? abort?.future)?.then((_) {
      if (!cancellation.isCompleted) cancellation.complete();
    });
    final request = http.AbortableRequest(
      method,
      uri,
      abortTrigger: cancellation.future,
    )..followRedirects = false;
    if (headers != null && headers.isNotEmpty) {
      request.headers.addAll(headers);
    }
    if (jsonBody != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonBody);
    }
    Future<http.StreamedResponse>? pendingResponse;
    var responseClaimed = false;
    try {
      pendingResponse = _client.send(request);
      final stream = await awaitAssetRead(pendingResponse, cancellation.future);
      responseClaimed = true;
      final totalBytes =
          stream.contentLength != null && stream.contentLength! > 0
          ? stream.contentLength
          : null;
      final body = await readAssetBytes(
        stream.stream,
        abort: cancellation.future,
        maxBytes: maxBytes,
        onProgress: onProgress == null
            ? null
            : (received) => onProgress(received, totalBytes),
      );
      if (cancellation.isCompleted) throw StateError('Request cancelled');
      return http.Response.bytes(
        body,
        stream.statusCode,
        headers: stream.headers,
      );
    } on TimeoutException {
      if (_closed || !_current(Uri.parse(uri.origin))) {
        throw StateError('资料入口已变化');
      }
      rethrow;
    } finally {
      // A custom client may ignore abort until headers arrive. Exactly one
      // owner releases its body, even if cancellation wins just as headers
      // arrive and before readAssetBytes takes ownership of the stream.
      if (!responseClaimed && pendingResponse != null) {
        unawaited(
          pendingResponse
              .then<void>((response) => response.stream.listen((_) {}).cancel())
              .catchError((Object _) {}),
        );
      }
      timer.cancel();
      if (!cancellation.isCompleted) cancellation.complete();
      _active.remove(cancellation);
    }
  }

  Future<Uint8List?> _readPublishedCache(
    String key,
    String digest, {
    Future<void>? abort,
  }) async {
    try {
      final Uint8List? bytes;
      if (browser) {
        bytes = await readBrowserAsset(key);
      } else {
        final file = await _file(key);
        if (!await file.exists()) return null;
        if (await file.length() > _publishedMaxBytes) return null;
        bytes = await file.readAsBytes();
      }
      if (bytes == null || bytes.isEmpty || bytes.length > _publishedMaxBytes) {
        return null;
      }
      final actual = await digestAssetBytes(bytes, abort: abort);
      return actual == digest ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writePublishedCache(String key, Uint8List bytes) async {
    if (bytes.length > _publishedMaxBytes) return;
    try {
      await _write(key, bytes);
    } catch (_) {
      // Cache persistence is best-effort (e.g. quota exceeded or no storage).
    }
  }

  Future<List<String>> expansionIdsForCitation(
    Uri origin,
    String editionId,
    Completer<void> abort,
  ) async {
    if (!_current(origin) ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,79}$').hasMatch(editionId)) {
      throw const FormatException('invalid_edition');
    }
    final data = await _json(
      origin.resolve(
        '${browser ? '/api' : ''}/v1/apps/board_game_agent/catalog/editions/${Uri.encodeComponent(editionId)}',
      ),
      abort,
    );
    final edition = data['edition'];
    if (!_current(origin) ||
        edition is! Map ||
        edition['id'] != editionId ||
        edition['expansions'] is! List) {
      return [];
    }
    return [
      for (final item in edition['expansions'] as List)
        if (item is Map &&
            item['status'] == 'complete' &&
            item['expansion_id'] is String)
          item['expansion_id'] as String,
    ];
  }

  /// Read only published evidence. Never send the conversation or a private prompt.
  Future<Map<String, dynamic>> readRuleIndex({
    required Uri origin,
    required Map<String, Object> scope,
    required Completer<void> abort,
    List<String>? ids,
  }) async {
    if (!_current(origin)) throw StateError('publication_unavailable');
    final operation = ids == null ? 'toc' : 'sections';
    final response = await _request(
      origin.resolve(
        '${browser ? '/api' : ''}/v1/apps/board_game_agent/rules/$operation',
      ),
      method: 'POST',
      jsonBody: jsonEncode({...scope, 'section_ids': ?ids}),
      abort: abort,
      timeout: const Duration(seconds: 8),
    );
    if (!_current(origin) || abort.isCompleted || response.statusCode != 200) {
      throw StateError('publication_unavailable');
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map<String, dynamic> ||
        data['revision'] != scope['publication_revision'] ||
        data['edition_id'] != scope['edition_id']) {
      throw const FormatException('invalid_rule_scope');
    }
    return data;
  }

  Future<List<int>> publishedBytes(
    String resourceId,
    int revision,
    String digest, {
    Completer<void>? abort,
    void Function(int received, int? total)? onProgress,
  }) async {
    final origin = serviceOrigin;
    if (origin == null ||
        revision < 1 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,255}$').hasMatch(resourceId)) {
      throw const FormatException('invalid_reference');
    }
    final cacheKey = '${_prefix(origin)}/published/$digest.bin';
    final cached = await _readPublishedCache(
      cacheKey,
      digest,
      abort: abort?.future,
    );
    if (abort?.isCompleted == true) {
      throw StateError('Request cancelled');
    }
    final uri = origin.resolve(
      '${browser ? '/api' : ''}/v1/apps/board_game_agent/catalog/resources/${Uri.encodeComponent(resourceId)}/content?version=$digest&publication_revision=$revision',
    );
    final response = await _request(
      uri,
      abort: abort,
      headers: cached == null ? null : {'If-None-Match': '"$digest"'},
      maxBytes: _publishedMaxBytes,
      onProgress: onProgress,
    );
    if (!_current(origin)) {
      throw StateError('publication_unavailable');
    }
    if (response.statusCode == 304 && cached != null) {
      return cached;
    }
    if (response.statusCode != 200 ||
        response.bodyBytes.isEmpty ||
        await digestAssetBytes(response.bodyBytes, abort: abort?.future) !=
            digest) {
      throw StateError('publication_unavailable');
    }
    if (cached == null && abort?.isCompleted != true) {
      await _writePublishedCache(cacheKey, response.bodyBytes);
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> _json(Uri uri, Completer<void> abort) async {
    final response = await _request(uri, abort: abort);
    if (response.statusCode == 409) throw const _CatalogChanged();
    if (response.statusCode != 200) throw StateError('公开资料服务暂不可用');
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is! Map<String, dynamic> ||
        value['protocol'] != 1 ||
        value['revision'] is! int ||
        (value['revision'] as int) < 0) {
      throw const FormatException('Invalid catalog response');
    }
    return value;
  }

  Future<File> _file(String key) async {
    final directory = cacheDirectory ?? await getApplicationSupportDirectory();
    return File('${directory.path}/$key');
  }

  Future<Uint8List?> _read(String key) async {
    if (browser) return readBrowserAsset(key);
    final file = await _file(key);
    if (!await file.exists()) return null;
    if (await file.length() > _snapshotMaxBytes) {
      throw const FormatException('Catalog cache too large');
    }
    return file.readAsBytes();
  }

  Future<void> _write(String key, Uint8List bytes) async {
    if (browser) return writeBrowserAsset(key, bytes);
    final target = await _file(key);
    await target.parent.create(recursive: true);
    final staged = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.${_sequence++}.tmp',
    );
    try {
      await staged.writeAsBytes(bytes, flush: true);
      await staged.rename(target.path);
    } finally {
      if (await staged.exists()) await staged.delete();
    }
  }

  Future<void> restoreCatalog() async {
    final origin = _currentOrigin();
    if (origin == null || _catalog != null) return;
    if (_restoreTask != null) return _restoreTask;
    final task = () async {
      try {
        final bytes = await _read('${_prefix(origin)}/snapshot.json');
        if (bytes == null) return;
        if (bytes.length > _snapshotMaxBytes) {
          throw const FormatException('Catalog cache too large');
        }
        final decoded = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        final restored = PublishedCatalog.fromJson(decoded);
        if (_current(origin) && _catalog == null) _catalog = restored;
      } on FileSystemException {
        debugPrint('[catalog] saved snapshot is unreadable');
      } on FormatException {
        /* A new network snapshot may replace invalid cache data. */
      } on TypeError {
        /* Never recover through the old bundled catalog. */
      }
    }();
    _restoreTask = task;
    try {
      await task;
    } finally {
      if (identical(_restoreTask, task)) _restoreTask = null;
    }
  }

  Future<PublishedCatalog> loadCatalog({bool refresh = false}) async {
    final origin = _currentOrigin();
    if (origin == null) throw StateError('请配置应用服务地址');
    await restoreCatalog();
    if (!_current(origin)) throw StateError('资料入口已变化');
    if (_catalog == null || refresh) await refreshCatalog();
    if (!_current(origin)) throw StateError('资料入口已变化');
    return _catalog!;
  }

  Future<bool> refreshCatalog({int? knownRevision}) {
    final origin = _currentOrigin();
    if (origin == null) return Future.error(StateError('请配置应用服务地址'));
    if (_catalogTask case final active?) {
      // A cold load may have started before a publication notification.
      // Join it, then fetch only if it could not satisfy the new watermark.
      if (knownRevision == null) return active;
      return active.then((changed) async {
        if (!_current(origin)) throw StateError('资料入口已变化');
        if ((_catalog?.revision ?? -1) >= knownRevision) return changed;
        return await refreshCatalog(knownRevision: knownRevision) || changed;
      });
    }
    final task = () async {
      await restoreCatalog();
      final abort = Completer<void>();
      final timer = Timer(const Duration(seconds: 60), () {
        if (!abort.isCompleted) abort.complete();
      });
      try {
        for (var attempt = 0; attempt < 2; attempt++) {
          if (!_current(origin) || abort.isCompleted) {
            throw StateError('资料请求已取消');
          }
          try {
            final next = await _fetchCatalog(
              origin,
              abort,
              knownRevision: attempt == 0 ? knownRevision : null,
            );
            if (!_current(origin) || abort.isCompleted) {
              throw StateError('资料入口已变化');
            }
            if (identical(next, _catalog)) return false;
            try {
              await _write(
                '${_prefix(origin)}/snapshot.json',
                Uint8List.fromList(utf8.encode(jsonEncode(next.toJson()))),
              );
            } catch (error) {
              debugPrint('[catalog] cache write failed (${error.runtimeType})');
            }
            if (!_current(origin) || abort.isCompleted) {
              throw StateError('资料入口已变化');
            }
            _catalog = next;
            return true;
          } on _CatalogChanged {
            if (attempt == 1) rethrow;
          }
        }
        throw StateError('资料版本正在变化，请重试');
      } finally {
        timer.cancel();
        if (!abort.isCompleted) abort.complete();
      }
    }();
    _catalogTask = task;
    task
        .whenComplete(() {
          if (identical(_catalogTask, task)) _catalogTask = null;
        })
        .catchError((Object _) => false);
    return task;
  }

  Future<PublishedCatalog> _fetchCatalog(
    Uri origin,
    Completer<void> abort, {
    int? knownRevision,
  }) async {
    final base = _base(origin);
    final previous = _catalog;
    final target =
        knownRevision != null &&
            (previous == null || knownRevision >= previous.revision)
        ? knownRevision
        : (await _json(Uri.parse('$base/revision'), abort))['revision'] as int;
    if (previous?.revision == target) return previous!;
    if (previous != null && target < previous.revision) {
      throw const FormatException('Catalog revision moved backwards');
    }
    final editions = <String, Map<String, dynamic>>{...?previous?.editions};
    final wanted = <String>{};
    final delta = <({int revision, String id, bool removed})>[];
    String? cursor;
    final cursors = <String>{};
    for (var page = 0; ; page++) {
      if (page >= 100 || abort.isCompleted) throw StateError('资料目录超过检查范围');
      final uri = (previous == null ? base : Uri.parse('$base/changes'))
          .replace(
            queryParameters: {
              'limit': '200',
              if (previous != null) 'after': '${previous.revision}',
              'cursor': ?cursor,
            },
          );
      final body = await _json(uri, abort);
      if (body['revision'] != target) throw const _CatalogChanged();
      for (final raw in body['items'] as List) {
        final item = (raw as Map).cast<String, dynamic>();
        final id = item[previous == null ? 'id' : 'edition_id'] as String;
        if (id.isEmpty || id.length > 256) {
          throw const FormatException('Invalid edition ID');
        }
        if (previous != null) {
          final revision = item['revision'] as int? ?? target;
          if (revision <= previous.revision || revision > target) {
            throw const FormatException('Invalid revision');
          }
          delta.add((
            revision: revision,
            id: id,
            removed: item['kind'] == 'unpublish',
          ));
        }
        if (previous != null && item['kind'] == 'unpublish') {
          editions.remove(id);
          wanted.remove(id);
        } else if (previous == null || item['kind'] == 'upsert') {
          wanted.add(id);
        } else {
          throw const FormatException('Invalid catalog change');
        }
        if (wanted.length > 10000) {
          throw const FormatException('Catalog too large');
        }
      }
      cursor = body['next_cursor'] as String?;
      if (cursor == null) {
        if (previous != null && body['through_revision'] != target) {
          throw const FormatException('Incomplete catalog changes');
        }
        break;
      }
      if (!cursors.add(cursor)) {
        throw const FormatException('Repeated catalog cursor');
      }
    }
    // Count the final list, including its JSON envelope and separators. An
    // upsert replaces its old version even when the whole catalog changes.
    for (final id in wanted) {
      editions.remove(id);
    }
    var metadataBytes = utf8
        .encode(
          jsonEncode({
            'protocol': 1,
            'revision': target,
            'editions': editions.values.toList(),
          }),
        )
        .length;
    var hasEntry = editions.isNotEmpty;
    if (metadataBytes > _snapshotMaxBytes) {
      throw const FormatException('Catalog metadata budget exceeded');
    }
    final ids = wanted.toList();
    for (var start = 0; start < ids.length; start += 4) {
      final batch = await Future.wait(
        ids.skip(start).take(4).map((id) async {
          final uri = base.replace(
            pathSegments: [...base.pathSegments, 'editions', id],
          );
          final body = await _json(uri, abort);
          if (body['revision'] != target) throw const _CatalogChanged();
          final edition = (body['edition'] as Map).cast<String, dynamic>();
          if (edition['id'] != id) {
            throw const FormatException('Edition identity mismatch');
          }
          return MapEntry(id, edition);
        }),
      );
      for (final entry in batch) {
        metadataBytes +=
            utf8.encode(jsonEncode(entry.value)).length + (hasEntry ? 1 : 0);
        hasEntry = true;
        if (metadataBytes > _snapshotMaxBytes) {
          throw const FormatException('Catalog metadata budget exceeded');
        }
      }
      editions.addEntries(batch);
    }
    final end = await _json(Uri.parse('$base/revision'), abort);
    if (end['revision'] != target) throw const _CatalogChanged();
    final parsed = PublishedCatalog.fromJson({
      'protocol': 1,
      'revision': target,
      'editions': editions.values.toList(),
    });
    lastDelta = List.unmodifiable(delta);
    return parsed;
  }

  /// Recover a missed notification without assigning later publications to it.
  /// The first page fixes a server cursor. Replay prior membership to distinguish
  /// an upsert of an existing edition from an addition.
  Future<Map<String, RemoteLibraryChangeKind>> recoverChanges(
    int revision,
  ) async {
    final origin = _currentOrigin();
    if (origin == null ||
        revision < 1 ||
        revision > (_catalog?.revision ?? 0)) {
      return {};
    }
    final abort = Completer<void>();
    final timer = Timer(const Duration(seconds: 15), () {
      if (!abort.isCompleted) abort.complete();
    });
    final members = <String>{}, changes = <String, RemoteLibraryChangeKind>{};
    String? cursor;
    final cursors = <String>{};
    try {
      for (var page = 0; page < 100; page++) {
        final uri = Uri.parse('${_base(origin)}/changes').replace(
          queryParameters: {'after': '0', 'limit': '200', 'cursor': ?cursor},
        );
        final response = await _json(uri, abort);
        if (!_current(origin) ||
            abort.isCompleted ||
            response['revision'] < revision) {
          return {};
        }
        for (final raw in response['items'] as List) {
          final n = raw['revision'] as int;
          if (n > revision) return changes;
          final id = raw['edition_id'] as String;
          if (id.isEmpty || id.length > 256) return {};
          final removed = raw['kind'] == 'unpublish';
          if (!removed && raw['kind'] != 'upsert') return {};
          if (n == revision) {
            changes[id] = removed
                ? RemoteLibraryChangeKind.disabled
                : members.contains(id)
                ? RemoteLibraryChangeKind.modified
                : RemoteLibraryChangeKind.added;
          }
          if (removed) {
            members.remove(id);
          } else {
            members.add(id);
          }
        }
        cursor = response['next_cursor'] as String?;
        if (cursor == null) return changes;
        if (!cursors.add(cursor)) break;
      }
    } finally {
      timer.cancel();
    }
    return {};
  }

  Future<GameResource?> _record(String path) async {
    if (!validPath(path)) return null;
    if (catalog == null) await loadCatalog();
    return _catalog?.files[path];
  }

  Future<Uint8List?> _fetch(String path) async {
    final resource = await _record(path);
    final origin = _currentOrigin();
    final uri = resourceUri(path);
    if (resource == null || origin == null || uri == null) return null;
    final key = uri.toString();
    return _pending.putIfAbsent(key, () async {
      try {
        final response = await _request(uri, maxBytes: 64 * 1024 * 1024);
        if (response.statusCode != 200 ||
            sha256.convert(response.bodyBytes).toString() != resource.sha256 ||
            !_sameResource(origin, path, resource)) {
          throw StateError('资料完整性校验未通过');
        }
        return response.bodyBytes;
      } finally {
        _pending.remove(key);
      }
    });
  }

  Future<File?> cachedFileFor(String path) async {
    if (browser || !validPath(path)) return null;
    await restoreCatalog();
    final origin = _currentOrigin(), resource = _catalog?.files[path];
    if (origin == null || resource == null) return null;
    final file = await _file(_objectKey(origin, resource));
    if (!await file.exists() || await file.length() > 512 * 1024 * 1024) {
      return null;
    }
    if ((await sha256.bind(file.openRead()).first).toString() !=
            resource.sha256 ||
        !_sameResource(origin, path, resource)) {
      return null;
    }
    return file;
  }

  Future<Uint8List?> cachedBytesFor(String path) async {
    if (!validPath(path)) return null;
    await restoreCatalog();
    final origin = _currentOrigin(), resource = _catalog?.files[path];
    if (origin == null || resource == null) return null;
    if (browser) {
      final bytes = await readBrowserAsset(_objectKey(origin, resource));
      return bytes != null &&
              sha256.convert(bytes).toString() == resource.sha256 &&
              _sameResource(origin, path, resource)
          ? bytes
          : null;
    }
    final file = await cachedFileFor(path);
    if (file == null || await file.length() > 64 * 1024 * 1024) return null;
    return file.readAsBytes();
  }

  /// Removes a cached payload for [path] so corrupt or rejected files can be
  /// re-fetched on retry.
  Future<void> evictCachedAsset(String path) async {
    if (!validPath(path)) return;
    final origin = _currentOrigin();
    final resource = _catalog?.files[path];
    if (origin == null || resource == null) return;
    final key = _objectKey(origin, resource);
    try {
      if (browser) {
        await deleteBrowserAsset(key);
      } else {
        final file = await _file(key);
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
      // Cache cleanup is best-effort.
    }
  }

  Future<void> _downloadNative(
    String path,
    Uri uri,
    GameResource resource,
    File target,
  ) async {
    final origin = Uri.parse(uri.origin);
    final staged = File('${target.path}.${_sequence++}.download');
    await target.parent.create(recursive: true);
    final abort = Completer<void>();
    _active.add(abort);
    final timer = Timer(const Duration(minutes: 5), () {
      if (!abort.isCompleted) abort.complete();
    });
    IOSink? sink;
    try {
      final response = await _client
          .send(
            http.AbortableRequest('GET', uri, abortTrigger: abort.future)
              ..followRedirects = false,
          )
          .timeout(requestTimeout);
      if (response.statusCode != 200) throw StateError('公开资料下载未完成');
      sink = staged.openWrite();
      var size = 0;
      await for (final chunk in response.stream) {
        size += chunk.length;
        if (size > 512 * 1024 * 1024 || abort.isCompleted) {
          throw StateError('公开资料下载未完成');
        }
        sink.add(chunk);
        await sink.flush();
      }
      await sink.close();
      sink = null;
      final digest = (await sha256.bind(staged.openRead()).first).toString();
      if (size == 0 ||
          (response.contentLength != null && size != response.contentLength) ||
          digest != resource.sha256 ||
          abort.isCompleted ||
          !_sameResource(origin, path, resource)) {
        throw StateError('资料完整性校验未通过，请重试');
      }
      await staged.rename(target.path);
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
      _active.remove(abort);
      await sink?.close();
      if (await staged.exists()) await staged.delete();
    }
  }

  Future<CachedAsset?> ensureCached({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
    bool allowCachedFallback = true,
  }) async {
    final resource = await _record(remotePath);
    final origin = _currentOrigin(), uri = resourceUri(remotePath);
    if (resource == null || origin == null || uri == null) return null;
    if (browser) {
      final response = await _request(uri, method: 'HEAD');
      if (response.statusCode != 200 ||
          !_sameResource(origin, remotePath, resource)) {
        return null;
      }
      return CachedAsset(
        remotePath: remotePath,
        localPath: uri.toString(),
        exists: true,
        fromRemote: true,
        sourceId: 'app_service',
      );
    }
    final cached = await cachedFileFor(remotePath);
    var downloaded = false;
    final target = await _file(_objectKey(origin, resource));
    if (cached == null || forceRefresh) {
      try {
        await _downloads.putIfAbsent(
          target.path,
          () => _downloadNative(remotePath, uri, resource, target).whenComplete(
            () {
              _downloads.remove(target.path);
            },
          ),
        );
        downloaded = true;
      } catch (_) {
        if (!allowCachedFallback || cached == null) rethrow;
      }
    }
    if (!_sameResource(origin, remotePath, resource)) return null;
    return CachedAsset(
      remotePath: remotePath,
      localPath: target.path,
      exists: true,
      fromRemote: downloaded,
      sourceId: 'app_service',
    );
  }

  Future<List<int>?> loadBytes({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    int maxBytes = 64 * 1024 * 1024,
    Duration? timeout,
    Future<void>? abortTrigger,
  }) async {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    if (timeout != null ||
        abortTrigger != null ||
        maxBytes != 64 * 1024 * 1024) {
      final read = _loadBoundedBytes(
        remotePath,
        maxBytes,
        timeout ?? requestTimeout,
        abortTrigger,
      );
      if (abortTrigger != null) {
        // Track cleanup by consumer, never by the common HTTP client. A Run
        // can drain its own cancelled reads without waiting for a PDF viewer.
        final cleanup = read.then<void>((_) {}, onError: (Object _) {});
        final consumers = _readConsumers.putIfAbsent(abortTrigger, () => {});
        consumers.add(cleanup);
        unawaited(
          cleanup.then((_) {
            consumers.remove(cleanup);
            if (consumers.isEmpty &&
                identical(_readConsumers[abortTrigger], consumers)) {
              _readConsumers.remove(abortTrigger);
            }
          }),
        );
      }
      return read;
    }
    if (browser) {
      final resource = await _record(remotePath), origin = _currentOrigin();
      if (resource == null || origin == null) return null;
      try {
        final bytes = await _fetch(remotePath);
        if (bytes != null &&
            bytes.length <= 8 * 1024 * 1024 &&
            _sameResource(origin, remotePath, resource)) {
          await writeBrowserAsset(_objectKey(origin, resource), bytes);
        }
        return bytes;
      } catch (_) {
        return cachedBytesFor(remotePath);
      }
    }
    final asset = await ensureCached(sources: sources, remotePath: remotePath);
    if (asset == null) return null;
    final file = File(asset.localPath);
    if (await file.length() > 64 * 1024 * 1024) {
      throw StateError('资料超过单次内存读取上限');
    }
    return file.readAsBytes();
  }

  /// Await only the file handles, stream subscriptions and staging cleanup
  /// owned by this cancellation scope. Unrelated shared work stays independent.
  Future<void> drainReadConsumer(Future<void> consumerAbort) async {
    while (true) {
      final pending = _readConsumers[consumerAbort];
      if (pending == null || pending.isEmpty) return;
      await Future.wait(pending.toList());
    }
  }

  /// Small AI inputs use a bounded, cancellable read on every platform. The
  /// normal PDF viewer's streamed disk-download path stays independent.
  Future<List<int>?> _loadBoundedBytes(
    String path,
    int maxBytes,
    Duration timeout,
    Future<void>? abortTrigger,
  ) async {
    final abort = Completer<void>();
    _active.add(abort);
    final timer = Timer(timeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    abortTrigger?.then((_) {
      if (!abort.isCompleted) abort.complete();
    });
    final origin = _currentOrigin();
    void guard() {
      if (abort.isCompleted) {
        throw TimeoutException('Knowledge preparation cancelled or timed out');
      }
      if (origin == null || !_current(origin)) {
        throw StateError('Library source changed');
      }
    }

    Future<List<int>?> read() async {
      final resource = await awaitAssetRead(_record(path), abort.future);
      guard();
      if (resource == null) return null;
      final key = _objectKey(origin!, resource);
      List<int>? cached;
      if (browser) {
        cached = await awaitAssetRead(readBrowserAsset(key), abort.future);
      } else {
        final file = await awaitAssetRead(_file(key), abort.future);
        if (await awaitAssetRead(file.exists(), abort.future)) {
          if (await awaitAssetRead(file.length(), abort.future) > maxBytes) {
            throw StateError('request_too_large');
          }
          cached = await readAssetBytes(
            file.openRead(),
            abort: abort.future,
            maxBytes: maxBytes,
          );
        }
      }
      guard();
      if (cached != null && cached.length > maxBytes) {
        throw StateError('request_too_large');
      }
      if (cached != null &&
          await digestAssetBytes(cached, abort: abort.future) ==
              resource.sha256 &&
          _sameResource(origin, path, resource)) {
        return cached;
      }
      final uri = resourceUri(path);
      if (uri == null) return null;
      final response = await _request(uri, abort: abort, maxBytes: maxBytes);
      guard();
      if (response.statusCode != 200) throw StateError('knowledge_unavailable');
      if (response.bodyBytes.isEmpty ||
          await digestAssetBytes(response.bodyBytes, abort: abort.future) !=
              resource.sha256 ||
          !_sameResource(origin, path, resource)) {
        throw StateError('knowledge_integrity');
      }
      try {
        if (browser) {
          await awaitAssetRead(
            writeBrowserAsset(key, response.bodyBytes),
            abort.future,
          );
        } else {
          final file = await _file(key);
          await file.parent.create(recursive: true);
          final staged = File('${file.path}.${_sequence++}.knowledge');
          try {
            await writeAssetBytes(
              staged,
              response.bodyBytes,
              abort: abort.future,
            );
            guard();
            if (!_sameResource(origin, path, resource)) {
              throw StateError('Library changed');
            }
            await staged.rename(file.path);
          } finally {
            if (await staged.exists()) await staged.delete();
          }
        }
      } catch (_) {
        // Caching is optional; identity and digest verification are mandatory.
      }
      guard();
      if (!_sameResource(origin, path, resource)) {
        throw StateError('knowledge_integrity');
      }
      return response.bodyBytes;
    }

    try {
      return await read();
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
      _active.remove(abort);
    }
  }

  Future<String?> loadText({
    required List<AssetSourceConfig> sources,
    required String remotePath,
  }) async {
    final bytes = await loadBytes(sources: sources, remotePath: remotePath);
    return bytes == null ? null : utf8.decode(bytes);
  }

  Future<String?> loadTextFromAny({
    required List<AssetSourceConfig> sources,
    required List<String> remotePaths,
  }) async {
    for (final path in remotePaths) {
      final text = await loadText(sources: sources, remotePath: path);
      if (text != null && text.trim().isNotEmpty) return text;
    }
    return null;
  }

  Future<ConnectivityStatus> checkAccess(
    AssetSourceConfig source, {
    Completer<void>? abort,
    void Function(int)? onRevision,
  }) async {
    try {
      final origin = _currentOrigin();
      if (origin == null) throw StateError('No service');
      final value = await _json(
        Uri.parse('${_base(origin)}/revision'),
        abort ?? Completer<void>(),
      );
      if (!_current(origin) || abort?.isCompleted == true) {
        throw StateError('Cancelled');
      }
      onRevision?.call(value['revision'] as int);
      return ConnectivityStatus(
        state: ConnectivityState.success,
        message: '公开资料可读取',
        checkedAt: DateTime.now(),
      );
    } catch (_) {
      return ConnectivityStatus(
        state: ConnectivityState.failure,
        message: '公开资料暂不可用，请检查应用服务地址',
        checkedAt: DateTime.now(),
      );
    }
  }
}

class _CatalogChanged implements Exception {
  const _CatalogChanged();
}
