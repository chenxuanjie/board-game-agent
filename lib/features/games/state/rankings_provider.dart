import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../settings/services/preferences_service.dart';
import '../models/game_info.dart';
import '../models/game_ranking_entry.dart';
import '../models/game_vote_record.dart';
import '../services/game_vote_service.dart';
import '../services/remote_game_vote_store.dart';
import '../services/national_day_list_controller.dart';
import '../services/game_favorite_ranker.dart';
import '../../settings/state/app_settings_provider.dart';
import 'catalog_snapshot_provider.dart';
import 'favorites_provider.dart';

typedef RankingHooks = ({
  GameVoteService? guestVotes,
  RemoteGameVoteStore? Function()? remote,
  String? Function()? remoteScope,
  bool Function() catalogFailed,
  Future<void> Function() retryCatalog,
  VoidCallback changed,
});
final rankingHooksProvider = Provider<RankingHooks?>((ref) => null);
final rankingsProvider = Provider((ref) {
  final scope = ref.watch(activeAccountScopeProvider);
  final service = Rankings(
    ref,
    scope,
    ref.read(rankingHooksProvider),
    ref.read(favoritesProvider.notifier),
  );
  ref.onDispose(
    ref.read(workspaceLifecycleProvider.notifier).registerParticipant(service),
  );
  ref.onDispose(service.dispose);
  return service;
});
final favoriteRankingsProvider = Provider(
  (ref) => ref.watch(rankingsProvider).favoriteStatistics,
);
final gameVotesProvider = Provider(
  (ref) => ref.watch(rankingsProvider).gameVotes,
);
final nationalDayListProvider = Provider(
  (ref) => ref.watch(rankingsProvider).nationalDayList,
);

/// The three ranking services share one immutable database and one barrier.
final class Rankings implements ScopedWorkParticipant {
  Rankings(this.ref, this.scope, this.hooks, this.favorites) {
    final guest = hooks?.guestVotes;
    _gameVotes = scope.epoch == 0 && !scope.isSignedIn && guest != null
        ? guest
        : GameVoteService(
            preferences: scope.preferences,
            remoteProvider: scope.isSignedIn ? null : guest?.remoteProvider,
            scopeProvider: scope.isSignedIn ? null : guest?.scopeProvider,
          );
    favorites.onCommitted = () => favoriteStatistics.externalSelectionChanged();
  }
  final Ref ref;
  final ActiveAccountScope scope;
  final RankingHooks? hooks;
  final Favorites favorites;
  late final GameVoteService _gameVotes;
  bool get _personalMutationsBlocked =>
      !ref.mounted ||
      !ref.read(workspaceLifecycleProvider.notifier).canMutate(scope.epoch);
  bool get _switchingIdentityScope =>
      !ref.mounted || ref.read(workspaceIdentityUnavailableProvider);
  bool get _requirePersonalAccount => favorites.requireAccount;
  bool get _favoriteRecordsLoaded => favorites.loaded;
  Set<String> get _committedFavoriteSlugs => favorites.committed;
  String? get identityUserId => scope.scopeKey;
  PreferencesService get _preferencesService => scope.preferences;
  RemoteGameVoteStore? Function()? get _favoriteRemoteProvider => hooks?.remote;
  String? Function()? get _favoriteScopeProvider => hooks?.remoteScope;
  void _notifyListeners() => hooks?.changed();
  List<GameInfo> get games => ref.read(catalogSnapshotProvider);
  bool get hasGames => games.isNotEmpty;
  void dispose() {
    _gameVotes.dispose();
    _favoriteStatistics?.dispose();
    _nationalDayList?.dispose();
  }

  @override
  String get participantId => 'rankings';
  @override
  bool get isIdle =>
      !_gameVotes.saving &&
      !(_nationalDayList?.saving ?? false) &&
      !(_favoriteStatistics?.saving ?? false);
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() async {}
  @override
  Future<void> drainLocalWrites() async {
    await scope.preferences.drainPersonalWrites();
    if (!isIdle) throw StateError('排行正在保存，请稍后重试');
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final staged = <VoidCallback>[];
    final commit = await _gameVotes.readForReload(
      scope.preferences.forProjection(staged.add),
    );
    return () {
      for (final publish in staged) {
        publish();
      }
      commit();
    };
  }

  GameVoteService get gameVotes => _gameVotes
    ..localSelectionVisibility = (() =>
        !_requirePersonalAccount || identityUserId != null)
    ..canMutate = (() =>
        !_personalMutationsBlocked &&
        (!_requirePersonalAccount || identityUserId != null))
    ..cachedCountVisibility = (() =>
        identityUserId != null ||
        _gameVotes.remoteProvider != null ||
        _accountReactionProvider != null)
    ..accountScopeProvider = (() =>
        _accountReactionScope ??
        (identityUserId == null ? null : 'account-public-v1.$identityUserId'))
    ..onSaved = _notifyListeners;
  bool get anonymousReactionPublishingEnabled =>
      identityUserId == null && !_switchingIdentityScope;
  String? get identityReactionSyncNotice =>
      identityUserId == null ? null : '个人收藏通过账号云同步保存；公共排行与投票统计单独计算。';
  GameVoteService? _favoriteStatistics;
  RemoteGameVoteStore Function(String)? _accountReactionProvider;
  String? _accountReactionScope;

