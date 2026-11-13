part of '../app_controller.dart';

extension AppCollectionController on AppController {
  List<GameInfo> get defaultNationalDayGames {
    const slugs = ['carcassonne_3', 'splendor', 'harmonies'];
    final preferred = slugs.expand(
      (slug) => games.where((game) => game.slug == slug),
    );
    return {...preferred, ...games}.take(3).toList();
  }

  List<GameInfo> get nationalDayGames {
    return nationalDayList
        .rankByVotes(gameVotes.count)
        .expand((slug) => games.where((game) => game.slug == slug))
        .toList();
  }

  String get nationalDayShareText =>
      '${copy.localized('国庆聚会 · 桌游清单', 'National Day · Games to play')}\n'
      '${nationalDayGames.map((game) => '• ${game.title}｜${game.playerCount}｜${game.playTime}').join('\n')}';

  Future<bool> toggleFavorite(GameInfo game) => _changeFavorite(game);

  Future<bool> setFavorite(
    GameInfo game,
    bool selected, {
    required bool Function() stillAllowed,
  }) => _changeFavorite(game, desired: selected, stillAllowed: stillAllowed);

  Future<bool> _changeFavorite(
    GameInfo game, {
    bool? desired,
    bool Function()? stillAllowed,
  }) async {
    if (_requirePersonalAccount && identityUserId == null) return false;
    if (_identityScopeRequests > 0 ||
        (_switchingIdentityScope && _personalReloadWork == null)) {
      return false;
    }
    final epoch = _identityScopeEpoch;
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    // Wait before joining the mutation queue. Joining first would deadlock a
    // projection that is draining that queue. Keep the user's intended state.
    while (_personalReloadWork != null) {
      desired ??= !isFavorite(game);
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return false;
      try {
        await _personalReloadWork!.timeout(remaining);
      } catch (_) {
        return false;
      }
      if (_controllerDisposed ||
          epoch != _identityScopeEpoch ||
          _identityScopeRequests > 0) {
        return false;
      }
    }
    final Future<bool> operation = _favoriteMutationQueue
        .catchError((Object _) {})
        .then<bool>(
          (_) => epoch == _identityScopeEpoch && !_controllerDisposed
              ? _toggleFavoriteNow(
                  game,
                  desired: desired,
                  stillAllowed: () =>
                      epoch == _identityScopeEpoch &&
                      !_controllerDisposed &&
                      (stillAllowed?.call() ?? true),
                  idempotent: stillAllowed != null,
                )
              : false,
        );
    _favoriteMutationQueue = operation.then<void>((_) {});
    return operation;
  }

  Future<bool> _toggleFavoriteNow(
    GameInfo game, {
    bool? desired,
    required bool Function() stillAllowed,
    required bool idempotent,
  }) async {
    final slug = game.slug.trim();
    if (slug.isEmpty) return false;
    if (!await _ensureFavoriteRecords()) return false;
    if (!stillAllowed()) return false;

    final current = _favoriteCreatedAtBySlug.containsKey(slug);
    final selected = desired ?? !current;
    if (idempotent && selected == current) return true;
    final previous = Map<String, DateTime>.of(_favoriteCreatedAtBySlug);
    if (!selected) {
      _favoriteCreatedAtBySlug.remove(slug);
    } else {
      _favoriteCreatedAtBySlug[slug] = DateTime.now().toUtc();
    }
    _notifyListeners();

    try {
      await _preferencesService.saveFavoriteGames(
        _favoriteCreatedAtBySlug.entries.map(
          (entry) =>
              FavoriteGameRecord(gameSlug: entry.key, createdAt: entry.value),
        ),
      );
      _favoriteRecordsLoaded = true;
      _committedFavoriteSlugs
        ..clear()
        ..addAll(_favoriteCreatedAtBySlug.keys);
      favoriteStatistics.externalSelectionChanged();
      return true;
    } catch (error) {
      _favoriteCreatedAtBySlug
        ..clear()
        ..addAll(previous);
      _notifyListeners();
      debugPrint('[favorites] save failed: $error');
      return false;
    }
  }

  Future<bool> recordSearch(String value) {
    if (_switchingIdentityScope) return Future<bool>.value(false);
    final query = value.trim();
    if (query.isEmpty) return Future<bool>.value(false);

    final previous = List<SearchHistoryRecord>.from(_searchHistory);
    final normalized = query.toLowerCase();
    _searchHistory = <SearchHistoryRecord>[
      SearchHistoryRecord(query: query, searchedAt: DateTime.now().toUtc()),
      ..._searchHistory.where((record) => record.normalizedQuery != normalized),
    ].take(PreferencesService.recentSearchesLimit).toList(growable: false);
    final int stateVersion = ++_searchHistoryStateVersion;
    _notifyListeners();
    return _queueSearchHistorySave(
      snapshot: _searchHistory,
      previous: previous,
      stateVersion: stateVersion,
    );
  }

