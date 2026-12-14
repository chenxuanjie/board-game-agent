part of '../app_controller.dart';

extension AppAiConfigurationController on AppController {
  Future<void> saveAiApiConfig(
    AiApiConfig next, {
    bool forNextRun = false,
    bool rememberPreset = true,
  }) async {
    if (preparingUpdate) throw StateError('正在准备安装更新，请稍后重试');
    final write = (_aiConfigSaveQueue ?? Future<void>.value()).then(
      (_) => _saveAiApiConfig(
        next,
        forNextRun: forNextRun,
        rememberPreset: rememberPreset,
      ),
    );
    _aiConfigSaveQueue = write.catchError((Object _) {});
    await write;
  }

  Future<void> _saveAiApiConfig(
    AiApiConfig next, {
    required bool forNextRun,
    required bool rememberPreset,
  }) async {
    final AiApiConfig previous = _aiApiConfig;
    next = next.copyWith(
      accountContext: next.accountService ? (_accountAiScope ?? '') : '',
    );
    // Publish config/clear Run state only after the durable write succeeds.
    await _preferencesService.saveAiApiConfig(next);
    ++_aiServiceStatusGeneration;
    _aiServiceStatusRefreshFuture = null;
    final bool runContextChanged = _aiRunContextChanged(previous, next);
    if (!forNextRun) _invalidateActiveRuns();
    _aiApiConfig = next;
    if (runContextChanged) {
      // A response id, compaction snapshot, and activity timeline belong to
      // one provider/model context. Keep the conversation messages, but do
      // not show or reuse a Run produced by an incompatible endpoint.
      _clearIncompatibleRunState(preserveActiveRuns: forNextRun);
    }
    _aiConnectivityStatus = ConnectivityStatus.unknown(
      !next.isConfigured ? '未配置 AI 服务' : '等待检查',
    );
    if (!AssistantModelCatalog.sameSource(previous, next)) {
      _modelCatalog.reset(loomex: next.accountService && accountAiAvailable);
    }
    if (rememberPreset && _isSaveableCustomPreset(next)) {
      final presets = _upsertCustomPreset(_customAiPresets, next);
      try {
        await _preferencesService.saveAiCustomPresets(presets);
        _customAiPresets = presets;
      } catch (error) {
        // The active config is already committed; preset history is secondary.
        debugPrint('[ai] preset history write failed: $error');
      }
    }
    if (runContextChanged) {
      _queueConversationSave();
    }
    _notifyListeners();
  }

  /// Selects the model used by subsequent assistant runs.
  ///
  /// Keeping this operation at the controller boundary ensures the desktop
  /// composer, settings and any future platform UI share the same persistence,
  /// model selection and active-run isolation behavior.
  Future<void> setAiModel(String model) async {
    final String normalized = model.trim();
    if (normalized.isEmpty || normalized == _aiApiConfig.model.trim()) {
      return;
    }
    if (!AiModelPolicy.allowsModel(normalized)) {
      throw ArgumentError.value(
        model,
        'model',
        'Model is outside the GPT-5.6+ catalog',
      );
    }
    final List<AiReasoningEffort> supported = AiModelPolicy.reasoningEfforts(
      normalized,
    )!;
    await saveAiApiConfig(
      _aiApiConfig.copyWith(
        model: normalized,
        reasoningEffort: supported.contains(_aiApiConfig.reasoningEffort)
            ? _aiApiConfig.reasoningEffort
            : AiReasoningEffort.automatic,
      ),
      forNextRun: true,
    );
  }

  /// Selects the reasoning effort sent to providers that support it.
  ///
  /// Automatic deliberately omits the optional request field, preserving
  /// compatibility with OpenAI-compatible providers that do not implement it.
  Future<void> setAiReasoningEffort(AiReasoningEffort effort) async {
    if (_aiApiConfig.reasoningEffort == effort) return;
    final List<AiReasoningEffort>? supported = AiModelPolicy.reasoningEfforts(
      _aiApiConfig.model,
    );
    if (effort != AiReasoningEffort.automatic &&
        (supported == null || !supported.contains(effort))) {
      throw ArgumentError.value(
        effort,
        'effort',
        'Unsupported reasoning effort',
      );
    }
    await saveAiApiConfig(
      _aiApiConfig.copyWith(reasoningEffort: effort),
      forNextRun: true,
    );
  }

