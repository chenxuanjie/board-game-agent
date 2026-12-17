import '../../../core/localization/app_copy.dart';
import '../../../core/models/connectivity_status.dart';
import '../../assistant/models/ai_api_config.dart';
import '../../assistant/state/ai_config_provider.dart';

class DesktopAiSettingsDraft {
  const DesktopAiSettingsDraft({
    required this.provider,
    required this.model,
    required this.apiKey,
    required this.baseUrl,
    this.reasoningEffort = AiReasoningEffort.automatic,
    this.responseSpeed = AiResponseSpeed.standard,
    this.accountService = false,
  });

  final String provider;
  final String model;
  final String apiKey;
  final String baseUrl;
  final AiReasoningEffort reasoningEffort;
  final AiResponseSpeed responseSpeed;
  final bool accountService;

  AiApiConfig mergeWith(AiApiConfig current) => current.copyWith(
    name: provider.trim(),
    model: model.trim(),
    apiKey: accountService ? '' : apiKey.trim(),
    baseUrl: accountService ? '' : baseUrl.trim(),
    reasoningEffort: reasoningEffort,
    responseSpeed: responseSpeed,
    accountService: accountService,
    accountContext: accountService ? current.accountContext : '',
  );
}

enum DesktopAiCheckStep { saving, loadingModels, probingChat }

class DesktopAiSettingsResult {
  const DesktopAiSettingsResult({
    required this.config,
    required this.connected,
    required this.succeeded,
    required this.message,
    required this.modelCount,
  });

  final AiApiConfig config;
  final bool connected;
  final bool succeeded;
  final String message;
  final int modelCount;
}

/// Desktop-specific orchestration for the compact AI settings card.
///
/// The mobile settings sheet and the desktop card intentionally keep separate
/// presentation flows. Both call the same the workspace API boundary, so
/// persistence, model discovery, connectivity state, and active-run isolation
/// remain consistent across platforms.
class DesktopAiSettingsService {
  const DesktopAiSettingsService(this.aiSettings);

  final AiConfig aiSettings;

  Future<DesktopAiSettingsResult> saveAndCheck(
    DesktopAiSettingsDraft draft, {
    void Function(DesktopAiCheckStep step)? onProgress,
  }) async {
    final AppCopy copy = aiSettings.copy;
    final String provider = draft.provider.trim();
    final String baseUrl = draft.baseUrl.trim();
    final String apiKey = draft.apiKey.trim();

    if (provider.isEmpty) {
      throw DesktopAiSettingsException(
        copy.localized('请输入供应商名称。', 'Enter a provider name.'),
      );
    }
    if (!draft.accountService) {
      final Uri? endpoint = Uri.tryParse(baseUrl);
      if (endpoint == null ||
          !endpoint.hasScheme ||
          !endpoint.hasAuthority ||
          (endpoint.scheme != 'http' && endpoint.scheme != 'https')) {
        throw DesktopAiSettingsException(
          copy.localized(
            '请输入有效的 HTTP 或 HTTPS 接口地址。',
            'Enter a valid HTTP or HTTPS base URL.',
          ),
        );
      }
      if (apiKey.isEmpty) {
        throw DesktopAiSettingsException(
          copy.localized('请输入 API Key。', 'Enter an API key.'),
        );
      }
    }

    final AiApiConfig config = draft.mergeWith(aiSettings.aiApiConfig);
    onProgress?.call(DesktopAiCheckStep.saving);
    await aiSettings.saveAiApiConfig(config);
    await aiSettings.refreshAiServiceStatus(
      onStage: (AiServiceCheckStage stage) => onProgress?.call(switch (stage) {
        AiServiceCheckStage.models => DesktopAiCheckStep.loadingModels,
        AiServiceCheckStage.chatProbe => DesktopAiCheckStep.probingChat,
      }),
    );

    final bool connected =
        aiSettings.aiConnectivityStatus.state == ConnectivityState.success;
    final bool succeeded =
        connected ||
        aiSettings.aiConnectivityStatus.state == ConnectivityState.warning;
    final int modelCount = aiSettings.availableAiModels.length;
    final String message;
    if (connected) {
      message = copy.localized(
        '已保存；获取 $modelCount 个模型，Chat Completions 探测通过。推理强度与 Fast 尚未验证。',
        'Saved; $modelCount models found and Chat Completions probe passed. Effort and Fast are unverified.',
      );
    } else if (aiSettings.aiConnectivityStatus.state ==
            ConnectivityState.warning &&
        modelCount > 0) {
      message = copy.localized(
        '配置已保存，已从 /models 获取 $modelCount 个模型，请选择模型。',
        'Saved. $modelCount models loaded from /models; select a model.',
      );
    } else {
      message = copy.localized(
        '配置已保存；${aiSettings.aiConnectivityStatus.message}',
        'Configuration saved; ${aiSettings.aiConnectivityStatus.message}',
      );
    }

    return DesktopAiSettingsResult(
      config: aiSettings.aiApiConfig,
      connected: connected,
      succeeded: succeeded,
      message: message,
      modelCount: modelCount,
    );
  }
}

class DesktopAiSettingsException implements Exception {
  const DesktopAiSettingsException(this.message);

  final String message;

  @override
  String toString() => message;
}
