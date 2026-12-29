import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AiServiceCheckState,
        AiServiceCheckResult,
        AiServiceSettingsDraft,
        AiServiceCheckStep,
        accountAiProvider;
import '../../../core/localization/app_copy.dart';
import '../../../core/models/connectivity_status.dart';
import '../../assistant/models/ai_api_config.dart';
import '../../assistant/state/ai_config_provider.dart';

/// Desktop-specific orchestration for the compact AI settings card.
///
/// The mobile settings sheet and the desktop card intentionally keep separate
/// presentation flows. Both call the same workspace API boundary, so
/// persistence, model discovery, connectivity state, and active-run isolation
/// remain consistent across platforms.
class DesktopAiSettingsService {
  const DesktopAiSettingsService(this.aiSettings);

  final AiConfig aiSettings;

  Future<AiServiceCheckResult> saveAndCheck(
    AiServiceSettingsDraft draft, [
    void Function(AiServiceCheckStep step)? onProgress,
  ]) async {
    final AppCopy copy = aiSettings.copy;
    final String provider = draft.name.trim();
    final String baseUrl = draft.baseUrl.trim();
    final String apiKey = draft.apiKey.trim();

    if (provider.isEmpty) {
      throw DesktopAiSettingsException(
        copy.localized('请输入供应商名称。', 'Enter a provider name.'),
      );
    }
    if (draft.provider != accountAiProvider) {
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

    final AiApiConfig config = AiApiConfig.fromDraft(draft);
    onProgress?.call(AiServiceCheckStep.saving);
    await aiSettings.saveAiApiConfig(config);
    await aiSettings.refreshAiServiceStatus(onStage: onProgress);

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

    return (
      draft: aiSettings.aiApiConfig.draft,
      state: connected
          ? AiServiceCheckState.ready
          : succeeded
          ? AiServiceCheckState.selectModel
          : AiServiceCheckState.failed,
      message: message,
      models: [for (final model in aiSettings.availableAiModels) model.id],
    );
  }
}

class DesktopAiSettingsException implements Exception {
  const DesktopAiSettingsException(this.message);

  final String message;

  @override
  String toString() => message;
}
