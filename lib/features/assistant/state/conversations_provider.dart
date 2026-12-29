import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/models/app_activity.dart';
import '../../games/models/game_info.dart';
import '../../library/state/library_source_provider.dart';
import '../../settings/services/preferences_service.dart';
import '../models/ai_answer_mode.dart';
import '../models/ai_conversation.dart';
import '../models/ai_run.dart';
import '../models/chat_message.dart';
import '../services/ai_service.dart';
import '../services/board_history_storage.dart';
import '../services/citation_text_sanitizer.dart';
import '../services/conversation_store.dart';

import 'ai_run_provider.dart';
import 'assistant_domain.dart';
import 'voice_provider.dart';

final conversationListProvider = Provider<Conversations>((ref) {
  final controller = Conversations(
    ref,
    ref.watch(activeAccountScopeProvider),
    ref.watch(assistantServicesProvider),
  );
  ref.onDispose(
    ref
        .read(workspaceLifecycleProvider.notifier)
        .registerParticipant(controller),
  );
  return controller;
});

class Conversations extends AssistantDomain {
  Conversations(super.ref, super.scope, super.services);
  @override
  String get participantId => 'conversationList';

  AiRunController get runs => ref.read(aiRunControllerProvider);
  VoiceController get voice => ref.read(voiceControllerProvider);
  Map<String, AiConversation> get records =>
      UnmodifiableMapView(_conversations);
  Iterable<AiConversation> get storedConversations => _conversations.values;
  @override
  bool get isIdle =>
      !closed &&
      !_conversationDirty &&
      _conversationWriteOperations == 0 &&
      !_selectedConversationDirty;
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() async {
    services.generation++;
    await services.abortStartup();
  }

  @override
  Future<void> drainLocalWrites() async {
    if (preparingUpdate) await commitConversationState();
    await Future.wait([
      _conversationSaveQueue,
      _selectedConversationSaveQueue,
      scopePreferences.drainPersonalWrites(),
    ]);
    if (switching || preparingUpdate || services.closing) {
      await commitConversationState();
      await scopePreferences.drainPersonalWrites();
    }
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final reloadConversations = hint.reloadConversations;
    const timeout = Duration(seconds: 8);
    final staged = <VoidCallback>[];
    final preferences = scope.preferences.forProjection(staged.add);
    final historyStorage = _historyStorage;
    final gameAnswerMode = await preferences.loadGameAnswerMode().timeout(
      timeout,
    );
    final globalAnswerMode = await preferences.loadGlobalAnswerMode().timeout(
      timeout,
    );
    final useCurrentGame = await preferences
        .loadGlobalUseCurrentGameKnowledge()
        .timeout(timeout);
    final selection = await preferences.loadSelectedConversationId().timeout(
      timeout,
    );
    final history = reloadConversations
        ? await historyStorage.readProjection(stage: staged.add)
        : null;
    return () {
      if (closed || ref.read(activeAccountScopeProvider) != scope) {
        return;
      }
      for (final publish in staged) {
        publish();
      }
      _gameAnswerMode = gameAnswerMode;
      _globalAnswerMode = globalAnswerMode;
      _globalUseCurrentGameKnowledge = useCurrentGame;
      final removedLegacyGreetings =
          history != null && _applyConversationProjection(history);
      if (reloadConversations) _refreshConversationMetadata();
      _selectedConversationId = _resolveSelectedConversationId(
        selection ?? history?.selection ?? _selectedConversationId,
        syncSelectedGame: !reloading,
      );

      if (removedLegacyGreetings) queueConversationSave();
      publish();
    };
  }

  Future<void> restorePreferences() async {
    _gameAnswerMode = await scopePreferences.loadGameAnswerMode();
    _globalAnswerMode = await scopePreferences.loadGlobalAnswerMode();
    _globalUseCurrentGameKnowledge = await scopePreferences
        .loadGlobalUseCurrentGameKnowledge();
    _selectedConversationId = await scopePreferences
        .loadSelectedConversationId();
  }

