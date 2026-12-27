import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../core/localization/app_language.dart';
import '../../../core/models/app_activity.dart';
import '../../../core/theme/color_scheme_option.dart';
import '../../assistant/models/ai_answer_mode.dart';
import '../../assistant/models/ai_api_config.dart';
import '../../assistant/models/assistant_mode.dart';
import '../../games/models/daily_recommendation_record.dart';
import '../../games/models/favorite_game_record.dart';
import '../../games/models/game_vote_record.dart';
import '../../games/models/recent_game_record.dart';
import '../../games/models/search_history_record.dart';
import '../../identity/services/board_personal_store.dart';
import '../../library/models/desktop_library_resource.dart';
import '../../skins/models/skin_shop_models.dart';

class PreferencesService {
  PreferencesService({String? identityUserId, this.personalStore})
    : _stage = null,
      identityUserId = validateIdentityUserId(identityUserId);

  /// Immutable: outstanding writes always retain their original account.
  /// Null retains every legacy guest key. Existing data is never adopted.
  // Only a read projection stages baseline changes. Normal reads adopt immediately.
  PreferencesService._projection(
    this.identityUserId,
    this.personalStore,
    this._stage,
  );
  final void Function(void Function())? _stage;
  PreferencesService forProjection(void Function(void Function()) stage) =>
      personalStore == null
      ? this
      : PreferencesService._projection(identityUserId, personalStore, stage);

  final String? identityUserId;
  final BoardPersonalStore? personalStore;
  final Set<Future<void>> _pendingPersonalWrites = {};
  Future<void> _galleryWriteQueue = Future<void>.value();

  /// Includes writes owned by votes and the seasonal list, outside this service.
  Future<void> drainPersonalWrites() async {
    while (_pendingPersonalWrites.isNotEmpty) {
      await Future.wait(_pendingPersonalWrites.toList());
    }
  }

  Future<void> _trackPersonalWrite(Future<void> Function() action) {
    final write = action();
    _pendingPersonalWrites.add(write);
    // Observe cleanup errors without changing the caller's failure result.
    write.then<void>(
      (_) => _pendingPersonalWrites.remove(write),
      onError: (Object _, StackTrace _) => _pendingPersonalWrites.remove(write),
    );
    return write;
  }

  Future<void> _requirePersonalWrite(Future<bool> result) async {
    if (!await result) throw StateError('Personal preferences write failed');
  }

  PreferencesService forIdentityScope(
    String? userId, {
    BoardPersonalStore? store,
  }) => userId == identityUserId && identical(store, personalStore)
      ? this
      : PreferencesService(identityUserId: userId, personalStore: store);

  static String? validateIdentityUserId(String? userId) {
    if (userId != null && (userId.trim().isEmpty || userId.length > 4096)) {
      throw ArgumentError.value(
        userId,
        'userId',
        'Expected a stable identity ID',
      );
    }
    return userId;
  }

  /// Fixed alphabet and length; never interpolate an identity into a path.
  static String? identityStorageId(String? userId) {
    validateIdentityUserId(userId);
    return userId == null
        ? null
        : sha256.convert(utf8.encode(userId)).toString();
  }

  String _personalKey(String key) {
    final scope = identityStorageId(identityUserId);
    return scope == null ? key : 'personal_v1.$scope.$key';
  }