  bool _aiRunContextChanged(AiApiConfig previous, AiApiConfig next) {
    return previous.name.trim() != next.name.trim() ||
        previous.accountService != next.accountService ||
        previous.accountContext != next.accountContext ||
        previous.baseUrl.trim() != next.baseUrl.trim() ||
        previous.apiKey.trim() != next.apiKey.trim() ||
        previous.model.trim() != next.model.trim() ||
        previous.apiKeyHeader.trim() != next.apiKeyHeader.trim() ||
        previous.chatPath.trim() != next.chatPath.trim() ||
        previous.reasoningEffort != next.reasoningEffort ||
        previous.responseSpeed != next.responseSpeed;
  }

  void _clearIncompatibleRunState({bool preserveActiveRuns = false}) {
    for (final AiConversation conversation in _conversations.values) {
      if (preserveActiveRuns &&
          _generationStates[conversation.id]?.isSending == true) {
        continue;
      }
      conversation.lastRun = null;
    }
    for (final _ChatGenerationState generation in _generationStates.values) {
      if (preserveActiveRuns && generation.isSending) continue;
      generation
        ..runEvents.clear()
        ..runId = null
        ..contextKey = null
        ..runStartedAt = null
        ..runCompletedAt = null
        ..runStatus = null
        ..runResult = null
        ..runSequence = 0
        ..syntheticRun = false
        ..checkpointRestored = true;
    }
    _runExpandedByContext.removeWhere(
      (key, _) =>
          !preserveActiveRuns || _generationStates[key]?.isSending != true,
    );
  }

  bool _isSaveableCustomPreset(AiApiConfig config) {
    return config.providerPreset == AiProviderPreset.custom &&
        config.normalizedName.isNotEmpty &&
        !AiApiConfig.isBuiltInProviderName(config.name);
  }

  List<AiApiConfig> _upsertCustomPreset(
    Iterable<AiApiConfig> existing,
    AiApiConfig next,
  ) {
    final List<AiApiConfig> result = List<AiApiConfig>.from(existing);
    final int index = result.indexWhere(
      (AiApiConfig item) => item.normalizedName == next.normalizedName,
    );
    if (index == -1) {
      result.add(next);
    } else {
      result[index] = next;
    }
    return result;
  }

  Future<List<AiModel>> refreshAiModels({AiApiConfig? config}) =>
      _modelCatalog.refresh(config ?? _aiApiConfig);

  Future<void> ensureAiModelsLoaded() async {
    if (_controllerDisposed ||
        _switchingIdentityScope ||
        !_aiApiConfig.isConfigured ||
        (_aiApiConfig.accountService && !accountAiAvailable) ||
        _modelCatalog.state != AiModelLoadState.idle) {
      return;
    }
    await _refreshAiModelsOnInitialize();
  }

  Future<void> _refreshAiModelsOnInitialize() async {
    try {
      await refreshAiModels();
    } catch (_) {
      // The settings screen exposes the retryable failure state.
    }
  }

  void invalidateAiModels() {
    _modelCatalog.reset();
    _notifyListeners();
  }

  Future<String> testAiApiConfig(AiApiConfig config) async {
    final result = await _aiService.checkConnection(config);
    if (result.success) {
      _aiConnectivityStatus = ConnectivityStatus(
        state: ConnectivityState.success,
        message: copy.aiApiTestSuccess,
        checkedAt: DateTime.now(),
      );
      debugPrint('[ai] ${_aiConnectivityStatus.message}');
      _notifyListeners();
      return copy.aiApiTestSuccess;
    }

    final String message = '连接失败: ${_safeStatusError(result.message)}';
    _aiConnectivityStatus = ConnectivityStatus(
      state: ConnectivityState.failure,
      message: message,
      checkedAt: DateTime.now(),
    );
    debugPrint('[ai] $message');
    _notifyListeners();
    return message;
  }
}