  String? Function()? _accountReactionError;
  String? Function()? _accountPublicationError;
  Future<void> Function()? _recoverPublicReactions;
  void configureAccountReactions({
    RemoteGameVoteStore Function(String)? provider,
    String? scope,
    String? Function()? error,
    String? Function()? publicationError,
    Future<void> Function()? recoverRealtime,
    bool? requireAccount,
  }) {
    if (requireAccount != null) favorites.requireAccount = requireAccount;
    _accountReactionProvider = provider;
    _accountReactionScope = scope;
    _accountReactionError = error;
    _accountPublicationError = publicationError;
    _recoverPublicReactions = recoverRealtime;
    _gameVotes.configureRemote(
      provider == null ? null : () => provider(GameVoteBallot.campaign),
      () => _accountReactionScope,
    );
    _gameVotes.accountSyncError = error;
    _gameVotes.accountPublicationError = publicationError;
    _favoriteStatistics?.accountSyncError = error;
    _favoriteStatistics?.accountPublicationError = publicationError;
  }

  GameVoteService get favoriteStatistics => _favoriteStatistics ??=
      GameVoteService(
          preferences: _preferencesService,
          namespace: GameVoteBallot.favoritesNamespace,
          remoteProvider: () =>
              _accountReactionProvider?.call(
                GameVoteBallot.favoritesNamespace,
              ) ??
              (anonymousReactionPublishingEnabled
                  ? _favoriteRemoteProvider?.call()
                  : null),
          scopeProvider: () =>
              _accountReactionScope ??
              (identityUserId == null
                  ? null
                  : 'account-public-v1.$identityUserId') ??
              (anonymousReactionPublishingEnabled
                  ? _favoriteScopeProvider?.call()
                  : null),
          externalGames: () => _requirePersonalAccount && identityUserId == null
              ? const <String>[]
              : _favoriteRecordsLoaded
              ? _committedFavoriteSlugs
              : null,
          cacheLoader: _preferencesService.loadFavoriteRankingCache,
          cacheSaver: _preferencesService.saveFavoriteRankingCache,
        )
        ..accountSyncError = _accountReactionError
        ..accountPublicationError = _accountPublicationError
        ..cachedCountVisibility = (() =>
            identityUserId != null ||
            _favoriteRemoteProvider != null ||
            _accountReactionProvider != null);
  NationalDayListController? _nationalDayList;
  NationalDayListController get nationalDayList => _nationalDayList ??=
      NationalDayListController(
          preferences: _preferencesService,
          defaultSlugs: () =>
              defaultNationalDayGames.map((game) => game.slug).toList(),
        )
        ..canMutate = (() => !_personalMutationsBlocked)
        ..onSaved = _notifyListeners;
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
      '${ref.read(appCopyProvider).localized('国庆聚会 · 桌游清单', 'National Day · Games to play')}\n'
      '${nationalDayGames.map((game) => '• ${game.title}｜${game.playerCount}｜${game.playTime}').join('\n')}';

  List<GameRankingEntry> get favoriteRankings =>
      GameFavoriteRanker.rank(games, favoriteStatistics.count);

  Future<void> refreshFavoriteRankings() async {
    if (_switchingIdentityScope ||
        !await ref
            .read(workspaceLifecycleProvider.notifier)
            .awaitMutationsAllowed(scope.epoch) ||
        _personalMutationsBlocked) {
      throw StateError('账号不可用');
    }
    if (!favorites.loaded && !await favorites.ensureLoaded()) return;
    if (_switchingIdentityScope) throw StateError('账号已切换');
    await favoriteStatistics.sync(fresh: true);
  }

  bool get favoriteRankingSourceReady => _favoriteRecordsLoaded;

  bool get favoriteRankingHasData =>
      hasGames &&
      (favoriteStatistics.hasCachedRemoteCounts ||
          (favoriteStatistics.ready &&
              favoriteStatistics.status == GameVoteSyncStatus.localOnly &&
              _accountReactionProvider == null &&
              _favoriteRemoteProvider == null));

  String? get favoriteRankingRealtimeError => _accountReactionError?.call();

  /// A page retry repairs missing catalog data, a failed aggregate read and
  /// the public subscription without making the user choose separate lanes.
  Future<void> refreshFavoriteRankingPage() async {
    if (!hasGames || hooks?.catalogFailed() == true) {
      await hooks?.retryCatalog();
    }
    if (_switchingIdentityScope) return;
    await refreshFavoriteRankings();
    if (_switchingIdentityScope) return;
    if (favoriteStatistics.publicationStatus ==
        GameVotePublicationStatus.failed) {
      await favoriteStatistics.publish();
    }
    if (_switchingIdentityScope) return;
    if (favoriteRankingRealtimeError != null) {
      await _recoverPublicReactions?.call();
    }
  }
}