  static const _languageKey = 'app_language';
  static const _voiceReplyKey = 'voice_reply_enabled';
  static const _colorSchemeKey = 'color_scheme';
  static const _aiApiConfigKey = 'ai_api_config';
  static const _aiCustomPresetsKey = 'ai_custom_presets';
  static const _accountAiPreferencesKey = 'account_ai_preferences_v1';
  static const _gameAnswerModeKey = 'game_answer_mode';
  static const _globalAnswerModeKey = 'global_answer_mode';
  static const _globalUseCurrentGameKnowledgeKey =
      'global_use_current_game_knowledge';
  static const _checkForUpdatesKey = 'check_for_updates';
  static const _assistantModeKey = 'assistant_mode';
  static const _selectedConversationKey = 'selected_conversation_id';
  static const _activitiesKey = 'app_activities';
  static const _desktopLibraryResourcesKey = 'desktop_library_resources_v1';
  static const _favoriteGamesKey = 'favorite_games_v1';
  static const _recentSearchesKey = 'recent_searches_v1';
  static const _recentGamesKey = 'recent_games_v1';
  static const _dailyRecommendationsKey = 'daily_recommendations_v1';
  static const _nationalDayGamesKey = 'national_day_game_slugs_v1';
  static const _gameVoteCacheKey = 'national_day_votes_v1';
  static const _gameGallerySelectionsKey = 'game_gallery_selections_v1';
  static const _skinShopKey = 'skin_shop_v1';
  static const int recentSearchesLimit = 8;
  static const int recentGamesLimit = 20;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<Map<String, String>> loadGameGallerySelections() async {
    final raw = (await _prefs).getString(
      _personalKey(_gameGallerySelectionsKey),
    );
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String &&
              entry.value is String &&
              (entry.value as String).isNotEmpty)
            entry.key as String: entry.value as String,
      };
    } on FormatException {
      return {};
    }
  }

  Future<void> saveGameGallerySelection(String slug, String path) =>
      _trackPersonalWrite(() {
        final write = _galleryWriteQueue.catchError((Object _) {}).then((
          _,
        ) async {
          final selections = await loadGameGallerySelections();
          selections[slug] = path;
          final prefs = await _prefs;
          await _requirePersonalWrite(
            prefs.setString(
              _personalKey(_gameGallerySelectionsKey),
              jsonEncode(selections),
            ),
          );
        });
        _galleryWriteQueue = write;
        return write;
      });

  Future<String?> loadGameVoteCache() async {
    final raw = (await _prefs).getString(_personalKey(_gameVoteCacheKey));
    if (personalStore case final store?) {
      final old = raw == null ? null : GameVoteCache.decode(raw);
      return GameVoteCache(
        ballot: GameVoteBallot(
          deviceId:
              old?.ballot.deviceId ?? const Uuid().v4().replaceAll('-', ''),
          games: await store.loadVotes(GameVoteBallot.campaign, stage: _stage),
        ),
        remoteCounts: old?.remoteCounts ?? {},
        lastScope: old?.lastScope,
      ).encode();
    }
    return raw;
  }

  Future<String?> loadFavoriteRankingCache() async =>
      (await _prefs).getString(_personalKey('game_favorite_ranking_v1'));

  Future<void> saveFavoriteRankingCache(String value) async {
    await _trackPersonalWrite(() async {
      if (!await (await _prefs).setString(
        _personalKey('game_favorite_ranking_v1'),
        value,
      )) {
        throw StateError('Favorite ranking cache write failed');
      }
    });
  }

  Future<void> saveGameVoteCache(String value) async {
    await _trackPersonalWrite(() async {
      if (personalStore case final store?) {
        final cache = GameVoteCache.decode(value);
        await store.saveVotes(cache.ballot.namespace, cache.ballot.games);
      }
      if (!await (await _prefs).setString(
        _personalKey(_gameVoteCacheKey),
        value,
      )) {
        throw StateError('Game votes could not be saved');
      }
    });
  }

  Future<List<String>?> loadNationalDayGameSlugs() async =>
      (await _prefs).getStringList(_personalKey(_nationalDayGamesKey));

  Future<void> saveNationalDayGameSlugs(Iterable<String> slugs) async {
    await _trackPersonalWrite(() async {
      final saved = await (await _prefs).setStringList(
        _personalKey(_nationalDayGamesKey),
        slugs.toSet().toList(),
      );
      if (!saved) throw StateError('National Day list could not be saved');
    });
  }

  Future<AppLanguage> loadLanguage() async {
    final prefs = await _prefs;
    return AppLanguageX.fromCode(prefs.getString(_languageKey));
  }

  Future<void> saveLanguage(AppLanguage language) async {
    final prefs = await _prefs;
    if (!await prefs.setString(_languageKey, language.code)) {
      throw StateError('Application settings write failed');
    }
  }

  Future<bool> loadVoiceReplyEnabled() async {
    if (personalStore case final store?) {
      return (await store.preferences())['voice_reply_enabled'] as bool;
    }
    final prefs = await _prefs;
    return prefs.getBool(_personalKey(_voiceReplyKey)) ?? false;
  }

  Future<void> saveVoiceReplyEnabled(bool enabled) async {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.setPreference('voice_reply_enabled', enabled),
      );
    }
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setBool(_personalKey(_voiceReplyKey), enabled),
      );
    });
  }

  Future<ColorSchemeOption> loadColorScheme() async {
    final prefs = await _prefs;
    if (!prefs.containsKey(_colorSchemeKey)) {
      return defaultColorScheme;
    }
    return ColorSchemeOptionX.fromCode(prefs.getString(_colorSchemeKey));
  }

  Future<void> saveColorScheme(ColorSchemeOption scheme) async {
    final prefs = await _prefs;
    if (!await prefs.setString(_colorSchemeKey, scheme.code)) {
      throw StateError('Application settings write failed');
    }
  }

  Future<SkinShopState> loadSkinShopState() async {
    final prefs = await _prefs;
    final String? raw = prefs.getString(_personalKey(_skinShopKey));
    if (raw == null || raw.trim().isEmpty) {
      return SkinShopState.initial();
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SkinShopState.fromMap(decoded);
      }
    } catch (_) {
      // Ignore damaged local cache and fall back to initial state.
    }
    return SkinShopState.initial();
  }

  Future<void> saveSkinShopState(SkinShopState state) async {
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setString(_personalKey(_skinShopKey), jsonEncode(state.toMap())),
      );
    });
  }

  Future<AiApiConfig> loadAiApiConfig() async {
    final prefs = await _prefs;
    final String? stored = prefs.getString(_aiApiConfigKey);
    final AiApiConfig config = AiApiConfig.fromJson(stored);
    if (stored != null && stored.trim().isNotEmpty) {
      final String normalized = config.toJson();
      if (stored != normalized) {
        await prefs.setString(_aiApiConfigKey, normalized);
      }
    }
    return config;
  }

  Future<void> saveAiApiConfig(AiApiConfig config) async {
    final prefs = await _prefs;
    if (!await prefs.setString(_aiApiConfigKey, config.toJson())) {
      throw StateError('AI configuration write failed');
    }
  }

  Future<List<AiApiConfig>> loadAiCustomPresets() async {
    final prefs = await _prefs;
    return AiApiConfig.decodeList(prefs.getString(_aiCustomPresetsKey));
  }

  Future<void> saveAiCustomPresets(Iterable<AiApiConfig> configs) async {
    final prefs = await _prefs;
    await prefs.setString(_aiCustomPresetsKey, AiApiConfig.encodeList(configs));
  }

  Future<AccountAiPreferences> loadAccountAiPreferences() async {
    if (personalStore case final store?) {
      final row = await store.preferences();
      return (
        model: (row['account_ai_model'] as String?)?.trim() ?? '',
        reasoningEffort: AiReasoningEffortX.fromStored(
          row['account_ai_reasoning_effort'] as String?,
        ),
        responseSpeed: AiResponseSpeedX.fromStored(
          row['account_ai_response_speed'] as String?,
        ),
      );
    }
    if (identityUserId == null) return defaultAccountAiPreferences;
    final raw = (await _prefs).getString(
      _personalKey(_accountAiPreferencesKey),
    );
    if (raw == null || raw.trim().isEmpty) return defaultAccountAiPreferences;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return defaultAccountAiPreferences;
      final effortRaw = decoded['reasoningEffort'] as String?;
      return (
        model: (decoded['model'] as String?)?.trim() ?? '',
        reasoningEffort: effortRaw == null
            ? defaultAccountAiPreferences.reasoningEffort
            : AiReasoningEffortX.fromStored(effortRaw),
        responseSpeed: AiResponseSpeedX.fromStored(
          decoded['responseSpeed'] as String?,
        ),
      );
    } catch (_) {
      return defaultAccountAiPreferences;
    }
  }

  Future<void> saveAccountAiPreferences(
    AccountAiPreferences next, {
    bool includeModel = true,
  }) async {
    final normalizedModel = next.model.trim();
    if (personalStore case final store?) {
      final values = <String, Object>{
        if (includeModel) 'account_ai_model': normalizedModel,
        'account_ai_reasoning_effort': next.reasoningEffort.storageValue,
        'account_ai_response_speed': next.responseSpeed.storageValue,
      };
      return _trackPersonalWrite(() => store.setPreferences(values));
    }
    if (identityUserId == null) return;
    await _trackPersonalWrite(() async {
      final existing = includeModel ? null : await loadAccountAiPreferences();
      final payload = jsonEncode({
        'model': includeModel ? normalizedModel : existing!.model,
        'reasoningEffort': next.reasoningEffort.storageValue,
        'responseSpeed': next.responseSpeed.storageValue,
      });
      await _requirePersonalWrite(
        (await _prefs).setString(
          _personalKey(_accountAiPreferencesKey),
          payload,
        ),
      );
    });
  }

  Future<AiAnswerMode> loadGameAnswerMode() async {
    if (personalStore case final store?) {
      return AiAnswerModeX.fromCode(
        (await store.preferences())['game_answer_mode'] as String,
        fallback: AiAnswerMode.smartSupplement,
      );
    }
    final prefs = await _prefs;
    return AiAnswerModeX.fromCode(
      prefs.getString(_personalKey(_gameAnswerModeKey)),
      fallback: AiAnswerMode.smartSupplement,
    );
  }

  Future<void> saveGameAnswerMode(AiAnswerMode mode) async {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.setPreference('game_answer_mode', mode.code),
      );
    }
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      if (!await prefs.setString(_personalKey(_gameAnswerModeKey), mode.code)) {
        throw StateError('Game answer mode write failed');
      }
    });
  }

  Future<AiAnswerMode> loadGlobalAnswerMode() async {
    if (personalStore case final store?) {
      return AiAnswerModeX.fromCode(
        (await store.preferences())['global_answer_mode'] as String,
        fallback: AiAnswerMode.smartSupplement,
      );
    }
    final prefs = await _prefs;
    return AiAnswerModeX.fromCode(
      prefs.getString(_personalKey(_globalAnswerModeKey)),
      fallback: AiAnswerMode.smartSupplement,
    );
  }

  Future<void> saveGlobalAnswerMode(AiAnswerMode mode) async {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.setPreference('global_answer_mode', mode.code),
      );
    }
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      if (!await prefs.setString(
        _personalKey(_globalAnswerModeKey),
        mode.code,
      )) {
        throw StateError('Global answer mode write failed');
      }
    });
  }

  Future<void> saveGlobalAnswerSettings(AiAnswerMode mode, bool useContext) {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.setPreferences({
          'global_answer_mode': mode.code,
          'use_game_knowledge': useContext,
        }),
      );
    }
    return _trackPersonalWrite(() async {
      final prefs = await _prefs;
      Future<void> saveMode() => _requirePersonalWrite(
        prefs.setString(_personalKey(_globalAnswerModeKey), mode.code),
      );
      // Persist in the order that keeps the previously saved mode usable if
      // either of the two guest preference writes fails.
      if (!useContext) await saveMode();
      await _requirePersonalWrite(
        prefs.setBool(
          _personalKey(_globalUseCurrentGameKnowledgeKey),
          useContext,
        ),
      );
      if (useContext) await saveMode();
    });
  }

  Future<bool> loadGlobalUseCurrentGameKnowledge() async {
    if (personalStore case final store?) {
      return (await store.preferences())['use_game_knowledge'] as bool;
    }
    final prefs = await _prefs;
    return prefs.getBool(_personalKey(_globalUseCurrentGameKnowledgeKey)) ??
        false;
  }

  Future<void> saveGlobalUseCurrentGameKnowledge(bool enabled) async {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.setPreference('use_game_knowledge', enabled),
      );
    }
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setBool(_personalKey(_globalUseCurrentGameKnowledgeKey), enabled),
      );
    });
  }

  Future<bool> loadAutoDownloadOnWifi() async =>
      (await _prefs).getBool('device.update.wifi') ?? true;
  Future<void> saveAutoDownloadOnWifi(bool value) async {
    if (!await (await _prefs).setBool('device.update.wifi', value)) {
      throw StateError('Application settings write failed');
    }
  }

  Future<bool> loadCheckForUpdates() async {
    final prefs = await _prefs;
    return prefs.getBool(_checkForUpdatesKey) ?? true;
  }

  Future<void> saveCheckForUpdates(bool enabled) async {
    final prefs = await _prefs;
    if (!await prefs.setBool(_checkForUpdatesKey, enabled)) {
      throw StateError('Application settings write failed');
    }
  }

  Future<AssistantMode> loadAssistantMode() async {
    if (personalStore case final store?) {
      return AssistantModeX.fromCode(
        (await store.preferences())['assistant_mode'] as String,
      );
    }
    final prefs = await _prefs;
    return AssistantModeX.fromCode(
      prefs.getString(_personalKey(_assistantModeKey)),
    );
  }

  Future<void> saveAssistantMode(AssistantMode mode) async {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.setPreference('assistant_mode', mode.code),
      );
    }
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setString(_personalKey(_assistantModeKey), mode.code),
      );
    });
  }

  Future<String?> loadSelectedConversationId() async {
    final prefs = await _prefs;
    final String? value = prefs
        .getString(_personalKey(_selectedConversationKey))
        ?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> saveSelectedConversationId(String conversationId) async {
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setString(_personalKey(_selectedConversationKey), conversationId),
      );
    });
  }

  Future<void> clearSelectedConversationId() async {
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.remove(_personalKey(_selectedConversationKey)),
      );
    });
  }

  Future<List<AppActivity>> loadActivities() async {
    final prefs = await _prefs;
    final String? stored = prefs.getString(_personalKey(_activitiesKey));
    if (stored == null || stored.trim().isEmpty) {
      return const <AppActivity>[];
    }

    try {
      final Object? decoded = jsonDecode(stored);
      if (decoded is! List<Object?>) {
        return const <AppActivity>[];
      }
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(AppActivity.fromMap)
          .toList(growable: false);
    } catch (_) {
      return const <AppActivity>[];
    }
  }

  Future<void> saveActivities(Iterable<AppActivity> activities) async {
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setString(
          _personalKey(_activitiesKey),
          jsonEncode(
            activities.map((AppActivity activity) => activity.toMap()).toList(),
          ),
        ),
      );
    });
  }

  /// Loads the lightweight desktop library index. Document bytes are never
  /// stored here; they remain in the asset cache and are fetched on demand.
  Future<List<DesktopLibraryResource>> loadDesktopLibraryResources() async {
    final prefs = await _prefs;
    final String? stored = prefs.getString(_desktopLibraryResourcesKey);
    if (stored == null || stored.trim().isEmpty) {
      return const <DesktopLibraryResource>[];
    }

    try {
      final Object? decoded = jsonDecode(stored);
      final List<Object?> entries;
      if (decoded is List<Object?>) {
        entries = decoded;
      } else if (decoded is Map<String, dynamic> &&
          decoded['resources'] is List<Object?>) {
        entries = decoded['resources'] as List<Object?>;
      } else {
        return const <DesktopLibraryResource>[];
      }
      return entries
          .whereType<Map<String, dynamic>>()
          .map(DesktopLibraryResource.fromMap)
          .whereType<DesktopLibraryResource>()
          .toList(growable: false);
    } catch (_) {
      return const <DesktopLibraryResource>[];
    }
  }

  Future<void> saveDesktopLibraryResources(
    Iterable<DesktopLibraryResource> resources,
  ) async {
    final prefs = await _prefs;
    await prefs.setString(
      _desktopLibraryResourcesKey,
      jsonEncode(<String, dynamic>{
        'schemaVersion': 1,
        'resources': resources
            .map((DesktopLibraryResource resource) => resource.toMap())
            .toList(growable: false),
      }),
    );
  }

  Future<List<FavoriteGameRecord>> loadFavoriteGames() async {
    if (personalStore case final store?) {
      return [
        for (final r in await store.loadCollection('favorites', stage: _stage))
          FavoriteGameRecord(
            gameSlug: r['game_slug'] as String,
            createdAt: DateTime.parse(r['created_at'] as String),
          ),
      ];
    }
    final prefs = await _prefs;
    final String? stored = prefs.getString(_personalKey(_favoriteGamesKey));
    if (stored == null || stored.trim().isEmpty) {
      return const <FavoriteGameRecord>[];
    }

    try {
      final Object? decoded = jsonDecode(stored);
      final Object? rawRecords = decoded is Map<String, dynamic>
          ? decoded['records']
          : decoded;
      if (rawRecords is! List<Object?>) {
        throw const FormatException('Invalid favorites data');
      }
      final records = <FavoriteGameRecord>[];
      for (final raw in rawRecords) {
        final record = raw is Map<String, dynamic>
            ? FavoriteGameRecord.tryFromMap(raw)
            : null;
        if (record == null) {
          throw const FormatException('Invalid favorites data');
        }
        records.add(record);
      }
      return records;
    } catch (_) {
      // A damaged source must not be uploaded as an empty favorites snapshot.
      throw const FormatException('Invalid favorites data');
    }
  }

  Future<void> saveFavoriteGames(Iterable<FavoriteGameRecord> records) async {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.saveCollection('favorites', [
          for (final r in records)
            {
              'id': r.gameSlug,
              'game_slug': r.gameSlug,
              'created_at': r.createdAt.toUtc().toIso8601String(),
            },
        ]),
      );
    }
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      final saved = await prefs.setString(
        _personalKey(_favoriteGamesKey),
        jsonEncode(<String, dynamic>{
          'schemaVersion': 1,
          'records': records
              .map((FavoriteGameRecord record) => record.toMap())
              .toList(growable: false),
        }),
      );
      if (!saved) throw StateError('Favorites could not be saved');
    });
  }

  Future<List<SearchHistoryRecord>> loadSearchHistory() async {
    final prefs = await _prefs;
    final Object? stored = prefs.get(_personalKey(_recentSearchesKey));
    if (stored is List) {
      final DateTime migratedAt = DateTime.now().toUtc();
      return _normalizeSearchHistory(
        stored.whereType<String>().map(
          (query) => SearchHistoryRecord(query: query, searchedAt: migratedAt),
        ),
      );
    }
    if (stored is! String || stored.trim().isEmpty) {
      return const <SearchHistoryRecord>[];
    }

    try {
      final Object? decoded = jsonDecode(stored);
      final Object? rawRecords = decoded is Map<String, dynamic>
          ? decoded['records']
          : decoded;
      if (rawRecords is! List) {
        return const <SearchHistoryRecord>[];
      }
      return _normalizeSearchHistory(
        rawRecords
            .whereType<Map<String, dynamic>>()
            .map(SearchHistoryRecord.tryFromMap)
            .whereType<SearchHistoryRecord>(),
      );
    } catch (_) {
      return const <SearchHistoryRecord>[];
    }
  }

  Future<void> saveSearchHistory(Iterable<SearchHistoryRecord> records) async {
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setString(
          _personalKey(_recentSearchesKey),
          jsonEncode(<String, dynamic>{
            'schemaVersion': 1,
            'records': _normalizeSearchHistory(
              records,
            ).map((record) => record.toMap()).toList(growable: false),
          }),
        ),
      );
    });
  }

  Future<List<String>> loadRecentSearches() async {
    final records = await loadSearchHistory();
    return records.map((record) => record.query).toList(growable: false);
  }

  Future<void> saveRecentSearches(Iterable<String> queries) async {
    final DateTime searchedAt = DateTime.now().toUtc();
    await saveSearchHistory(
      queries.map(
        (query) => SearchHistoryRecord(query: query, searchedAt: searchedAt),
      ),
    );
  }

  Future<List<RecentGameRecord>> loadRecentGames() async {
    if (personalStore case final store?) {
      return _normalizeRecentGames([
        for (final r in await store.loadCollection(
          'recent_games',
          stage: _stage,
        ))
          RecentGameRecord(
            gameSlug: r['game_slug'] as String,
            viewedAt: DateTime.parse(r['visited_at'] as String),
          ),
      ]);
    }
    final prefs = await _prefs;
    final String? stored = prefs.getString(_personalKey(_recentGamesKey));
    if (stored == null || stored.trim().isEmpty) {
      return const <RecentGameRecord>[];
    }

    try {
      final Object? decoded = jsonDecode(stored);
      final Object? rawRecords = decoded is Map<String, dynamic>
          ? decoded['records']
          : decoded;
      if (rawRecords is! List) return const <RecentGameRecord>[];
      return _normalizeRecentGames(
        rawRecords
            .whereType<Map<String, dynamic>>()
            .map(RecentGameRecord.tryFromMap)
            .whereType<RecentGameRecord>(),
      );
    } catch (_) {
      return const <RecentGameRecord>[];
    }
  }

  Future<void> saveRecentGames(Iterable<RecentGameRecord> records) async {
    if (personalStore case final store?) {
      return _trackPersonalWrite(
        () => store.saveCollection('recent_games', [
          for (final r in _normalizeRecentGames(records))
            {
              'id': r.gameSlug,
              'game_slug': r.gameSlug,
              'visited_at': r.viewedAt.toUtc().toIso8601String(),
            },
        ]),
      );
    }
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setString(
          _personalKey(_recentGamesKey),
          jsonEncode(<String, dynamic>{
            'schemaVersion': 1,
            'records': _normalizeRecentGames(
              records,
            ).map((record) => record.toMap()).toList(growable: false),
          }),
        ),
      );
    });
  }

  Future<List<DailyRecommendationRecord>> loadDailyRecommendations() async {
    final prefs = await _prefs;
    final stored = prefs.getString(_personalKey(_dailyRecommendationsKey));
    if (stored == null || stored.isEmpty) {
      return const <DailyRecommendationRecord>[];
    }
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! List) return const <DailyRecommendationRecord>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(DailyRecommendationRecord.tryFromMap)
          .whereType<DailyRecommendationRecord>()
          .take(30)
          .toList(growable: false);
    } catch (_) {
      return const <DailyRecommendationRecord>[];
    }
  }

  Future<void> saveDailyRecommendations(
    List<DailyRecommendationRecord> records,
  ) async {
    await _trackPersonalWrite(() async {
      final prefs = await _prefs;
      await _requirePersonalWrite(
        prefs.setString(
          _personalKey(_dailyRecommendationsKey),
          jsonEncode(records.map((record) => record.toMap()).toList()),
        ),
      );
    });
  }

  static List<SearchHistoryRecord> _normalizeSearchHistory(
    Iterable<SearchHistoryRecord> records,
  ) {
    final seen = <String>{};
    final result = <SearchHistoryRecord>[];
    for (final record in records) {
      final query = record.query.trim();
      final normalized = query.toLowerCase();
      if (query.isEmpty || !seen.add(normalized)) continue;
      result.add(
        SearchHistoryRecord(
          query: query,
          searchedAt: record.searchedAt.toUtc(),
        ),
      );
      if (result.length >= recentSearchesLimit) break;
    }
    return result;
  }

  static List<RecentGameRecord> _normalizeRecentGames(
    Iterable<RecentGameRecord> records,
  ) {
    final seen = <String>{};
    final result = <RecentGameRecord>[];
    // PowerSync rows are unordered. Rank before deduplication and truncation.
    final ordered = records.indexed.toList()
      ..sort((a, b) {
        final time = b.$2.viewedAt.compareTo(a.$2.viewedAt);
        return time != 0 ? time : a.$1.compareTo(b.$1);
      });
    for (final (_, record) in ordered) {
      final slug = record.gameSlug.trim();
      if (slug.isEmpty || !seen.add(slug.toLowerCase())) continue;
      result.add(
        RecentGameRecord(gameSlug: slug, viewedAt: record.viewedAt.toUtc()),
      );
      if (result.length >= recentGamesLimit) break;
    }
    return result;
  }
}
