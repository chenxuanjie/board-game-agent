import 'dart:async';
import 'package:app_ai_assistant/app_ai_assistant.dart' show AiServiceCheckStep;
import 'package:app_ai_assistant/ai_service.dart' as shared;
import 'package:app_ai_assistant_services/app_ai_assistant_services.dart'
    show AccountAiPreferenceController, AccountAiPreferenceStore;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:app_ai_assistant/model_access.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/localization/app_language.dart';
import '../../../core/models/connectivity_status.dart';
import '../../settings/services/preferences_service.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/ai_api_config.dart';
import '../models/ai_model_policy.dart';
import '../services/ai_error_presenter.dart';
import '../services/ai_service.dart';
import 'assistant_model_catalog.dart';

typedef AiConfigHooks = ({
  AiService service,
  VoidCallback invalidate,
  void Function(bool) clearRuns,
  VoidCallback saveHistory,
});
final aiConfigHooksProvider = Provider<AiConfigHooks>(
  (ref) => throw StateError('Missing AI services'),
);
typedef ModelCatalogState = ({
  List<AiModel> models,
  AiModelLoadState status,
  bool loaded,
  String? error,
});
typedef AiConfigState = ({
  AiApiConfig config,
  String? account,
  List<AiApiConfig> presets,
  ConnectivityStatus connectivity,
  ModelCatalogState catalog,
});
final aiConfigProvider = NotifierProvider<AiConfig, AiConfigState>(
  AiConfig.new,
);
final aiModelCatalogProvider = Provider(
  (ref) => ref.watch(aiConfigProvider.select((s) => s.catalog)),
);
final aiConnectivityProvider = Provider(
  (ref) => ref.watch(aiConfigProvider.select((s) => s.connectivity)),
);

typedef _PreferenceScope = ({String key, PreferencesService store});

/// The workspace already binds each store to an application, server and user.
/// Never re-read the current login from within a queued write.
final class _BoardAiStore
    implements AccountAiPreferenceStore<_PreferenceScope> {
  const _BoardAiStore();

  @override
  Future<AccountAiPreferences> read(_PreferenceScope scope) => scope.store
      .loadAccountAiPreferences()
      .timeout(const Duration(seconds: 8));

  @override
  Future<void> write(_PreferenceScope scope, AccountAiPreferences value) =>
      scope.store.saveAccountAiPreferences(
        value,
        includeModel: value.model.isNotEmpty,
      );
}

final class AiConfig extends Notifier<AiConfigState> {
  AiConfigHooks get _hooks => ref.read(aiConfigHooksProvider);
  AiService get _aiService => _hooks.service;
  PreferencesService get _preferencesService =>
      ref.read(initialAccountScopeProvider).preferences;
  ActiveAccountScope get _activeScope => ref.read(activeAccountScopeProvider);
  AppCopy get copy => ref.read(appCopyProvider);
  AppLanguage get _language => ref.read(appLanguageProvider);
  AiApiConfig _aiApiConfig = AiApiConfig.defaultOpenAi;
  String? _accountAiScope;
  var _preferences = AccountAiPreferenceController(const _BoardAiStore());
  int _accountEpoch = 0;
  List<AiApiConfig> _customAiPresets = const [];
  ConnectivityStatus _aiConnectivityStatus = ConnectivityStatus.unknown('未检测');
  ConnectivityStatus get aiConnectivityStatus => _aiConnectivityStatus;
  Future<void>? _aiConfigSaveQueue;
  int _inFlightSaves = 0;
  Future<void>? _aiServiceStatusRefreshFuture;
  int _aiServiceStatusGeneration = 0;
  late final _modelCatalog = AssistantModelCatalog(
    fetch: _aiService.listModels,
    presentError: _safeStatusError,
    changed: _notifyListeners,
  );
  AiConfigState _snapshot() => (
    config: _aiApiConfig,
    account: _accountAiScope,
    presets: _customAiPresets,
    connectivity: _aiConnectivityStatus,
    catalog: (
      models: _modelCatalog.models,
      status: _modelCatalog.state,
      loaded: _modelCatalog.hasLoadedCatalog,
      error: _modelCatalog.error,
    ),
  );
  @override
  AiConfigState build() {
    final coordinator = ref.read(workspaceLifecycleProvider.notifier);
    ref.onDispose(coordinator.registerParticipant(_AiConfigParticipant(this)));
    ref.onDispose(resetDiscovery);
    ref.onDispose(() => _preferences.dispose());
    return _snapshot();
  }

