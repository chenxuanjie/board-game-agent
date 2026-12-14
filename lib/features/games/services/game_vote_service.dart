import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../settings/services/preferences_service.dart';
import '../models/game_vote_record.dart';
import 'remote_game_vote_store.dart';

enum GameVoteSyncStatus { localOnly, syncing, synced, pending, paused }

enum GameVotePublicationStatus {
  localOnly,
  pending,
  publishing,
  published,
  failed,
  paused,
}

/// Durable local votes are independent from favorites and remote availability.
class GameVoteService extends ChangeNotifier {
  GameVoteService({
    required this.preferences,
    this.remoteProvider,
    this.namespace = GameVoteBallot.campaign,
    this.externalGames,
    this.scopeProvider,
    this.cacheLoader,
    this.cacheSaver,
  });
  final PreferencesService preferences;
  final RemoteGameVoteStore? Function()? remoteProvider;
  final String namespace;

  /// Favorites use the controller's durable collection as their source of truth.
  /// Null means that collection failed to load and must not be uploaded empty.
  final Iterable<String>? Function()? externalGames;
  final String? Function()? scopeProvider;
  final Future<String?> Function()? cacheLoader;
  final Future<void> Function(String value)? cacheSaver;
  Future<String?> _readCache() =>
      (cacheLoader ?? preferences.loadGameVoteCache)();
  Future<void> _saveCache(String value) =>
      (cacheSaver ?? preferences.saveGameVoteCache)(value);
  GameVoteCache? _cache;
  Future<void>? _loadFuture;
  Future<void>? _syncFuture;
  Future<void>? _publicationFuture;
  Future<void> _writes = Future.value();
  RemoteGameVoteStore? _activeRemote;
  Timer? _retry;
  bool _disposed = false;
  bool saving = false;
  bool Function()? canMutate;
  VoidCallback? onSaved;
  String? loadError;
  String? Function()? accountSyncError;
  String? Function()? accountPublicationError;
  GameVotePublicationStatus publicationStatus =
      GameVotePublicationStatus.localOnly;
  int _publishedRevision = -1;
  int get publishedRevision => _publishedRevision;
  String? get publicationError =>
      publicationStatus == GameVotePublicationStatus.failed
      ? accountPublicationError?.call() ?? '已保存在本机，发布失败，请重试'
      : null;
  bool Function()? cachedCountVisibility;
  bool Function()? localSelectionVisibility;
  String? get syncError => accountSyncError?.call();
  String? _scope;
  int _revision = 0;
  int _confirmation = 0;
  int _confirmedRevision = -1;
  int get selectionRevision => _revision;
  List<String> get selectedGames => List.unmodifiable(
    localSelectionVisibility?.call() == false
        ? const <String>[]
        : externalGames?.call() ?? _cache?.ballot.games ?? const <String>[],
  );
  GameVoteSyncStatus status = GameVoteSyncStatus.localOnly;
  bool get ready => _cache != null && loadError == null;
  bool get hasCachedRemoteCounts =>
      cachedCountVisibility?.call() != false &&
      (_cache?.remoteCounts.containsKey(
            accountScopeProvider?.call() ?? scopeProvider?.call() ?? _scope,
          ) ??
          false);
  bool hasVoted(String slug) => selectedGames.contains(slug);
  int count(String slug) =>
      (cachedCountVisibility?.call() == false
          ? 0
          : (_cache?.remoteCounts[accountScopeProvider?.call() ??
                    scopeProvider?.call() ??
                    _scope]?[slug] ??
                0)) +
      (hasVoted(slug) ? 1 : 0);

  void externalSelectionChanged() {
    if (_disposed || externalGames == null) return;
    _revision++;
    if (status != GameVoteSyncStatus.paused) {
      publicationStatus = GameVotePublicationStatus.pending;
    }
    _notify();
    unawaited(publish());
  }

  Future<void> load() => _loadFuture ??= _load();

  Future<VoidCallback> readForReload(PreferencesService projection) async {
    final raw = await (cacheLoader ?? projection.loadGameVoteCache)();
    final snapshot = raw == null
        ? null
        : GameVoteCache.decode(raw, namespace: namespace);
    return () {
      if (_disposed || snapshot == null) return;
      _cache = GameVoteCache(
        ballot: snapshot.ballot,
        remoteCounts: _cache?.remoteCounts ?? snapshot.remoteCounts,
        lastScope: _cache?.lastScope ?? snapshot.lastScope,
      );
      _scope =
          accountScopeProvider?.call() ??
          scopeProvider?.call() ??
          _cache?.lastScope;
      _loadFuture = Future.value();
      loadError = null;
      _notify();
    };
  }

  Future<void> reload() async {
    if (_disposed || saving) throw StateError('投票数据暂忙');
    _loadFuture = null;
    await load();
  }

