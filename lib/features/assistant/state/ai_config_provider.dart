import 'dart:async';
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

enum AiServiceCheckStage { models, chatProbe }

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
  AccountAiPreferences _accountAiPreferences = defaultAccountAiPreferences;
  String? _loadedPreferencesScopeKey;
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
    if (!scope.isSignedIn) {
      return () {
        if (!ref.mounted || ref.read(activeAccountScopeProvider) != scope) {
          return;
        }
        _accountAiPreferences = defaultAccountAiPreferences;
        _loadedPreferencesScopeKey = null;
        if (_aiApiConfig.accountService) {
          _aiApiConfig = _buildAccountConfig(scope: null);
          _notifyListeners();
        }
      };
    }
    final loaded = await scope.preferences.loadAccountAiPreferences().timeout(
      const Duration(seconds: 8),
    );
    return () {
      if (!ref.mounted || ref.read(activeAccountScopeProvider) != scope) {
        return;
      }
      _accountAiPreferences = loaded;
      _loadedPreferencesScopeKey = scope.scopeKey;
      if (_aiApiConfig.accountService) {
        final previous = _aiApiConfig;
        final updated = _buildAccountConfig(
          scope: _accountAiScope ?? scope.scopeKey,
        );
        _aiApiConfig = updated;
        if (_aiRunContextChanged(previous, updated)) {
          _hooks.clearRuns(true);
          _hooks.saveHistory();
        }
        _notifyListeners();
      }
    };
  }

  String _resolvedAccountModel() {
    final preferred = _accountAiPreferences.model.trim();
    if (_modelCatalog.hasLoadedCatalog) {
      if (_modelCatalog.models.isEmpty) return '';
      if (preferred.isNotEmpty &&
          _modelCatalog.models.any((item) => item.id == preferred)) {
        return preferred;
      }
      return _modelCatalog.models.first.id;
    }
    return preferred;
  }

  AiApiConfig _buildAccountConfig({String? scope}) =>
      AiApiConfig.defaultLoomex.copyWith(
        accountContext: scope ?? _accountAiScope ?? '',
        model: _resolvedAccountModel(),
        reasoningEffort: _accountAiPreferences.reasoningEffort,
        responseSpeed: _accountAiPreferences.responseSpeed,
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

  PreferencesService? _accountPreferencesFor(String? scope) {
    final active = _activeScope;
    if (active.isSignedIn && (scope == null || active.scopeKey == scope)) {
      return active.preferences;
    }
    if (scope != null) {
      return _preferencesService.forIdentityScope(scope);
    }
    return null;
  }

  Future<void> _loadAccountPreferencesForScope(String scope) async {
    final prefs = _accountPreferencesFor(scope);
    if (prefs == null) return;
    try {
      final loaded = await prefs.loadAccountAiPreferences();
      if (!ref.mounted || _accountAiScope != scope) return;
      _accountAiPreferences = loaded;
      _loadedPreferencesScopeKey = scope;
      if (_aiApiConfig.accountService) {
        _aiApiConfig = _buildAccountConfig(scope: scope);
        _notifyListeners();
      }
    } catch (_) {
      // Keep defaults when preference storage cannot be read.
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
      if (_activeScope.isSignedIn) {
        _accountAiPreferences = await _activeScope.preferences
            .loadAccountAiPreferences();
        _loadedPreferencesScopeKey = _activeScope.scopeKey;
      } else {
        _accountAiPreferences = defaultAccountAiPreferences;
        _loadedPreferencesScopeKey = null;
      }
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
      if (_loadedPreferencesScopeKey != scope) {
        _accountAiPreferences = defaultAccountAiPreferences;
        _loadedPreferencesScopeKey = null;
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
    if (scope != null && _loadedPreferencesScopeKey != scope) {
      unawaited(_loadAccountPreferencesForScope(scope));
    }
    if (scope != null && _aiApiConfig.accountService) {
      unawaited(ensureAiModelsLoaded());
    }
  }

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
    _inFlightSaves++;
    final write = (_aiConfigSaveQueue ?? Future<void>.value())
        .then(
          (_) => _saveAiApiConfig(
            next,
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
    required bool forNextRun,
    required bool rememberPreset,
  }) async {
    final AiApiConfig previous = _aiApiConfig;
    final String requestedModel = next.model.trim();
    if (next.accountService) {
      final scope = _accountAiScope;
      final bool explicitModel = requestedModel.isNotEmpty;
      final AccountAiPreferences nextPrefs = (
        model: explicitModel ? requestedModel : _accountAiPreferences.model,
        reasoningEffort: next.reasoningEffort,
        responseSpeed: next.responseSpeed,
      );
      final AiApiConfig pointer = AiApiConfig.defaultLoomex.copyWith(
        model: '',
        baseUrl: '',
        apiKey: '',
      );
      // Persist pointer without leaking account-specific model into device key.
      await _preferencesService.saveAiApiConfig(pointer);
      final accountPrefs = _accountPreferencesFor(scope);
      if (accountPrefs != null) {
        await accountPrefs.saveAccountAiPreferences(
          nextPrefs,
          includeModel: explicitModel,
        );
        _accountAiPreferences = nextPrefs;
        _loadedPreferencesScopeKey = scope;
      }
      next = _buildAccountConfig(scope: scope);
      if (explicitModel) {
        next = next.copyWith(model: requestedModel);
      }
    } else {
      next = next.copyWith(accountContext: '');
      // Publish config/clear Run state only after the durable write succeeds.
      await _preferencesService.saveAiApiConfig(next);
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
    void Function(AiServiceCheckStage stage)? onStage,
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
    onStage?.call(AiServiceCheckStage.models);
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
    void Function(AiServiceCheckStage stage)? onStage,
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
          message:
              selectedAiModelResolution.issue == AiModelIssue.unsupportedEffort
              ? copy.aiApiReasoningUnsupported
              : copy.aiApiModelNotAllowed,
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
        onStage?.call(AiServiceCheckStage.chatProbe);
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
    return AiErrorPresentation.from(error, language: _language).message;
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