  void resetDiscovery() {
    _aiServiceStatusGeneration++;
    _aiServiceStatusRefreshFuture = null;
    _modelCatalog.reset();
  }

  void _notifyListeners() {
    if (ref.mounted) state = _snapshot();
  }

  void reportStatus(ConnectivityStatus status) {
    _aiConnectivityStatus = status;
    _notifyListeners();
  }

  bool get _isIdle => _inFlightSaves == 0;

  Future<void> _abortTransient() async {
    _aiServiceStatusGeneration++;
    _aiServiceStatusRefreshFuture = null;
  }

  Future<void> drain() async {
    await _aiConfigSaveQueue;
    await _activeScope.preferences.drainPersonalWrites();
  }

  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    // Keep reloads staged until every workspace participant is ready.
    final staged = AccountAiPreferenceController(const _BoardAiStore());
    final key = scope.scopeKey;
    final epoch = _accountEpoch;
    if (scope.isSignedIn && key != null) {
      await staged.activate((key: key, store: scope.preferences));
    }
    return () {
      if (!ref.mounted || _activeScope != scope || epoch != _accountEpoch) {
        staged.dispose();
        return;
      }
      _preferences.dispose();
      _preferences = staged;
      if (!_aiApiConfig.accountService) return;
      final previous = _aiApiConfig;
      _aiApiConfig = _buildAccountConfig(scope: key);
      if (_aiRunContextChanged(previous, _aiApiConfig)) {
        _hooks.clearRuns(true);
        _hooks.saveHistory();
      }
      _notifyListeners();
    };
  }

  String _resolvedAccountModel() => shared.AiModelPolicy.resolve(
    _preferences.value,
    models:
        _modelCatalog.hasLoadedCatalog &&
            _aiApiConfig.accountService &&
            _aiApiConfig.accountContext == (_preferences.scope?.key ?? '')
        ? _modelCatalog.models.map((item) => item.id)
        : null,
  ).model;

  AiApiConfig _buildAccountConfig({String? scope}) =>
      AiApiConfig.defaultLoomex.copyWith(
        accountContext: scope ?? _accountAiScope ?? '',
        model: _resolvedAccountModel(),
        reasoningEffort: _preferences.value.reasoningEffort,
        responseSpeed: _preferences.value.responseSpeed,
      );

  AiApiConfig get accountServiceConfig => _buildAccountConfig();

  void _reconcileActiveAccountModel() {
    if (!_aiApiConfig.accountService) return;
    final nextModel = _resolvedAccountModel();
    if (_aiApiConfig.model != nextModel) {
      _aiApiConfig = _aiApiConfig.copyWith(model: nextModel);
      _notifyListeners();
    }
  }

  Future<void> _loadAccountPreferencesForScope(String scope) async {
    final current = _preferences;
    final active = _activeScope;
    final store = active.isSignedIn && active.scopeKey == scope
        ? active.preferences
        : _preferencesService.forIdentityScope(scope);
    final epoch = _accountEpoch;
    try {
      await current.activate((key: scope, store: store));
      if (!ref.mounted || epoch != _accountEpoch || current != _preferences) {
        return;
      }
      if (_aiApiConfig.accountService) {
        _aiApiConfig = _buildAccountConfig(scope: scope);
        _notifyListeners();
      }
    } catch (_) {
      // Permit a retry on the next account notification.
      if (ref.mounted && epoch == _accountEpoch && current == _preferences) {
        await current.activate(null);
      }
    }
  }

  Future<void> restore() async {
    var presets = await _preferencesService.loadAiCustomPresets();
    var config = await _preferencesService.loadAiApiConfig();
    if (_isSaveableCustomPreset(config)) {
      presets = _upsertCustomPreset(presets, config);
      await _preferencesService.saveAiCustomPresets(presets);
    }
    if (config.accountService) {
      final active = _activeScope;
      final key = active.scopeKey;
      await _preferences.activate(
        active.isSignedIn && key != null
            ? (key: key, store: active.preferences)
            : null,
      );
      if (!ref.mounted || active != _activeScope) return;
      config = _buildAccountConfig(scope: _accountAiScope);
    }
    _customAiPresets = List.unmodifiable(presets);
    _aiApiConfig = config;
    _aiConnectivityStatus = ConnectivityStatus.unknown(
      !config.isConfigured ? '未配置 AI 服务' : '未检测',
    );
    _notifyListeners();
  }

  void configureAccountAi(String? scope) {
    final previousScope = _accountAiScope;
    final scopeChanged = previousScope != scope;
    if (scopeChanged) {
      _aiServiceStatusGeneration++;
      _aiServiceStatusRefreshFuture = null;
      _accountEpoch++;
      if (_preferences.scope?.key != scope) {
        unawaited(_preferences.activate(null));
      }
    }
    _accountAiScope = scope;
    if (scope != null && !_aiApiConfig.isConfigured) {
      // Supply the login default without overwriting a saved BYOK selection.
      _aiApiConfig = _buildAccountConfig(scope: scope);
    }
    if (_aiApiConfig.accountService &&
        (scopeChanged || _aiApiConfig.accountContext != (scope ?? ''))) {
      _modelCatalog.reset();
      _aiApiConfig = _buildAccountConfig(scope: scope);
      _aiConnectivityStatus = ConnectivityStatus.unknown(
        scope == null ? '请登录后使用默认AI服务' : '等待检查',
      );
    }
    _notifyListeners();
    if (scope != null && _preferences.scope?.key != scope) {
      unawaited(_loadAccountPreferencesForScope(scope));
    }
    if (scope != null && _aiApiConfig.accountService) {
      unawaited(ensureAiModelsLoaded());
    }
  }

  int get accountEpoch => _accountEpoch;
  bool get hasSelectedAiModel => _aiApiConfig.model.trim().isNotEmpty;
  AiModelResolution get selectedAiModelResolution =>
      AiModelPolicy.resolve(_aiApiConfig);
  AiApiConfig get aiApiConfig => _aiApiConfig;
  bool get accountAiAvailable =>
      _accountAiScope != null &&
      !ref.read(workspaceLifecycleProvider).isSwitching;
  List<AiApiConfig> get customAiPresets =>
      List<AiApiConfig>.unmodifiable(_customAiPresets);
  List<AiModel> get availableAiModels => _modelCatalog.models;
  AiModelLoadState get aiModelLoadState => _modelCatalog.state;
  bool get hasLoadedAiModelCatalog => _modelCatalog.hasLoadedCatalog;
  String? get aiModelLoadError => _modelCatalog.error;
  Future<void> saveAiApiConfig(
    AiApiConfig next, {
    bool forNextRun = false,
    bool rememberPreset = true,
  }) async {
    if (ref.read(workspaceMutationsBlockedProvider)) {
      throw StateError('正在准备安装更新，请稍后重试');
    }
    if (next.accountService &&
        next.accountContext.isNotEmpty &&
        next.accountContext != _accountAiScope) {
      throw StateError('AI account changed');
    }
    final epoch = _accountEpoch;
    _inFlightSaves++;
    final write = (_aiConfigSaveQueue ?? Future<void>.value())
        .then(
          (_) => _saveAiApiConfig(
            next,
            epoch: epoch,
            forNextRun: forNextRun,
            rememberPreset: rememberPreset,
          ),
        )
        .whenComplete(() {
          _inFlightSaves--;
        });
    _aiConfigSaveQueue = write.catchError((Object _) {});
    await write;
  }

  Future<void> _saveAiApiConfig(
    AiApiConfig next, {
    required int epoch,
    required bool forNextRun,
    required bool rememberPreset,
  }) async {
    void guard() {
      if (!ref.mounted || epoch != _accountEpoch) {
        throw StateError('AI account changed');
      }
    }

    guard();
    final AiApiConfig previous = _aiApiConfig;
    final String requestedModel = next.model.trim();
    if (next.accountService) {
      final scope = _accountAiScope;
      final bool explicitModel = requestedModel.isNotEmpty;
      // Only the service pointer belongs to device-level storage.
      await _preferencesService.saveAiApiConfig(AiApiConfig.defaultLoomex);
      guard();
      if (scope != null) {
        final current = _preferences;
        final target = current.scope;
        if (target == null || target.key != scope) {
          throw StateError('AI preferences unavailable');
        }
        final preserveModel = !explicitModel && current.value.model.isNotEmpty;
        final prefs = shared.accountPreferencesFromDraft(next.draft);
        await current.save(prefs);
        guard();
        if (current != _preferences) {
          throw StateError('AI preferences reloaded');
        }
        // Empty model is a partial update. Restore the stored selection rather
        // than writing a catalog fallback into the synced preferences.
        if (preserveModel) {
          await current.activate(target);
          guard();
        }
      }
      next = _buildAccountConfig(scope: scope);
      if (explicitModel) {
        next = next.copyWith(model: requestedModel);
      }
    } else {
      next = next.copyWith(accountContext: '');
      // Publish config/clear Run state only after the durable write succeeds.
      await _preferencesService.saveAiApiConfig(next);
      guard();
    }
    ++_aiServiceStatusGeneration;
    _aiServiceStatusRefreshFuture = null;
    final bool runContextChanged = _aiRunContextChanged(previous, next);
    if (!forNextRun) _hooks.invalidate();
    _aiApiConfig = next;
    if (runContextChanged) {
      // A response id, compaction snapshot, and activity timeline belong to
      // one provider/model context. Keep the conversation messages, but do
      // not show or reuse a Run produced by an incompatible endpoint.
      _hooks.clearRuns(forNextRun);
    }
    _aiConnectivityStatus = ConnectivityStatus.unknown(
      !next.isConfigured ? '未配置 AI 服务' : '等待检查',
    );
    if (!AssistantModelCatalog.sameSource(previous, next)) {
      _modelCatalog.reset();
    }
    if (rememberPreset && _isSaveableCustomPreset(next)) {
      final presets = _upsertCustomPreset(_customAiPresets, next);
      try {
        await _preferencesService.saveAiCustomPresets(presets);
        _customAiPresets = List.unmodifiable(presets);
      } catch (error) {
        // The active config is already committed; preset history is secondary.
        debugPrint('[ai] preset history write failed: $error');
      }
    }
    if (runContextChanged) {
      _hooks.saveHistory();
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
      throw ArgumentError.value(model, 'model', 'Invalid AI model identifier');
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
        previous.chatPath.trim() != next.chatPath.trim();
  }

  bool _isSaveableCustomPreset(AiApiConfig config) {
    if (config.accountService || config.normalizedName.isEmpty) return false;
    if (config.providerPreset == AiProviderPreset.custom) {
      return !AiApiConfig.isBuiltInProviderName(config.name);
    }
    return (config.providerPreset == AiProviderPreset.openAi ||
            config.providerPreset == AiProviderPreset.deepSeek) &&
        config.isConfigured;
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

  Future<List<AiModel>> refreshAiModels({AiApiConfig? config}) async {
    final target = config ?? _aiApiConfig;
    final models = await _modelCatalog.refresh(target);
    if (ref.mounted &&
        target.accountService &&
        _aiApiConfig.accountService &&
        AssistantModelCatalog.sameSource(target, _aiApiConfig)) {
      _reconcileActiveAccountModel();
    }
    return models;
  }

  Future<void> ensureAiModelsLoaded() async {
    if (!ref.mounted ||
        ref.read(workspaceLifecycleProvider).isSwitching ||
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
    resetDiscovery();
    _notifyListeners();
  }

  Future<String> testAiApiConfig(AiApiConfig config) async {
    final generation = ++_aiServiceStatusGeneration;
    _aiServiceStatusRefreshFuture = null;
    final result = await _aiService.checkConnection(config);
    if (!ref.mounted || generation != _aiServiceStatusGeneration) {
      throw StateError('AI 设置已更改，请重新检测');
    }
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

  /// Refreshes the AI endpoint without also probing resource sources.
  ///
  /// This is the shared settings boundary for `/models` discovery and the
  /// optional chat-path health check. Platform-specific settings UIs should
  /// call this method instead of rebuilding the provider protocol themselves.
  Future<void> refreshAiServiceStatus({
    void Function(AiServiceCheckStep stage)? onStage,
  }) {
    final Future<void>? active = _aiServiceStatusRefreshFuture;
    if (active != null) {
      return active;
    }
    final int generation = ++_aiServiceStatusGeneration;
    _aiConnectivityStatus = ConnectivityStatus(
      state: ConnectivityState.loading,
      message: copy.localized(
        '正在获取模型列表（/models）',
        'Fetching model list (/models)',
      ),
      checkedAt: DateTime.now(),
    );
    onStage?.call(AiServiceCheckStep.loadingModels);
    _notifyListeners();
    final Future<void> future = _refreshAiServiceStatus(
      generation: generation,
      onStage: onStage,
    );
    _aiServiceStatusRefreshFuture = future;
    future
        .whenComplete(() {
          if (identical(_aiServiceStatusRefreshFuture, future)) {
            _aiServiceStatusRefreshFuture = null;
          }
        })
        .catchError((Object _) {});
    return future;
  }

  Future<void> _refreshAiServiceStatus({
    required int generation,
    void Function(AiServiceCheckStep stage)? onStage,
  }) async {
    final AiApiConfig config = _aiApiConfig;
    if (!config.isConfigured ||
        (config.accountService && !accountAiAvailable)) {
      _modelCatalog.reset();
      _aiConnectivityStatus = ConnectivityStatus(
        state: ConnectivityState.failure,
        message: config.accountService ? '请登录后使用默认AI服务' : '未配置 AI 服务',
        checkedAt: DateTime.now(),
      );
      _notifyListeners();
      return;
    }

    try {
      final List<AiModel> models = await refreshAiModels();
      if (!ref.mounted || generation != _aiServiceStatusGeneration) return;
      if (models.isEmpty) {
        _aiConnectivityStatus = ConnectivityStatus(
          state: ConnectivityState.failure,
          message: copy.aiApiModelsEmpty,
          checkedAt: DateTime.now(),
        );
      } else if (!hasSelectedAiModel) {
        _aiConnectivityStatus = ConnectivityStatus(
          state: ConnectivityState.warning,
          message: copy.localized(
            '接口可用，请选择模型',
            'Endpoint available; select a model',
          ),
          checkedAt: DateTime.now(),
        );
      } else if (!selectedAiModelResolution.isUsable) {
        _aiConnectivityStatus = ConnectivityStatus(
          state: ConnectivityState.failure,
          message: copy.aiApiModelNotAllowed,
          checkedAt: DateTime.now(),
        );
      } else {
        _aiConnectivityStatus = ConnectivityStatus(
          state: ConnectivityState.loading,
          message: copy.localized(
            '正在探测 Chat Completions（不含推理强度和 Fast）',
            'Probing Chat Completions (without effort or Fast)',
          ),
          checkedAt: DateTime.now(),
        );
        onStage?.call(AiServiceCheckStep.probingChat);
        _notifyListeners();
        final AiHealthResult health = await _aiService.checkConnection(
          _aiApiConfig,
        );
        if (!ref.mounted || generation != _aiServiceStatusGeneration) return;
        _aiConnectivityStatus = ConnectivityStatus(
          state: health.success
              ? ConnectivityState.success
              : ConnectivityState.failure,
          message: health.success
              ? copy.localized(
                  'Chat Completions 可连接；推理强度与 Fast 未验证',
                  'Chat Completions connected; effort and Fast unverified',
                )
              : copy.localized(
                  'Chat Completions 探测失败: ${_safeStatusError(health.message)}',
                  'Chat Completions probe failed: ${_safeStatusError(health.message)}',
                ),
          checkedAt: DateTime.now(),
        );
      }
    } catch (error) {
      if (!ref.mounted || generation != _aiServiceStatusGeneration) return;
      _aiConnectivityStatus = ConnectivityStatus(
        state: ConnectivityState.failure,
        message: copy.localized(
          'AI 服务失败: ${_safeStatusError(error)}',
          'AI service failed: ${_safeStatusError(error)}',
        ),
        checkedAt: DateTime.now(),
      );
    }
    if (generation == _aiServiceStatusGeneration) _notifyListeners();
  }

  String _safeStatusError(Object error) {
    final presented = AiErrorPresentation.from(error, language: _language);
    if (presented.code == 'authentication') {
      return (_aiApiConfig.accountService
              ? shared.AiServiceError.accountUnavailable
              : shared.AiServiceError.invalidKey)
          .message(copy.localized);
    }
    return presented.message;
  }
}

final class _AiConfigParticipant implements ScopedWorkParticipant {
  const _AiConfigParticipant(this._owner);
  final AiConfig _owner;
  @override
  String get participantId => 'ai-config';
  @override
  bool get isIdle => _owner._isIdle;
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() => _owner._abortTransient();
  @override
  Future<void> drainLocalWrites() => _owner.drain();
  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) => _owner.readForReload(scope, hint);
}