  Future<void> restore() async {
    await _restoreConversations();
    _refreshConversationMetadata();
    activityLog.migrateTargets(resolveActivityTarget);
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
    );
    publish();
    await _persistSelectedConversationId();
  }

  // A catalog request may outlive the account that started it.
  Future<void> Function() onCatalogReloaded() {
    final epoch = identityEpoch;
    return () async {
      if (epoch == identityEpoch && !mutationsBlocked) await refreshMetadata();
    };
  }

  Future<void> refreshMetadata() async {
    _refreshConversationMetadata();
    _selectedConversationId = _resolveSelectedConversationId(
      _selectedConversationId,
      syncSelectedGame: false,
    );
    await _persistSelectedConversationId();
    publish();
  }

  ConversationStore get conversationStore => _historyStorage.store;
  AiAnswerMode _gameAnswerMode = AiAnswerMode.smartSupplement;
  AiAnswerMode _globalAnswerMode = AiAnswerMode.smartSupplement;
  bool _globalUseCurrentGameKnowledge = false;
  Future<void> _conversationSaveQueue = Future<void>.value();
  bool _conversationSaveScheduled = false;
  int _conversationWriteOperations = 0;
  int _selectionWriteVersion = 0;
  bool _saveAllConversations = false;
  final Set<String> _pendingConversationIds = {};
  late final _historyStorage = BoardHistoryStorage(scope.conversationStore);
  bool _conversationDirty = false;
  bool _conversationSaveFailed = false;
  Future<void>? _conversationCommitFuture;
  String? get conversationSaveError =>
      _conversationSaveFailed ? copy.aiConversationNotSaved : null;
  bool get hasUnsavedConversations => _conversationDirty;

  Future<void> _selectedConversationSaveQueue = Future<void>.value();
  bool _selectedConversationDirty = false;
  final Map<String, AiConversation> _conversations = <String, AiConversation>{};
  String? _selectedConversationId;
  AiAnswerMode get gameAnswerMode => _gameAnswerMode;
  AiAnswerMode get globalAnswerMode => _globalAnswerMode;
  bool get globalUseCurrentGameKnowledge =>
      (_globalUseCurrentGameKnowledge ||
          _globalAnswerMode != AiAnswerMode.smartSupplement) &&
      assistantKnowledgeAvailable;
  List<AiConversation> get conversations => _visibleConversations;
  UnmodifiableListView<ChatMessage> get messages =>
      UnmodifiableListView<ChatMessage>(_messagesForCurrentContext());
  UnmodifiableListView<ChatMessage> messagesForContext({
    required bool useGlobalMode,
  }) => UnmodifiableListView<ChatMessage>(
    editableMessages(useGlobalMode: useGlobalMode),
  );

  /// Returns the number of messages stored for a game's conversation.
  ///
  /// The desktop assistant uses this to render a lightweight session list
  /// without exposing the mutable conversation map to the UI layer.
  int messageCountForGame(String gameId) {
    return _conversations[_conversationKeyForGameId(gameId)]?.messageCount ?? 0;
  }

  bool get assistantKnowledgeAvailable =>
      hasGames && !catalog.gameCatalogFailed;

  AiAnswerMode chatAnswerMode({required bool useGlobalMode}) =>
      useGlobalMode && !assistantKnowledgeAvailable
      ? AiAnswerMode.smartSupplement
      : useGlobalMode
      ? _globalAnswerMode
      : _gameAnswerMode;

  bool allowSmartSupplement({required bool useGlobalMode}) =>
      chatAnswerMode(useGlobalMode: useGlobalMode) ==
      AiAnswerMode.smartSupplement;

  bool hasRuleContext({required bool useGlobalMode}) =>
      assistantKnowledgeAvailable &&
      (!useGlobalMode || globalUseCurrentGameKnowledge);

  /// Resolves legacy AI notifications that were persisted before activities
  /// carried a conversation target. New notifications already contain these
  /// fields; migration keeps the existing notification center useful after an
  /// app update without guessing targets for unrelated activity kinds.
  AppActivity resolveActivityTarget(AppActivity activity) {
    if (!_isAiActivity(activity) ||
        (activity.conversationId?.trim().isNotEmpty ?? false)) {
      return activity;
    }
    final String? conversationId = _inferActivityConversationId(activity);
    if (conversationId == null) return activity;
    return activity.copyWith(
      conversationId: conversationId,
      messageId: _inferActivityMessageId(conversationId, activity.createdAt),
    );
  }

  bool _isAiActivity(AppActivity activity) {
    return activity.kind == AppActivityKind.aiCompleted ||
        activity.kind == AppActivityKind.aiFailed;
  }

  String providerConversationId(String localId) {
    final scope = PreferencesService.identityStorageId(identityUserId);
    // ResponsesRulesWorkflow._scopeKey honors custom IDs only with this prefix;
    // it scopes session/context/compaction/telemetry identifiers together.
    final version = _conversations[localId]?.agentThreadVersion;
    final id = version == null ? localId : '$localId:$version';
    return scope == null ? id : 'conversation:personal_v1:$scope:$id';
  }

  /// Commit deletion through the same snapshot queue as streaming/new topics.
  /// A failed write keeps the record and selection available for retry.
  Future<void> deleteConversation(String conversationId) async {
    if (closed || (mutationsBlocked && !await awaitMutation())) {
      throw StateError('Account transition in progress');
    }
    final id = conversationId.trim();
    _conversationWriteOperations++;
    final write = _conversationSaveQueue.then((_) async {
      final deleted = _conversations[id];
      if (deleted == null) return;
      if (_selectedConversationId == id) voice.stopConversationVoice();
      runs.invalidateGenerationForKey(id);
      if (services.ai is AiConversationContextReset) {
        final game =
            games.where((game) => game.id == deleted.gameId).firstOrNull ??
            selectedGame;
        await (services.ai as AiConversationContextReset)
            .resetConversationContext(
              conversationId: providerConversationId(id),
              game: game,
              useGlobalMode: deleted.isGlobal,
            );
      }
      final remaining = conversations
          .where((conversation) => conversation.id != id)
          .toList();
      AiConversation? replacement;
      if (remaining.isEmpty) {
        replacement = _conversations.values
            .where(
              (item) =>
                  item.id != id &&
                  item.isDraft &&
                  item.scope == deleted.scope &&
                  item.gameId == deleted.gameId,
            )
            .firstOrNull;
      }
      if (remaining.isEmpty && replacement == null) {
        final now = DateTime.now();
        final freshId = 'conversation:${const Uuid().v4()}';
        replacement = AiConversation(
          id: freshId,
          title: copy.newConversation,
          scope: deleted.scope,
          gameId: deleted.gameId,
          createdAt: now,
          updatedAt: now,
        );
      }
      final nextId = _selectedConversationId == id
          ? (remaining.firstOrNull?.id ?? replacement?.id)
          : _selectedConversationId;
      await _persistConversations(
        throwOnError: true,
        excludingConversationId: id,
        replacement: replacement,
        selectionAfterDelete: nextId,
      );
      _conversations.remove(id);
      if (replacement != null) _conversations[replacement.id] = replacement;
      activityLog.pruneStale(activeConversationIds: _conversations.keys.toSet());
      runs.remove(id);
      if (_selectedConversationId == id) {
        _selectedConversationId = nextId;
        final next = _conversations[nextId];
        if (next?.gameId != null) selectedGameId = next!.gameId!;
        _selectedConversationSaveQueue = _selectedConversationSaveQueue
            .then((_) => _persistSelectedConversationId())
            .catchError(
              (Object error) => debugPrint(
                '[chat] selection save failed after delete: $error',
              ),
            );
      }
      publish();
    });
    _conversationSaveQueue = write
        .catchError((Object _) {})
        .whenComplete(_finishConversationWrite);
    await write;
  }

  Future<bool> renameConversation(
    String conversationId,
    String newTitle,
  ) async {
    if (closed || (mutationsBlocked && !await awaitMutation())) return false;
    final AiConversation? conversation = _conversations[conversationId.trim()];
    if (conversation == null || conversation.isDraft) return false;
    final String cleaned = String.fromCharCodes(
      newTitle.replaceAll(RegExp(r'\s+'), ' ').trim().runes.take(64),
    );
    if (cleaned.isEmpty) return false;
    if (conversation.title == cleaned && conversation.customTitle) return true;
    conversation.title = cleaned;
    conversation.customTitle = true;
    queueConversationSave(conversationId: conversation.id);
    publish();
    return true;
  }

  Future<bool> togglePinConversation(String conversationId) async {
    if (closed || (mutationsBlocked && !await awaitMutation())) return false;
    final AiConversation? conversation = _conversations[conversationId.trim()];
    if (conversation == null || conversation.isDraft) return false;
    conversation.pinned = !conversation.pinned;
    queueConversationSave(conversationId: conversation.id);
    publish();
    return true;
  }

  Future<void> clearAllConversations() async {
    final List<String> ids = conversations
        .map((AiConversation item) => item.id)
        .toList(growable: false);
    for (final String id in ids) {
      if (closed || mutationsBlocked) break;
      await deleteConversation(id);
    }
  }

  /// Opens one unsent workspace per assistant context. Only a submitted user
  /// message turns it into a durable topic.
  Future<String> createConversation({required bool useGlobalMode}) async {
    if (closed || (mutationsBlocked && !await awaitMutation())) {
      throw StateError('Account transition in progress');
    }
    final gameId = useGlobalMode ? null : assistantGame.id;
    if (!useGlobalMode && !hasGames) throw StateError('No game selected');
    final pending = _conversations.values
        .where(
          (item) =>
              item.isDraft &&
              item.isGlobal == useGlobalMode &&
              item.gameId == gameId,
        )
        .firstOrNull;
    if (pending != null) {
      selectConversation(pending.id);
      return pending.id;
    }
    final now = DateTime.now();
    final id = 'conversation:${const Uuid().v4()}';
    _conversations[id] = AiConversation(
      id: id,
      title: copy.newConversation,
      scope: useGlobalMode
          ? AiConversationScope.global
          : AiConversationScope.game,
      gameId: gameId,
      createdAt: now,
      updatedAt: now,
    );
    selectConversation(id);
    return id;
  }

  /// Returning to the workspace is not an explicit conversation switch.
  void ensureAssistantSession() {
    if (closed || mutationsBlocked) return;
    final current = _conversations[_selectedConversationId];
    if (current != null && _isConversationAvailable(current)) return;
    openGlobalAssistant();
  }

  /// Opens the game-scoped assistant, using an unsent workspace when needed.
  bool openGameAssistant(String gameId) {
    if (mutationsBlocked) return false;
    final GameInfo? game = games
        .where((GameInfo item) => item.id == gameId)
        .cast<GameInfo?>()
        .firstWhere((GameInfo? item) => item != null, orElse: () => null);
    if (game == null) {
      return false;
    }

    selectedGameId = game.id;
    final AiConversation conversation = ensureConversationForContext(
      useGlobalMode: false,
      gameId: game.id,
    );
    _selectConversationInternal(conversation.id);
    publish();
    return true;
  }

  /// Opens the cross-game assistant without persisting an empty conversation.
  void openGlobalAssistant() {
    if (mutationsBlocked) return;
    final AiConversation conversation = ensureConversationForContext(
      useGlobalMode: true,
    );
    _selectConversationInternal(conversation.id);
    publish();
  }

  /// Moves the visible assistant to a new scope while its source run finishes.
  /// Returns a restoration callback for the route, or null for a stale request.
  VoidCallback? openAssistantFromAgent(
    String? providerConversationId, {
    String? gameId,
  }) {
    if (!runs.isCurrentAgentRun(providerConversationId)) return null;
    final source = selectedConversation!;
    if ((gameId == null && source.isGlobal) ||
        (gameId != null && source.gameId == gameId && !source.isGlobal)) {
      return () {};
    }
    final epoch = identityEpoch;
    final sourceGame = selectedGameId;
    if (gameId == null) {
      openGlobalAssistant();
    } else if (!openGameAssistant(gameId)) {
      return null;
    }
    final destination = _selectedConversationId;
    return () {
      if (closed ||
          mutationsBlocked ||
          epoch != identityEpoch ||
          _selectedConversationId != destination ||
          !_conversations.containsKey(source.id) ||
          !_isConversationAvailable(source)) {
        return;
      }
      selectedGameId = sourceGame;
      _selectConversationInternal(source.id);
      publish();
    };
  }

  /// Selects a saved conversation or transient workspace by its stable ID.
  ///
  /// Legacy sessions retain `game:<gameId>` and `global`; new topics use
  /// independent IDs. Unknown IDs are ignored so stale preferences cannot point
  /// the UI at a conversation that no longer exists.
  void selectConversation(String conversationId) {
    if (mutationsBlocked) return;
    final String normalized = conversationId.trim();
    if (!_conversations.containsKey(normalized) ||
        !_isConversationAvailable(_conversations[normalized]!)) {
      return;
    }
    final AiConversation conversation = _conversations[normalized]!;
    if (conversation.scope == AiConversationScope.game &&
        conversation.gameId != null &&
        games.any((GameInfo game) => game.id == conversation.gameId)) {
      selectedGameId = conversation.gameId!;
    }
    if (_selectedConversationId == normalized) {
      return;
    }
    _selectConversationInternal(normalized);
    publish();
  }

  void _selectConversationInternal(String conversationId) {
    if (!_conversations.containsKey(conversationId) ||
        !_isConversationAvailable(_conversations[conversationId]!) ||
        _selectedConversationId == conversationId) {
      return;
    }
    _selectedConversationId = conversationId;
    voice.stopConversationVoice();
    queueSelectedConversationSave(conversationId);
  }

  Future<void> setAllowSmartSupplement(
    bool enabled, {
    required bool useGlobalMode,
  }) => setAnswerMode(
    enabled ? AiAnswerMode.smartSupplement : AiAnswerMode.libraryAll,
    useGlobalMode: useGlobalMode,
  );

  Future<void> setAnswerMode(
    AiAnswerMode next, {
    required bool useGlobalMode,
  }) async {
    if (mutationsBlocked) return;
    final enabled = next == AiAnswerMode.smartSupplement;
    if (!enabled && !assistantKnowledgeAvailable) {
      throw StateError('Knowledge sources unavailable');
    }
    final epoch = identityEpoch;
    final previous = useGlobalMode ? _globalAnswerMode : _gameAnswerMode;
    final bindContext =
        useGlobalMode && !enabled && !_globalUseCurrentGameKnowledge;
    if (previous == next && !bindContext) return;
    if (useGlobalMode) {
      if (bindContext) {
        await scopePreferences.saveGlobalAnswerSettings(next, true);
      } else {
        await scopePreferences.saveGlobalAnswerMode(next);
      }
      if (epoch != identityEpoch) return;
      _globalAnswerMode = next;
      if (bindContext) _globalUseCurrentGameKnowledge = true;
    } else {
      await scopePreferences.saveGameAnswerMode(next);
      if (epoch != identityEpoch) return;
      _gameAnswerMode = next;
    }
    debugPrint(
      '[chat] answer mode updated: global=$useGlobalMode mode=${next.code}',
    );
    publish();
  }

  Future<void> setGlobalUseCurrentGameKnowledge(bool enabled) async {
    if (mutationsBlocked) return;
    if (enabled && !assistantKnowledgeAvailable) return;
    final loosenMode =
        !enabled && _globalAnswerMode != AiAnswerMode.smartSupplement;
    if (_globalUseCurrentGameKnowledge == enabled && !loosenMode) return;
    final epoch = identityEpoch;
    if (loosenMode) {
      await scopePreferences.saveGlobalAnswerSettings(
        AiAnswerMode.smartSupplement,
        false,
      );
    } else {
      await scopePreferences.saveGlobalUseCurrentGameKnowledge(enabled);
    }
    if (epoch != identityEpoch) return;
    _globalUseCurrentGameKnowledge = enabled;
    if (loosenMode) _globalAnswerMode = AiAnswerMode.smartSupplement;
    publish();
  }

  String? get selectedConversationId => _selectedConversationId;

  bool get selectedConversationIsGlobal =>
      selectedConversation?.scope == AiConversationScope.global;
  AiConversation? get selectedConversation {
    final String? id = _selectedConversationId;
    return id == null ? null : _conversations[id]?.copyWith();
  }

  List<AiConversation> get _visibleConversations {
    final List<AiConversation> result = _conversations.values
        .where((item) => !item.isDraft && _isConversationAvailable(item))
        .map((AiConversation conversation) => conversation.copyWith())
        .toList();
    result.sort((AiConversation left, AiConversation right) {
      if (left.pinned != right.pinned) return left.pinned ? -1 : 1;
      final time = right.updatedAt.compareTo(left.updatedAt);
      return time == 0 ? left.id.compareTo(right.id) : time;
    });
    return List<AiConversation>.unmodifiable(result);
  }

  String? _inferActivityConversationId(AppActivity activity) {
    // Completed and failed notifications are timestamped next to the answer
    // commit. Prefer that temporal link so a global answer mentioning the
    // featured game's title is not mistaken for a game-scoped session.
    String? nearestId;
    Duration? nearestDistance;
    for (final AiConversation conversation in _conversations.values) {
      final bool hasAssistantMessage = conversation.messages.any(
        (ChatMessage message) => message.role == ChatRole.assistant,
      );
      if (!hasAssistantMessage) continue;
      final Duration distance = _conversationActivityDistance(
        conversation,
        activity.createdAt,
      );
      if (nearestDistance == null || distance < nearestDistance) {
        nearestDistance = distance;
        nearestId = conversation.id;
      }
    }
    if (nearestId != null) return nearestId;

    final RegExpMatch? titleMatch = RegExp(
      r'《([^》]+)》',
    ).firstMatch(activity.message);
    final String? gameTitle = titleMatch?.group(1)?.trim();
    if (gameTitle != null && gameTitle.isNotEmpty) {
      for (final GameInfo game in games) {
        if (game.title.trim() == gameTitle ||
            game.title.toLowerCase().contains(gameTitle.toLowerCase()) ||
            gameTitle.toLowerCase().contains(game.title.toLowerCase())) {
          final String id = _conversationKeyForGameId(game.id);
          if (_conversations.containsKey(id)) return id;
        }
      }
    }

    return null;
  }

  String? _inferActivityMessageId(String conversationId, DateTime createdAt) {
    final AiConversation? conversation = _conversations[conversationId];
    if (conversation == null) return null;
    ChatMessage? nearest;
    Duration? nearestDistance;
    for (final ChatMessage message in conversation.messages) {
      if (message.role != ChatRole.assistant) continue;
      final Duration distance = message.timestamp.difference(createdAt).abs();
      if (nearestDistance == null || distance < nearestDistance) {
        nearestDistance = distance;
        nearest = message;
      }
    }
    return nearest?.id;
  }

  Duration _conversationActivityDistance(
    AiConversation conversation,
    DateTime createdAt,
  ) {
    Duration? nearest;
    for (final ChatMessage message in conversation.messages) {
      if (message.role != ChatRole.assistant) continue;
      final Duration distance = message.timestamp.difference(createdAt).abs();
      if (nearest == null || distance < nearest) nearest = distance;
    }
    return nearest ?? conversation.updatedAt.difference(createdAt).abs();
  }

  AiConversation ensureConversationForContext({
    required bool useGlobalMode,
    String? gameId,
  }) {
    final GameInfo game = gameId == null
        ? selectedGame
        : games.firstWhere(
            (GameInfo item) => item.id == gameId,
            orElse: () => selectedGame,
          );
    final String id = useGlobalMode
        ? _globalConversationKey
        : _conversationKeyForGameId(game.id);
    final String title = useGlobalMode
        ? copy.globalAiTitle
        : copy.gameAiTitle(game.title);
    final AiConversation? existing = _conversations[id];
    if (existing != null) {
      if (existing.scope !=
              (useGlobalMode
                  ? AiConversationScope.global
                  : AiConversationScope.game) ||
          existing.gameId != (useGlobalMode ? null : game.id)) {
        final AiConversation updated = existing.copyWith(
          title: title,
          scope: useGlobalMode
              ? AiConversationScope.global
              : AiConversationScope.game,
          gameId: useGlobalMode ? null : game.id,
        );
        _conversations[id] = updated;
        if (!updated.isDraft) queueConversationSave(conversationId: id);
        return updated;
      }
      // Keep the message list attached to any in-flight stream.
      if (existing.title != title) {
        existing.title = title;
        if (!existing.isDraft) queueConversationSave(conversationId: id);
      }
      return existing;
    }

    final DateTime now = DateTime.now();
    final AiConversation created = AiConversation(
      id: id,
      title: title,
      scope: useGlobalMode
          ? AiConversationScope.global
          : AiConversationScope.game,
      gameId: useGlobalMode ? null : game.id,
      createdAt: now,
      updatedAt: now,
      messages: const <ChatMessage>[],
    );
    _conversations[id] = created;
    return created;
  }

  void _refreshConversationMetadata() {
    for (final MapEntry<String, AiConversation> entry
        in _conversations.entries.toList()) {
      final AiConversation conversation = entry.value;
      if (conversation.customTitle) continue;
      if (conversation.id.startsWith('conversation:')) {
        if (!conversation.hasUserMessages) {
          conversation.title = copy.newConversation;
        }
        continue;
      }
      if (conversation.isGlobal) {
        conversation.title = copy.globalAiTitle;
        continue;
      }
      final String? gameId = conversation.gameId;
      if (gameId == null) {
        continue;
      }
      final GameInfo? game = games
          .where((GameInfo item) => item.id == gameId)
          .cast<GameInfo?>()
          .firstWhere((GameInfo? item) => item != null, orElse: () => null);
      if (game == null) {
        continue;
      }
      final String title = copy.gameAiTitle(game.title);
      if (conversation.title != title) {
        conversation.title = title;
      }
    }
  }

  static const String _globalConversationKey = 'global';
  static const int _maxMessagesPerConversation = 100;

  String conversationKeyForContext({required bool useGlobalMode}) {
    return conversationIdForContext(useGlobalMode: useGlobalMode);
  }

  List<ChatMessage> _messagesForCurrentContext() {
    return editableMessages(useGlobalMode: false);
  }

  /// Browsing another title must not retarget a game chat or its next turn.
  GameInfo get assistantGame {
    final id = _conversations[_selectedConversationId]?.gameId;
    if (id == null) return selectedGame;
    return games.where((game) => game.id == id).firstOrNull ?? GameInfo.empty();
  }

  String conversationIdForContext({required bool useGlobalMode}) {
    final selected = _conversations[_selectedConversationId];
    if (selected != null && selected.isGlobal == useGlobalMode) {
      return selected.id;
    }
    return useGlobalMode
        ? _globalConversationKey
        : _conversationKeyForGameId(selectedGame.id);
  }

  List<ChatMessage> editableMessages({required bool useGlobalMode}) {
    if (switching) return <ChatMessage>[];
    final String key = conversationIdForContext(useGlobalMode: useGlobalMode);
    final AiConversation? existing = _conversations[key];
    if (existing != null) {
      return existing.messages;
    }
    return ensureConversationForContext(useGlobalMode: useGlobalMode).messages;
  }

  String _conversationKeyForGameId(String gameId) => 'game:$gameId';

  bool _isConversationAvailable(AiConversation conversation) {
    return conversation.isGlobal ||
        (conversation.gameId != null &&
            games.any((GameInfo game) => game.id == conversation.gameId));
  }

  void trimConversationMessages(List<ChatMessage> messages) {
    if (messages.length <= _maxMessagesPerConversation) {
      return;
    }
    messages.removeRange(0, messages.length - _maxMessagesPerConversation);
  }

  void queueConversationSave({String? conversationId}) {
    _conversationDirty = true;
    if (conversationId == null) {
      _saveAllConversations = true;
    } else {
      _pendingConversationIds.add(conversationId);
      _touchConversation(conversationId);
    }
    if (_conversationSaveScheduled) return;
    _conversationSaveScheduled = true;
    _conversationWriteOperations++;
    _conversationSaveQueue = _conversationSaveQueue
        .then((_) async {
          _conversationSaveScheduled = false;
          final ids = _saveAllConversations
              ? null
              : Set<String>.of(_pendingConversationIds);
          _saveAllConversations = false;
          _pendingConversationIds.clear();
          try {
            await _persistConversations(throwOnError: true, changedIds: ids);
          } catch (error, stackTrace) {
            _conversationDirty = true;
            if (ids == null) {
              _saveAllConversations = true;
            } else {
              _pendingConversationIds.addAll(ids);
            }
            _setConversationSaveFailed(true);
            debugPrint('[chat] persist conversations failed: $error');
            debugPrint('$stackTrace');
          }
        })
        .whenComplete(_finishConversationWrite);
  }

  void _finishConversationWrite() {
    _conversationWriteOperations--;
    if (_conversationWriteOperations == 0 &&
        !_conversationDirty &&
        !closed &&
        runs.isIdle) {
      publish();
    }
  }

  void _setConversationSaveFailed(bool failed) {
    if (_conversationSaveFailed == failed) return;
    _conversationSaveFailed = failed;
    publish();
  }

  /// Confirm local commits only. A pending/offline remote upload is unrelated.
  Future<void> retryConversationSave() => commitConversationState();

  Future<void> commitConversationState() {
    if (_conversationCommitFuture == null &&
        !_conversationDirty &&
        !_selectedConversationDirty &&
        _conversationWriteOperations == 0) {
      return Future<void>.value();
    }
    Future<void> wait(Future<void> work) => work.timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        _setConversationSaveFailed(true);
        throw ConversationSaveException(copy.aiConversationNotSaved);
      },
    );
    final active = _conversationCommitFuture;
    if (active != null) return wait(active);
    final work = _commitConversationStateNow();
    _conversationCommitFuture = work;
    // Keep the underlying operation tracked even if a caller times out.
    void release() {
      if (identical(_conversationCommitFuture, work)) {
        _conversationCommitFuture = null;
      }
    }

    unawaited(
      work.then<void>(
        (_) => release(),
        onError: (Object _, StackTrace _) => release(),
      ),
    );
    return wait(work);
  }

  Future<void> _commitConversationStateNow() async {
    final epoch = identityEpoch;
    void guard() {
      if (epoch != identityEpoch) {
        throw StateError('Account scope changed');
      }
    }

    Future<void> drain() async {
      while (true) {
        final pending = _conversationSaveQueue;
        await pending;
        guard();
        if (identical(pending, _conversationSaveQueue)) break;
      }
    }

    try {
      await drain();
      if (_conversationDirty) {
        // The background queue deliberately remains usable after an error.
        // Retry once, then inspect durable state instead of trusting its Future.
        queueConversationSave();
        await drain();
      }
      while (true) {
        final pending = _selectedConversationSaveQueue;
        await pending;
        guard();
        if (identical(pending, _selectedConversationSaveQueue)) break;
      }
      if (_selectedConversationDirty) await _persistSelectedConversationId();
      guard();
      if (_conversationDirty || _selectedConversationDirty) {
        throw ConversationSaveException(copy.aiConversationNotSaved);
      }
      _setConversationSaveFailed(false);
    } catch (_) {
      guard();
      _setConversationSaveFailed(true);
      throw ConversationSaveException(copy.aiConversationNotSaved);
    }
  }

  void _touchConversation(String conversationId) {
    final AiConversation? conversation = _conversations[conversationId];
    if (conversation == null) return;
    // Keep the live message list intact while updating ordering metadata.
    // Replacing the model here would detach an in-flight streaming request
    // from the list that the UI and persistence queue are observing.
    conversation.updatedAt = DateTime.now();
    if (conversation.id.startsWith('conversation:') &&
        !conversation.customTitle) {
      final question = conversation.messages
          .where((message) => message.role == ChatRole.user)
          .firstOrNull;
      if (question != null) {
        conversation.title = String.fromCharCodes(
          question.text.replaceAll(RegExp(r'\s+'), ' ').trim().runes.take(64),
        );
      } else {
        conversation.title = copy.newConversation;
      }
    }
  }

  void queueSelectedConversationSave(String conversationId) {
    _selectedConversationDirty = true;
    final version = ++_selectionWriteVersion;
    final preferences = scopePreferences;
    final persistedId = _conversations[conversationId]?.isDraft == false
        ? conversationId
        : null;
    _selectedConversationSaveQueue = _selectedConversationSaveQueue
        .then((_) async {
          if (persistedId == null) {
            await preferences.clearSelectedConversationId();
          } else {
            await preferences.saveSelectedConversationId(persistedId);
          }
          if (version == _selectionWriteVersion) {
            _selectedConversationDirty = false;
          }
        })
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint('[chat] persist selected conversation failed: $error');
          debugPrint('$stackTrace');
        });
  }

  Future<void> _persistSelectedConversationId() async {
    final String? id = _selectedConversationId;
    if (id == null || _conversations[id]?.isDraft != false) {
      await scopePreferences.clearSelectedConversationId();
      _selectedConversationDirty = false;
      return;
    }
    await scopePreferences.saveSelectedConversationId(id);
    _selectedConversationDirty = false;
  }

  Future<void> _restoreConversations({bool throwOnError = false}) async {
    final epoch = identityEpoch;
    try {
      final changes = await _historyStorage.readProjection();
      if (epoch != identityEpoch || changes == null) return;
      final removedLegacyGreetings = _applyConversationProjection(changes);
      if (_selectedConversationId?.isNotEmpty != true) {
        _selectedConversationId = changes.selection;
      }
      if (removedLegacyGreetings) await _persistConversations();
    } catch (error, stackTrace) {
      debugPrint('[chat] restore conversations failed: $error');
      debugPrint('$stackTrace');
      if (throwOnError) rethrow;
    }
  }

  bool _applyConversationProjection(BoardHistoryProjection changes) {
    if (!changes.complete) {
      for (final id in changes.deleted) {
        _conversations.remove(id);
        runs.remove(id);
      }
      bool normalizedInterrupted = false;
      for (final entry in changes.updated.entries) {
        final restored = _conversationFromStoredEntry(entry.key, entry.value);
        if (restored != null && !restored.isUnstarted) {
          if (_normalizeInterruptedDrafts(restored)) {
            normalizedInterrupted = true;
          }
          _conversations[entry.key] = restored;
          runs.markStale(entry.key);
        }
      }
      return normalizedInterrupted;
    }
    final conversations = changes.updated;
    // Unsent conversations exist only in memory. A refresh of this account
    // cannot reconstruct them from the stored snapshot.
    _conversations.removeWhere(
      (_, conversation) => !reloading || !conversation.isDraft,
    );
    bool needsResave = false;
    for (final MapEntry<String, dynamic> entry in conversations.entries) {
      final AiConversation? restored = _conversationFromStoredEntry(
        entry.key,
        entry.value,
      );
      if (restored?.discardLegacyBootstrapGreeting() == true) {
        needsResave = true;
      }
      if (restored != null && !restored.isUnstarted) {
        if (_normalizeInterruptedDrafts(restored)) {
          needsResave = true;
        }
        _conversations[entry.key] = restored;
      } else if (restored != null) {
        debugPrint(
          '[chat] skipped unused session during migration: ${restored.id}',
        );
      }
    }
    _historyStorage.adopt(_conversations);
    debugPrint(
      '[chat] restored conversations: ${_conversations.keys.join(', ')}',
    );
    runs.markStale();
    return needsResave;
  }

  /// Persisted `streaming` drafts restored after an app crash/restart must
  /// never masquerade as completed answers. Convert inactive drafts to
  /// `incomplete` with retry enabled while preserving partial fragments.
  bool _normalizeInterruptedDrafts(AiConversation conversation) {
    if (runs.isConversationRunning(conversation.id)) return false;
    bool changed = false;
    for (int i = 0; i < conversation.messages.length; i++) {
      final ChatMessage message = conversation.messages[i];
      if (message.role != ChatRole.assistant || !message.isStreaming) {
        continue;
      }
      String? retryPrompt = message.retryPrompt?.trim();
      if (retryPrompt == null || retryPrompt.isEmpty) {
        for (int j = i - 1; j >= 0; j--) {
          if (conversation.messages[j].role == ChatRole.user &&
              conversation.messages[j].text.trim().isNotEmpty) {
            retryPrompt = conversation.messages[j].text.trim();
            break;
          }
        }
      }
      final String sanitizedPartial = sanitizeAssistantCitationText(
        message.text,
      ).trim();
      final AiRunSummary? summary = message.runSummary;
      final AiRunSummary? nextSummary =
          summary != null && summary.status == AiRunStatus.completed
          ? summary.copyWith(status: AiRunStatus.incomplete)
          : summary;
      conversation.messages[i] = message.copyWith(
        text: sanitizedPartial.isNotEmpty
            ? sanitizedPartial
            : copy.aiReplyIncomplete,
        state: ChatMessageState.incomplete,
        clearSource: true,
        evidence: const [],
        citations: const [],
        canRetry: retryPrompt != null && retryPrompt.isNotEmpty,
        retryPrompt: retryPrompt,
        clearRetryPrompt: retryPrompt == null || retryPrompt.isEmpty,
        runSummary: nextSummary,
      );
      changed = true;
    }
    return changed;
  }

  Future<void> _persistConversations({
    bool throwOnError = false,
    Set<String>? changedIds,
    String? excludingConversationId,
    AiConversation? replacement,
    String? selectionAfterDelete,
  }) async {
    try {
      await _historyStorage.persist(
        _conversations,
        selectedId: excludingConversationId == null
            ? _selectedConversationId
            : selectionAfterDelete,
        changedIds: changedIds,
        excludingConversationId: excludingConversationId,
        replacement: replacement,
      );
      _conversationDirty =
          _conversationSaveScheduled || _pendingConversationIds.isNotEmpty;
      if (!_conversationDirty) _setConversationSaveFailed(false);
    } catch (error, stackTrace) {
      debugPrint('[chat] persist conversations failed: $error');
      debugPrint('$stackTrace');
      if (throwOnError) rethrow;
    }
  }

  AiConversation? _conversationFromStoredEntry(String id, Object? raw) {
    if (raw is Map<String, dynamic>) {
      try {
        final AiConversation parsed = AiConversation.fromMap(raw);
        return parsed.id == id ? parsed : parsed.copyWith(id: id);
      } catch (error) {
        debugPrint('[chat] skipped malformed conversation $id: $error');
        return null;
      }
    }
    if (raw is! List<dynamic>) {
      return null;
    }
    final List<ChatMessage> messages = <ChatMessage>[];
    for (final Map<String, dynamic> messageMap
        in raw.whereType<Map<String, dynamic>>()) {
      try {
        messages.add(ChatMessage.fromMap(messageMap));
      } catch (error) {
        debugPrint('[chat] skipped malformed message in $id: $error');
      }
    }
    trimConversationMessages(messages);
    // The v1 store represented conversations as bare message lists. Entries
    // that contain a user message are considered explicitly opened; a bare
    // greeting-only entry is a legacy bootstrap artifact and is discarded by
    // the restore migration.
    final DateTime now = DateTime.now();
    final DateTime updatedAt = messages.isEmpty ? now : messages.last.timestamp;
    final bool global = id == _globalConversationKey;
    final GameInfo? game = global
        ? null
        : games
              .where(
                (GameInfo item) => _conversationKeyForGameId(item.id) == id,
              )
              .cast<GameInfo?>()
              .firstWhere((GameInfo? item) => item != null, orElse: () => null);
    return AiConversation(
      id: id,
      title: global
          ? copy.globalAiTitle
          : game == null
          ? '规则问答'
          : copy.gameAiTitle(game.title),
      scope: global ? AiConversationScope.global : AiConversationScope.game,
      gameId: game?.id ?? (global ? null : id.replaceFirst('game:', '')),
      createdAt: messages.isEmpty ? now : messages.first.timestamp,
      updatedAt: updatedAt,
      opened: messages.any(
        (ChatMessage message) => message.role == ChatRole.user,
      ),
      messages: messages,
    );
  }

  String? _resolveSelectedConversationId(
    String? preferredId, {
    bool syncSelectedGame = true,
  }) {
    // The saved selection excludes drafts. Keep the active one during a
    // same-account refresh, but never resurrect a deleted conversation.
    final active = _selectedConversationId;
    final preferred = reloading && _conversations[active]?.isDraft == true
        ? active
        : preferredId?.trim();
    if (preferred != null && _conversations.containsKey(preferred)) {
      final AiConversation conversation = _conversations[preferred]!;
      if (conversation.isGlobal ||
          (conversation.gameId != null &&
              ((!hasGames &&
                      catalog.gameCatalogLoadState != LibraryLoadState.empty) ||
                  games.any(
                    (GameInfo game) => game.id == conversation.gameId,
                  )))) {
        if (syncSelectedGame &&
            conversation.scope == AiConversationScope.game &&
            conversation.gameId != null) {
          selectedGameId = conversation.gameId!;
        }
        return preferred;
      }
    }
    return null;
  }
}

final conversationMessagesProvider = Provider.autoDispose
    .family<List<ChatMessage>, String>((ref, id) {
      final history = ref.watch(conversationListProvider);
      return List<ChatMessage>.unmodifiable(
        history.records[id]?.messages ?? const <ChatMessage>[],
      );
    });