  Future<bool> removeSearch(String query) {
    if (_switchingIdentityScope) return Future<bool>.value(false);
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return Future<bool>.value(false);

    final previous = List<SearchHistoryRecord>.from(_searchHistory);
    _searchHistory = _searchHistory
        .where((record) => record.normalizedQuery != normalized)
        .toList(growable: false);
    final int stateVersion = ++_searchHistoryStateVersion;
    _notifyListeners();
    return _queueSearchHistorySave(
      snapshot: _searchHistory,
      previous: previous,
      stateVersion: stateVersion,
    );
  }

  Future<bool> clearSearchHistory() {
    if (_switchingIdentityScope) return Future<bool>.value(false);
    final previous = List<SearchHistoryRecord>.from(_searchHistory);
    _searchHistory = <SearchHistoryRecord>[];
    final int stateVersion = ++_searchHistoryStateVersion;
    _notifyListeners();
    return _queueSearchHistorySave(
      snapshot: _searchHistory,
      previous: previous,
      stateVersion: stateVersion,
    );
  }

  Future<bool> _queueSearchHistorySave({
    required List<SearchHistoryRecord> snapshot,
    required List<SearchHistoryRecord> previous,
    required int stateVersion,
  }) {
    final preferences = _preferencesService;
    final Future<void> write = _searchHistoryMutationQueue.then<void>(
      (_) => preferences.saveSearchHistory(snapshot),
    );
    final Future<bool> result = write.then<bool>(
      (_) => true,
      onError: (Object error, StackTrace stackTrace) {
        if (_searchHistoryStateVersion == stateVersion) {
          _searchHistory = previous;
          _notifyListeners();
        }
        debugPrint('[search-history] save failed: $error');
        return false;
      },
    );
    _searchHistoryMutationQueue = result.then<void>((_) {});
    return result;
  }

  Future<bool> recordRecentlyViewed(GameInfo game) {
    if (_switchingIdentityScope) return Future<bool>.value(false);
    final slug = game.slug.trim();
    if (slug.isEmpty) return Future<bool>.value(false);

    final previous = List<RecentGameRecord>.from(_recentGameRecords);
    final normalized = slug.toLowerCase();
    _recentGameRecords = <RecentGameRecord>[
      RecentGameRecord(gameSlug: slug, viewedAt: DateTime.now().toUtc()),
      ..._recentGameRecords.where(
        (record) => record.normalizedGameSlug != normalized,
      ),
    ].take(PreferencesService.recentGamesLimit).toList(growable: false);
    final int stateVersion = ++_recentGamesStateVersion;
    _notifyListeners();
    return _queueRecentGamesSave(
      snapshot: _recentGameRecords,
      previous: previous,
      stateVersion: stateVersion,
    );
  }

  Future<bool> removeRecentlyViewed(GameInfo game) {
    if (_switchingIdentityScope) return Future<bool>.value(false);
    final normalized = game.slug.trim().toLowerCase();
    if (normalized.isEmpty) return Future<bool>.value(false);

    final previous = List<RecentGameRecord>.from(_recentGameRecords);
    _recentGameRecords = _recentGameRecords
        .where((record) => record.normalizedGameSlug != normalized)
        .toList(growable: false);
    final int stateVersion = ++_recentGamesStateVersion;
    _notifyListeners();
    return _queueRecentGamesSave(
      snapshot: _recentGameRecords,
      previous: previous,
      stateVersion: stateVersion,
    );
  }

  Future<bool> clearRecentlyViewed() {
    if (_switchingIdentityScope) return Future<bool>.value(false);
    final previous = List<RecentGameRecord>.from(_recentGameRecords);
    _recentGameRecords = <RecentGameRecord>[];
    final int stateVersion = ++_recentGamesStateVersion;
    _notifyListeners();
    return _queueRecentGamesSave(
      snapshot: _recentGameRecords,
      previous: previous,
      stateVersion: stateVersion,
    );
  }

  Future<bool> _queueRecentGamesSave({
    required List<RecentGameRecord> snapshot,
    required List<RecentGameRecord> previous,
    required int stateVersion,
  }) {
    final preferences = _preferencesService;
    final Future<void> write = _recentGamesMutationQueue.then<void>(
      (_) => preferences.saveRecentGames(snapshot),
    );
    final Future<bool> result = write.then<bool>(
      (_) => true,
      onError: (Object error, StackTrace stackTrace) {
        if (_recentGamesStateVersion == stateVersion) {
          _recentGameRecords = previous;
          _notifyListeners();
        }
        debugPrint('[recent-games] save failed: $error');
        return false;
      },
    );
    _recentGamesMutationQueue = result.then<void>((_) {});
    return result;
  }
}
