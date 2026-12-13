part of '../app_controller.dart';

extension AppAssistantController on AppController {
  /// Commit deletion through the same snapshot queue as streaming/new topics.
  /// A failed write keeps the record and selection available for retry.
  Future<void> deleteConversation(String conversationId) async {
    if (_switchingIdentityScope) {
      throw StateError('Account transition in progress');
    }
    final id = conversationId.trim();
    _conversationWriteOperations++;
    final write = _conversationSaveQueue.then((_) async {
      final deleted = _conversations[id];
      if (deleted == null) return;
      _invalidateGenerationForKey(id);
      if (_aiService is AiConversationContextReset) {
        final game =
            _games.where((game) => game.id == deleted.gameId).firstOrNull ??
            selectedGame;
        await (_aiService as AiConversationContextReset)
            .resetConversationContext(
              conversationId: _providerConversationId(id),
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
      _generationStates.remove(id);
      _runExpandedByContext.remove(id);
      if (_selectedConversationId == id) {
        _selectedConversationId = nextId;
        final next = _conversations[nextId];
        if (next?.gameId != null) _selectedGameId = next!.gameId!;
        _selectedConversationSaveQueue = _selectedConversationSaveQueue
            .then((_) => _persistSelectedConversationId())
            .catchError(
              (Object error) => debugPrint(
                '[chat] selection save failed after delete: $error',
              ),
            );
      }
      _notifyListeners();
    });
    _conversationSaveQueue = write
        .catchError((Object _) {})
        .whenComplete(_finishConversationWrite);
    await write;
  }

  /// Opens one unsent workspace per assistant context. Only a submitted user
  /// message turns it into a durable topic.
  Future<String> createConversation({required bool useGlobalMode}) async {
    if (_switchingIdentityScope) {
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

  void selectGame(String gameId) {
    if (_switchingIdentityScope || _selectedGameId == gameId) return;
    _selectedGameId = gameId;
    _notifyListeners();
  }

  /// Returning to the workspace is not an explicit conversation switch.
  void ensureAssistantSession() {
    if (_controllerDisposed || _switchingIdentityScope) return;
    final current = _conversations[_selectedConversationId];
    if (current != null && _isConversationAvailable(current)) return;
    _openGlobalAssistant(preserveCurrentRun: true);
  }

  /// Opens the game-scoped assistant, using an unsent workspace when needed.
  bool openGameAssistant(String gameId) => _openGameAssistant(gameId);

  bool _openGameAssistant(String gameId, {bool preserveCurrentRun = false}) {
    if (_switchingIdentityScope) return false;
    final GameInfo? game = _games
        .where((GameInfo item) => item.id == gameId)
        .cast<GameInfo?>()
        .firstWhere((GameInfo? item) => item != null, orElse: () => null);
    if (game == null) {
      return false;
    }

    final String previousConversationId = _selectedConversationId ?? '';
    final String nextConversationId = _conversationKeyForGameId(game.id);
    if (!preserveCurrentRun && previousConversationId != nextConversationId) {
      _stopGenerationForKey(previousConversationId);
    }
    _selectedGameId = game.id;
    final AiConversation conversation = _ensureConversationForContext(
      useGlobalMode: false,
      gameId: game.id,
    );
    _selectConversationInternal(conversation.id);
    _notifyListeners();
    return true;
  }

  /// Opens the cross-game assistant without persisting an empty conversation.
  void openGlobalAssistant() => _openGlobalAssistant();

  void _openGlobalAssistant({bool preserveCurrentRun = false}) {
    if (_switchingIdentityScope) return;
    final String previousConversationId = _selectedConversationId ?? '';
    if (!preserveCurrentRun &&
        previousConversationId !=
            AppConversationController._globalConversationKey) {
      _stopGenerationForKey(previousConversationId);
    }
    final AiConversation conversation = _ensureConversationForContext(
      useGlobalMode: true,
    );
    _selectConversationInternal(conversation.id);
    _notifyListeners();
  }

  bool isCurrentAgentRun(String? providerConversationId, {String? messageId}) {
    final source = selectedConversation;
    return !_controllerDisposed &&
        !_switchingIdentityScope &&
        source != null &&
        providerConversationId == _providerConversationId(source.id) &&
        _generationStates[source.id]?.isSending == true &&
        (messageId == null ||
            _generationStates[source.id]?.userMessageId == messageId);
  }

  /// Moves the visible assistant to a new scope while its source run finishes.
  /// Returns a restoration callback for the route, or null for a stale request.
  VoidCallback? openAssistantFromAgent(
    String? providerConversationId, {
    String? gameId,
  }) {
    if (!isCurrentAgentRun(providerConversationId)) return null;
    final source = selectedConversation!;
    if ((gameId == null && source.isGlobal) ||
        (gameId != null && source.gameId == gameId && !source.isGlobal)) {
      return () {};
    }
    final epoch = _identityScopeEpoch;
    final sourceGame = _selectedGameId;
    if (gameId == null) {
      _openGlobalAssistant(preserveCurrentRun: true);
    } else if (!_openGameAssistant(gameId, preserveCurrentRun: true)) {
      return null;
    }
    final destination = _selectedConversationId;
    return () {
      if (_controllerDisposed ||
          _switchingIdentityScope ||
          epoch != _identityScopeEpoch ||
          _selectedConversationId != destination ||
          !_conversations.containsKey(source.id) ||
          !_isConversationAvailable(source)) {
        return;
      }
      _selectedGameId = sourceGame;
      _selectConversationInternal(source.id);
      _notifyListeners();
    };
  }

  /// Selects a saved conversation or transient workspace by its stable ID.
  ///
  /// Legacy sessions retain `game:<gameId>` and `global`; new topics use
  /// independent IDs. Unknown IDs are ignored so stale preferences cannot point
  /// the UI at a conversation that no longer exists.
  void selectConversation(String conversationId) {
    if (_switchingIdentityScope) return;
    final String normalized = conversationId.trim();
    if (!_conversations.containsKey(normalized) ||
        !_isConversationAvailable(_conversations[normalized]!)) {
      return;
    }
    final AiConversation conversation = _conversations[normalized]!;
    if (_selectedConversationId != normalized) {
      _stopGenerationForKey(_selectedConversationId ?? '');
    }
    if (conversation.scope == AiConversationScope.game &&
        conversation.gameId != null &&
        _games.any((GameInfo game) => game.id == conversation.gameId)) {
      _selectedGameId = conversation.gameId!;
    }
    if (_selectedConversationId == normalized) {
      return;
    }
    _selectedConversationId = normalized;
    _queueSelectedConversationSave(normalized);
    _notifyListeners();
  }

  void _selectConversationInternal(String conversationId) {
    if (!_conversations.containsKey(conversationId) ||
        !_isConversationAvailable(_conversations[conversationId]!) ||
        _selectedConversationId == conversationId) {
      return;
    }
    _selectedConversationId = conversationId;
    _queueSelectedConversationSave(conversationId);
  }

  Future<void> setVoiceReplyEnabled(bool enabled) async {
    if (_switchingIdentityScope) return;
    if (!voiceReplyAvailable) {
      if (_voiceReplyEnabled) {
        _voiceReplyEnabled = false;
        _notifyListeners();
      }
      return;
    }
    _voiceReplyEnabled = enabled;
    await _preferencesService.saveVoiceReplyEnabled(enabled);
    if (!enabled) {
      await _ttsService.stop();
    }
    _notifyListeners();
  }

  Future<bool> setAssistantMode(AssistantMode mode) async {
    if (_switchingIdentityScope) return false;
    final epoch = _identityScopeEpoch;
    if (_assistantMode == mode) {
      return true;
    }
    if (mode == AssistantMode.realtimeVoice && !realtimeVoiceAvailable) {
      return false;
    }
    if (_isListening) {
      await stopListening();
    }
    await stopSpeaking();
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return false;
    _assistantMode = mode;
    await _preferencesService.saveAssistantMode(mode);
    _notifyListeners();
    return true;
  }

  Future<void> setAllowSmartSupplement(
    bool enabled, {
    required bool useGlobalMode,
  }) async {
    if (_switchingIdentityScope) return;
    if (!enabled && !assistantKnowledgeAvailable) {
      throw StateError('Knowledge sources unavailable');
    }
    final epoch = _identityScopeEpoch;
    final AiAnswerMode next = enabled
        ? AiAnswerMode.knowledgeThenDirect
        : AiAnswerMode.knowledgeOnly;
    final previous = useGlobalMode ? _globalAnswerMode : _gameAnswerMode;
    if (previous == next) return;
    if (useGlobalMode) {
      _globalAnswerMode = next;
    } else {
      _gameAnswerMode = next;
    }
    try {
      if (useGlobalMode) {
        await _preferencesService.saveGlobalAnswerMode(next);
      } else {
        await _preferencesService.saveGameAnswerMode(next);
      }
    } catch (_) {
      if (epoch != _identityScopeEpoch) rethrow;
      if (useGlobalMode && _globalAnswerMode == next) {
        _globalAnswerMode = previous;
      } else if (!useGlobalMode && _gameAnswerMode == next) {
        _gameAnswerMode = previous;
      }
      _notifyListeners();
      rethrow;
    }
    debugPrint(
      '[chat] answer mode updated: global=$useGlobalMode mode=${next.code}',
    );
    _notifyListeners();
  }

  Future<void> setGlobalUseCurrentGameKnowledge(bool enabled) async {
    if (_switchingIdentityScope) return;
    if (enabled && !assistantKnowledgeAvailable) return;
    if (_globalUseCurrentGameKnowledge == enabled) return;
    _globalUseCurrentGameKnowledge = enabled;
    await _preferencesService.saveGlobalUseCurrentGameKnowledge(enabled);
    _notifyListeners();
  }

  Future<void> speakMessage(String text) {
    if (_switchingIdentityScope) return Future<void>.value();
    return _trackVoiceOperation(() => _speakMessageNow(text));
  }

  Future<void> _speakMessageNow(String text) async {
    final epoch = _identityScopeEpoch;
    if (!voiceReplyAvailable) {
      return;
    }
    await _ttsService.setLanguage(_language);
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return;
    await _ttsService.speak(text);
  }

  Future<void> stopSpeaking() async {
    await _ttsService.stop();
  }

  Future<void> startListening({
    required ValueChanged<String> onRecognizedText,
  }) {
    if (_switchingIdentityScope || _startingListening || _isListening) {
      return Future<void>.value();
    }
    final session = ++_listeningSession;
    _startingListening = true;
    return _trackVoiceOperation(() async {
      try {
        await _listeningStopFuture;
        if (session != _listeningSession) return;
        await _startListeningNow(
          onRecognizedText: onRecognizedText,
          session: session,
        );
      } finally {
        _startingListening = false;
      }
    });
  }

  Future<void> _startListeningNow({
    required ValueChanged<String> onRecognizedText,
    required int session,
  }) async {
    final epoch = _identityScopeEpoch;
    bool current() =>
        epoch == _identityScopeEpoch &&
        session == _listeningSession &&
        !_switchingIdentityScope &&
        !_controllerDisposed;
    void stopped() {
      if (current()) _handleListeningStopped();
    }

    void level(double value) {
      if (current()) _handleSpeechLevel(value);
    }

    if (_isListening) {
      return;
    }

    if (!_speechAvailable) {
      _speechAvailable = await _speechService.reinitialize(
        onListeningStopped: stopped,
      );
      if (!_speechAvailable) {
        _notifyListeners();
        return;
      }
    }

    if (!current()) return;
    _isListening = true;
    _speechLevel = 0;
    _notifyListeners();

    final bool started = await _speechService.startListening(
      language: _language,
      onResult: (text) {
        if (current()) onRecognizedText(text);
      },
      onListeningStopped: stopped,
      onSoundLevel: level,
    );
    if (!current()) {
      await _speechService.cancelListening();
      return;
    }
    if (!started) {
      _isListening = false;
      _speechLevel = 0;
      _notifyListeners();
    }
  }

  Future<void> stopListening() {
    _listeningSession++;
    return _listeningStopFuture ??= _stopListeningNow();
  }

  Future<void> _stopListeningNow() async {
    try {
      await _speechService.stopListening();
    } finally {
      _handleListeningStopped();
      _listeningStopFuture = null;
    }
  }

  Future<void> stopGenerating({bool useGlobalMode = false}) async {
    final _ChatGenerationState generation = _generationStateForContext(
      useGlobalMode: useGlobalMode,
    );
    if (!generation.isSending) {
      return;
    }
    generation.wasStopped = true;
    final Completer<void>? abort = generation.abort;
    if (abort != null && !abort.isCompleted) {
      abort.complete();
    }
  }

  Future<void> clearConversation() async {
    await resetConversation();
  }

  Future<void> clearConversationForContext({
    required bool useGlobalMode,
  }) async {
    await resetConversation(useGlobalMode: useGlobalMode);
  }

  Future<void> resetConversation({bool useGlobalMode = false}) async {
    if (_switchingIdentityScope) return;
    final _ChatGenerationState generation = _generationStateForContext(
      useGlobalMode: useGlobalMode,
    );
    generation.contextEpoch += 1;
    final String conversationId = _conversationIdForContext(
      useGlobalMode: useGlobalMode,
    );
    final List<ChatMessage> messages = _messagesForContext(
      useGlobalMode: useGlobalMode,
    );
    final GameInfo contextGame = useGlobalMode ? selectedGame : assistantGame;
    final epoch = _identityScopeEpoch;
    final providerId = _providerConversationId(conversationId);
    await stopGenerating(useGlobalMode: useGlobalMode);
    messages.clear();
    _conversations[conversationId]?.rotateAgentThread();
    if (_aiService is AiConversationContextReset) {
      await (_aiService as AiConversationContextReset).resetConversationContext(
        conversationId: providerId,
        game: contextGame,
        useGlobalMode: useGlobalMode,
      );
    }
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return;
    final AiConversation? existingConversation = _conversations[conversationId];
    if (existingConversation != null && existingConversation.lastRun != null) {
      existingConversation.lastRun = null;
    }
    await _ttsService.stop();
    if (epoch != _identityScopeEpoch || _switchingIdentityScope) return;
    _trimConversationMessages(messages);
    _queueConversationSave(conversationId: conversationId);
    _notifyListeners();
  }

  Future<bool> sendPrompt(String prompt, {bool useGlobalMode = false}) =>
      _submitPrompt(prompt, useGlobalMode: useGlobalMode);

  Future<bool> _submitPrompt(
    String prompt, {
    required bool useGlobalMode,
    String? retryTargetId,
  }) async {
    if (_switchingIdentityScope) return false;
    final trimmed = prompt.trim();
    final _ChatGenerationState generation = _generationStateForContext(
      useGlobalMode: useGlobalMode,
    );
    if (trimmed.isEmpty || generation.isSending) {
      return false;
    }
    _lastPromptSaveError = null;
    final AiApiConfig requestConfig = _aiApiConfig;
    final GameInfo game = useGlobalMode ? selectedGame : assistantGame;
    final bool useCurrentGameKnowledge = useGlobalMode
        ? globalUseCurrentGameKnowledge
        : assistantKnowledgeAvailable;
    final AiAnswerMode answerMode = chatAnswerMode(
      useGlobalMode: useGlobalMode,
    );
    final AiModelResolution modelResolution = AiModelPolicy.resolve(
      requestConfig,
    );
    if (!modelResolution.isUsable) {
      final String notice = switch (modelResolution.issue!) {
        AiModelIssue.modelRequired => copy.aiApiModelRequired,
        AiModelIssue.modelNotAllowed => copy.aiApiModelNotAllowed,
        AiModelIssue.unsupportedEffort => copy.aiApiReasoningUnsupported,
      };
      _aiConnectivityStatus = ConnectivityStatus(
        state: ConnectivityState.failure,
        message: notice,
        checkedAt: DateTime.now(),
      );
      _recordActivity(
        kind: AppActivityKind.aiFailed,
        title: copy.activityAiFailedTitle,
        message: notice,
        conversationId: _conversationIdForContext(useGlobalMode: useGlobalMode),
      );
      _notifyListeners();
      return false;
    }
    final List<ChatMessage> messages = _messagesForContext(
      useGlobalMode: useGlobalMode,
    );
    final String conversationId = _conversationIdForContext(
      useGlobalMode: useGlobalMode,
    );

    // A stale retry button must never turn into an unrelated new request.
    // Keep the original pair untouched until all synchronous checks pass.
    int? retryStart;
    int? retryEnd;
    String? retryMessageId;
    if (retryTargetId != null) {
      final index = messages.indexWhere((m) => m.id == retryTargetId);
      if (index < 0 ||
          !messages[index].canRetry ||
          messages[index].retryPrompt?.trim() != trimmed) {
        return false;
      }
      retryStart = index;
      retryEnd = index + 1;
      if (index > 0 &&
          messages[index - 1].role == ChatRole.user &&
          messages[index - 1].text.trim() == trimmed) {
        retryStart = index - 1;
        retryMessageId = messages[index - 1].id;
      }
    }

    final userMessage = ChatMessage(
      id: retryMessageId ?? '${const Uuid().v4()}-user',
      role: ChatRole.user,
      text: trimmed,
      timestamp: _nextMessageTimestamp(messages.lastOrNull?.timestamp),
    );

    try {
      _conversationStore.validateUserMessage(
        conversationId,
        userMessage.toMap(),
      );
    } catch (_) {
      _lastPromptSaveError = copy.aiPromptCannotSave;
      _notifyListeners();
      return false;
    }

    if (retryStart != null) messages.removeRange(retryStart, retryEnd!);
    final firstSubmission = !messages.any((item) => item.role == ChatRole.user);
    messages.add(userMessage);
    if (firstSubmission && _selectedConversationId == conversationId) {
      _queueSelectedConversationSave(conversationId);
    }
    _trimConversationMessages(messages);
    _queueConversationSave(conversationId: conversationId);
    generation.isSending = true;
    generation.wasStopped = false;
    final int operationToken = ++generation.operationToken;
    final int contextEpoch = generation.contextEpoch;
    final finished = Completer<void>();
    generation.finished = finished;
    generation
      ..useGlobalMode = useGlobalMode
      ..requestConfig = requestConfig
      ..contextKey = conversationId
      ..userMessageId = userMessage.id;
    _startRunPresentation(generation);
    final Completer<void> generationAbort = Completer<void>();
    generation.abort = generationAbort;
    final String draftId = '${const Uuid().v4()}-assistant';
    final ChatMessage draftMessage = ChatMessage(
      id: draftId,
      role: ChatRole.assistant,
      text: '',
      timestamp: _nextMessageTimestamp(userMessage.timestamp),
      state: ChatMessageState.streaming,
    );
    messages.add(draftMessage);
    _notifyListeners();
    final _StreamTextBatcher deltaBatcher = _StreamTextBatcher((String delta) {
      if (_switchingIdentityScope ||
          generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch) {
        return;
      }
      final ChatMessage? current = _messageById(messages, draftId);
      if (current == null) return;
      _replaceMessage(
        messages,
        current.copyWith(text: '${current.text}$delta'),
      );
      _notifyAssistantContent();
    });

    debugPrint(
      '[chat] send prompt game=${game.slug} global=$useGlobalMode mode=${answerMode.code}',
    );

    bool promptCommitted = false;
    try {
      await _commitConversationState();
      promptCommitted = true;
      if (generation.wasStopped ||
          generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch ||
          _switchingIdentityScope) {
        if (generation.wasStopped &&
            generation.operationToken == operationToken &&
            generation.contextEpoch == contextEpoch) {
          _finishRunPresentation(generation, AiRunStatus.cancelled);
        }
        messages.removeWhere(
          (message) => message.id == draftId && message.text.isEmpty,
        );
        _queueConversationSave(conversationId: conversationId);
        return true;
      }
      BoardGameAiAnswer? finalAnswer;
      BoardGameAiStreamEvent? terminalEvent;
      AiRunResult? terminalRunResult;
      await for (final BoardGameAiStreamEvent event in _abortableAiStream(
        _aiService.streamReply(
          prompt: trimmed,
          language: _language,
          game: game,
          answerMode: answerMode,
          useGlobalMode: useGlobalMode,
          config: requestConfig,
          assetSourceConfigs: _assetSourceConfigs,
          remoteAssetService: _remoteAssetService,
          conversationId: _providerConversationId(conversationId),
          conversationHistory: List<ChatMessage>.unmodifiable(
            messages.where((ChatMessage item) => item.id != draftId),
          ),
          useCurrentGameKnowledge: useCurrentGameKnowledge,
          abortTrigger: generationAbort.future,
        ),
        generationAbort.future,
        onCancellation: _trackProviderCleanup,
      )) {
        if (_switchingIdentityScope ||
            generation.wasStopped ||
            generation.operationToken != operationToken ||
            generation.contextEpoch != contextEpoch) {
          break;
        }
        if (event.runEvent != null) {
          _recordRunEvent(generation, event.runEvent!);
        } else {
          _recordSyntheticProgress(generation, event);
        }
        if (event.isDone || event.isFailure) {
          terminalEvent = event;
        }
        if (event.runResult != null) {
          terminalRunResult = event.runResult;
        }
        if (event.delta.isNotEmpty) {
          // Coalesce text updates independently of the application shell.
          // Activity retains only non-text events; the unfinished Markdown
          // block updates at most once per batch.
          deltaBatcher.add(event.delta);
        } else if (event.runEvent?.type != AiRunEventType.textDelta) {
          // Every non-text event can change the visible activity row (for
          // example a citation or retry has no textual status).
          _notifyAssistantContent();
        }
        if (event.answer != null) {
          deltaBatcher.flush();
          finalAnswer = event.answer;
          _completeSyntheticAnswerStage(generation);
        }
      }

      if (generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch) {
        return true;
      }

      deltaBatcher.flush();
      final ChatMessage? currentDraft = _messageById(messages, draftId);
      if (generation.wasStopped) {
        _finishRunPresentation(generation, AiRunStatus.cancelled);
        if (currentDraft != null && currentDraft.text.trim().isNotEmpty) {
          _replaceMessage(
            messages,
            currentDraft.copyWith(
              state: ChatMessageState.complete,
              source: finalAnswer?.source ?? AnswerSource.generalAdvice,
              evidence: finalAnswer?.evidence ?? const <EvidenceChunk>[],
              citations: finalAnswer?.citations ?? const <RuleCitation>[],
              canRetry: true,
              retryPrompt: trimmed,
            ),
          );
        } else {
          messages.removeWhere((ChatMessage item) => item.id == draftId);
        }
        _trimConversationMessages(messages);
        _queueConversationSave(conversationId: conversationId);
      } else if (finalAnswer != null) {
        _finishRunPresentation(generation, AiRunStatus.completed);
        final BoardGameAiAnswer answer = finalAnswer;
        final ChatMessage nextMessage = (currentDraft ?? draftMessage).copyWith(
          text: answer.text,
          source: answer.source,
          evidence: answer.evidence,
          citations: answer.citations,
          state: ChatMessageState.complete,
          canRetry: false,
          retryPrompt: null,
        );
        _replaceMessage(messages, nextMessage);
        _trimConversationMessages(messages);
        _queueConversationSave(conversationId: conversationId);
        _recordActivity(
          kind: AppActivityKind.aiCompleted,
          title: copy.activityAiCompletedTitle,
          message: copy.activityAiCompletedMessage(game.title),
          conversationId: conversationId,
          messageId: draftId,
        );
        if (_voiceReplyEnabled) {
          await speakMessage(answer.text);
        }
      } else if (terminalEvent != null) {
        _finishRunPresentation(
          generation,
          _runStatusFromEvent(terminalEvent.runEvent) ?? AiRunStatus.failed,
        );
        final AiRunEvent? runEvent = terminalEvent.runEvent;
        debugPrint(
          '[chat] stream ended without answer type=${runEvent?.type.name} '
          'stage=${runEvent?.stageId} code=${runEvent?.errorCode} '
          'message=${terminalEvent.errorMessage ?? runEvent?.errorMessage}',
        );
        final ChatMessage? draft = _messageById(messages, draftId);
        final String partialText = draft?.text.trim() ?? '';
        final String terminalNotice = switch (runEvent?.type) {
          AiRunEventType.incomplete => copy.aiReplyIncomplete,
          AiRunEventType.cancelled => copy.aiReplyIncomplete,
          _ => copy.aiReplyFailed,
        };
        final String reason = _streamFailureReason(
          terminalEvent,
          fallback: runEvent?.detail,
        );
        final String failureNotice = _failureNotice(
          terminalNotice,
          reason: reason,
          attempts: _runAttemptCount(generation),
          progressLines: _confirmedProgressLines(
            generation,
            runResult: terminalRunResult,
          ),
          partialOutputRetained: partialText.isNotEmpty,
        );
        final String text = partialText.isEmpty
            ? failureNotice
            : '${draft!.text}\n\n$failureNotice';
        _replaceMessage(
          messages,
          (draft ?? draftMessage).copyWith(
            text: text,
            state: ChatMessageState.failed,
            canRetry: true,
            retryPrompt: trimmed,
          ),
        );
        _recordActivity(
          kind: AppActivityKind.aiFailed,
          title: copy.activityAiFailedTitle,
          message: reason,
          conversationId: conversationId,
          messageId: draftId,
        );
        _trimConversationMessages(messages);
        _queueConversationSave(conversationId: conversationId);
      } else {
        _finishRunPresentation(generation, AiRunStatus.incomplete);
        throw StateError('The AI stream ended without an answer.');
      }
    } catch (error, stackTrace) {
      deltaBatcher.flush();
      debugPrint('[chat] sendPrompt failed: $error');
      debugPrint('$stackTrace');
      if (generation.operationToken != operationToken ||
          generation.contextEpoch != contextEpoch) {
        return true;
      }
      if (generation.wasStopped) {
        _finishRunPresentation(generation, AiRunStatus.cancelled);
        final ChatMessage? currentDraft = _messageById(messages, draftId);
        if (currentDraft != null && currentDraft.text.trim().isNotEmpty) {
          _replaceMessage(
            messages,
            currentDraft.copyWith(
              state: ChatMessageState.complete,
              source: AnswerSource.generalAdvice,
              canRetry: true,
              retryPrompt: trimmed,
            ),
          );
        } else {
          messages.removeWhere((ChatMessage item) => item.id == draftId);
        }
      } else {
        _finishRunPresentation(generation, AiRunStatus.failed);
        final ChatMessage? currentDraft = _messageById(messages, draftId);
        final String partialText = currentDraft?.text.trim() ?? '';
        final String failureNotice = _failureNotice(
          promptCommitted ? copy.aiReplyFailed : copy.aiPromptNotSaved,
          reason: promptCommitted
              ? _safeStatusError(error)
              : copy.aiConversationNotSaved,
          attempts: promptCommitted ? _runAttemptCount(generation) : 0,
          progressLines: promptCommitted
              ? _confirmedProgressLines(generation)
              : const [],
          partialOutputRetained: partialText.isNotEmpty,
        );
        final String text = partialText.isEmpty
            ? failureNotice
            : '${currentDraft!.text}\n\n$failureNotice';
        _replaceMessage(
          messages,
          (currentDraft ?? draftMessage).copyWith(
            text: text,
            state: ChatMessageState.failed,
            canRetry: true,
            retryPrompt: trimmed,
          ),
        );
        _recordActivity(
          kind: AppActivityKind.aiFailed,
          title: copy.activityAiFailedTitle,
          message: promptCommitted
              ? _safeStatusError(error)
              : copy.aiPromptNotSaved,
          conversationId: conversationId,
          messageId: draftId,
        );
      }
      _trimConversationMessages(messages);
      _queueConversationSave(conversationId: conversationId);
    } finally {
      deltaBatcher.dispose();
      if (!finished.isCompleted) finished.complete();
      if (generation.operationToken == operationToken) {
        generation.abort = null;
        generation.isSending = false;
        _notifyListeners();
      }
    }
    return true;
  }

  Future<bool> retryMessage(
    ChatMessage message, {
    required bool useGlobalMode,
  }) async {
    if (!message.canRetry || message.retryPrompt == null) return false;
    return _submitPrompt(
      message.retryPrompt!,
      useGlobalMode: useGlobalMode,
      retryTargetId: message.id,
    );
  }

  DateTime _nextMessageTimestamp(DateTime? previous) {
    final now = DateTime.now();
    // Web's wall clock can return the same millisecond for both messages.
    if (previous != null && !now.isAfter(previous)) {
      return previous.add(const Duration(microseconds: 1));
    }
    return now;
  }

  ChatMessage? _messageById(List<ChatMessage> messages, String id) {
    for (final ChatMessage message in messages) {
      if (message.id == id) return message;
    }
    return null;
  }

  void _replaceMessage(List<ChatMessage> messages, ChatMessage replacement) {
    final int index = messages.indexWhere(
      (ChatMessage message) => message.id == replacement.id,
    );
    if (index >= 0) {
      messages[index] = replacement;
    } else {
      messages.add(replacement);
    }
  }
}