  Future<void> acceptPublicCounts(
    String scope,
    Map<String, int> counts, {
    void Function()? check,
    int? revision,
  }) async {
    await load();
    await _serialize(() async {
      if (_disposed) return;
      check?.call();
      if (!ready) throw StateError('统计缓存读取失败');
      final next = GameVoteCache(
        ballot: _cache!.ballot,
        remoteCounts: {..._cache!.remoteCounts, scope: Map.of(counts)},
        lastScope: scope,
      );
      await _saveCache(next.encode());
      if (_disposed) return;
      check?.call();
      _cache = next;
      _scope = scope;
      _confirmedRevision = revision ?? _revision;
      status = _confirmedRevision == _revision
          ? GameVoteSyncStatus.synced
          : GameVoteSyncStatus.syncing;
      _confirmation++;
      _notify();
    });
  }

  void configureRemote(
    RemoteGameVoteStore? Function()? provider,
    String? Function()? scope,
  ) {
    accountRemoteProvider = provider;
    accountScopeProvider = scope;
  }

  RemoteGameVoteStore? Function()? accountRemoteProvider;
  String? Function()? accountScopeProvider;

  Future<void> _load() async {
    try {
      final raw = await _readCache();
      if (_disposed) return;
      if (raw != null) {
        _cache = GameVoteCache.decode(raw, namespace: namespace);
      } else {
        final random = Random.secure();
        final id = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        final initial = GameVoteCache(
          ballot: GameVoteBallot(deviceId: id, games: [], namespace: namespace),
        );
        await _saveCache(initial.encode());
        if (_disposed) return;
        _cache = initial;
      }
      loadError = null;
      _scope =
          accountScopeProvider?.call() ??
          scopeProvider?.call() ??
          _cache?.lastScope;
    } catch (_) {
      loadError = '投票读取失败，请重试';
      _loadFuture = null;
    }
    _notify();
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// The pressed state changes only after the local write succeeds.
  Future<bool> toggle(String slug) => _changeVote(slug);

  Future<bool> setVote(
    String slug,
    bool selected, {
    required bool Function() stillAllowed,
  }) => _changeVote(slug, desired: selected, stillAllowed: stillAllowed);

  Future<bool> _changeVote(
    String slug, {
    bool? desired,
    bool Function()? stillAllowed,
  }) async {
    if (_disposed ||
        canMutate?.call() == false ||
        externalGames != null ||
        saving ||
        !ready ||
        !GameVoteBallot.slugPattern.hasMatch(slug)) {
      return false;
    }
    saving = true;
    _notify();
    var saved = false;
    var unchanged = false;
    try {
      await _serialize(() async {
        if (_disposed ||
            canMutate?.call() == false ||
            stillAllowed?.call() == false) {
          return;
        }
        final current = _cache!;
        final games = {...current.ballot.games};
        final wasSelected = games.contains(slug);
        final selected = desired ?? !wasSelected;
        if (selected == wasSelected) {
          unchanged = true;
          return;
        }
        selected ? games.add(slug) : games.remove(slug);
        if (games.length > 256) throw StateError('Ballot limit exceeded');
        final next = GameVoteCache(
          ballot: GameVoteBallot(
            deviceId: current.ballot.deviceId,
            games: games,
            namespace: namespace,
          ),
          remoteCounts: current.remoteCounts,
          lastScope: current.lastScope,
        );
        await _saveCache(next.encode());
        if (_disposed) return;
        _cache = next;
        _revision++;
        saved = true;
      });
    } catch (_) {
      saved = false;
    } finally {
      saving = false;
      _notify();
    }
    if (saved) {
      onSaved?.call();
      if (status != GameVoteSyncStatus.paused) {
        publicationStatus = GameVotePublicationStatus.pending;
      }
      unawaited(publish());
    }
    return saved || unchanged;
  }

  /// Coalesce refreshes; a newer local vote gets another upload after this run.
  Future<void> sync({bool fresh = false}) {
    if (_disposed) return Future.value();
    _retry?.cancel();
    if (_syncFuture != null) {
      // Forward a new user refresh to the coordinator. Merely returning the old
      // future would swallow its cache-bypass/follow-up request.
      final remote = fresh
          ? accountRemoteProvider?.call() ?? remoteProvider?.call()
          : null;
      if (remote != null && remote.enabled) {
        return remote.synchronize().whenComplete(remote.close);
      }
      remote?.close();
      return _syncFuture!;
    }
    final future = _sync();
    _syncFuture = future;
    return future.whenComplete(() {
      _syncFuture = null;
    });
  }

  /// Publication has its own future: a slow/failed ranking read cannot hold a
  /// newly saved cancellation behind it. The coordinator owns bounded retries.
  Future<void> publish() {
    if (_disposed) return Future.value();
    if (_publicationFuture != null) return _publicationFuture!;
    final revision = _revision;
    final future = (() async {
      RemoteGameVoteStore? remote;
      try {
        await load();
        if (_disposed || !ready) return;
        final selection = externalGames?.call();
        if (externalGames != null && selection == null) return;
        remote = accountRemoteProvider?.call() ?? remoteProvider?.call();
        if (remote == null) {
          publicationStatus = GameVotePublicationStatus.localOnly;
          return;
        }
        if (!remote.enabled) {
          publicationStatus = GameVotePublicationStatus.paused;
          return;
        }
        beginPublication();
        final ballot = externalGames == null
            ? _cache!.ballot
            : GameVoteBallot(
                deviceId: _cache!.ballot.deviceId,
                games: selection!,
                namespace: namespace,
              );
        await remote.upload(ballot);
        if (!_disposed &&
            remote.enabled &&
            publicationStatus != GameVotePublicationStatus.paused &&
            revision == _revision) {
          confirmPublication();
        }
      } catch (_) {
        if (!_disposed) {
          if (remote != null && !remote.enabled) {
            publicationStatus = GameVotePublicationStatus.paused;
          } else {
            failPublication();
          }
        }
      } finally {
        remote?.close();
        _notify();
      }
    })();
    _publicationFuture = future;
    return future.whenComplete(() {
      _publicationFuture = null;
      if (!_disposed &&
          revision != _revision &&
          publicationStatus != GameVotePublicationStatus.paused) {
        unawaited(publish());
      }
    });
  }

  void beginPublication() {
    if (_disposed) return;
    publicationStatus = GameVotePublicationStatus.publishing;
    _notify();
  }

  void confirmPublication() {
    if (_disposed) return;
    _publishedRevision = _revision;
    publicationStatus = GameVotePublicationStatus.published;
    _notify();
  }

  void failPublication() {
    if (_disposed) return;
    publicationStatus = GameVotePublicationStatus.failed;
    _notify();
  }

  void markPublicFailure() {
    if (_disposed) return;
    status = GameVoteSyncStatus.pending;
    _notify();
  }

  void beginPublicSync() {
    if (_disposed) return;
    status = GameVoteSyncStatus.syncing;
    _notify();
  }

  void pausePublicSync() {
    if (_disposed) return;
    _retry?.cancel();
    status = GameVoteSyncStatus.paused;
    publicationStatus = GameVotePublicationStatus.paused;
    _notify();
  }

  Future<void> _sync() async {
    await load();
    if (_disposed || !ready) return;
    RemoteGameVoteStore? remote;
    final revision = _revision;
    final confirmation = _confirmation;
    try {
      final selection = externalGames?.call();
      if (externalGames != null && selection == null) {
        status = GameVoteSyncStatus.pending;
        _notify();
        return;
      }
      remote = accountRemoteProvider?.call() ?? remoteProvider?.call();
      _scope =
          remote?.scope ??
          accountScopeProvider?.call() ??
          scopeProvider?.call() ??
          (externalGames != null ? _cache?.lastScope : null);
      final own = externalGames == null
          ? _cache!.ballot
          : GameVoteBallot(
              deviceId: _cache!.ballot.deviceId,
              games: selection!,
              namespace: namespace,
            );
      if (own.games.any((slug) => !GameVoteBallot.slugPattern.hasMatch(slug)) ||
          own.games.length >
              (namespace == GameVoteBallot.favoritesNamespace ? 2048 : 256)) {
        throw const FormatException('Invalid reaction selection');
      }
      if (externalGames != null) {
        await _serialize(() async {
          if (_disposed) return;
          final next = GameVoteCache(
            ballot: own,
            remoteCounts: _cache!.remoteCounts,
            lastScope: _scope,
          );
          await _saveCache(next.encode());
          if (!_disposed) _cache = next;
        });
        if (_disposed) return;
      }
      if (remote == null) {
        status = GameVoteSyncStatus.localOnly;
        _notify();
        return;
      }
      _activeRemote = remote;
      if (!remote.enabled) {
        pausePublicSync();
        return;
      }
      // The coordinator reads the public aggregate and owns its retries.
      await remote.synchronize();
    } catch (_) {
      if (_disposed) return;
      if (remote != null && !remote.enabled) {
        pausePublicSync();
        return;
      }
      if (_confirmation != confirmation && syncError == null) return;
      status = GameVoteSyncStatus.pending;
    } finally {
      remote?.close();
      _activeRemote = null;
      _notify();
      if (!_disposed &&
          remote != null &&
          remote.enabled &&
          _confirmedRevision < _revision &&
          revision != _revision) {
        // Run only after the coalescing future has cleared.
        _retry?.cancel();
        _retry = Timer(Duration.zero, () => unawaited(sync()));
      }
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _retry?.cancel();
    _activeRemote?.close();
    super.dispose();
  }
}
