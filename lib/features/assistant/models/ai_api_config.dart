import 'dart:convert';

import 'package:app_ai_assistant/ai_service.dart';

export 'package:app_ai_assistant/ai_service.dart'
    show
        AccountAiPreferences,
        AiReasoningEffort,
        AiResponseSpeed,
        defaultAccountAiPreferences;

enum AiProviderPreset { loomex, openAi, deepSeek, custom }

const selectableAiSpeeds = [AiResponseSpeed.standard, AiResponseSpeed.fast];

class AiApiConfig {
  const AiApiConfig({
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    required this.apiKeyHeader,
    this.chatPath = '/chat/completions',
    this.reasoningEffort = AiReasoningEffort.automatic,
    this.responseSpeed = AiResponseSpeed.standard,
    this.accountService = false,
    this.accountContext = '',
  });

  final String name;
  final String baseUrl;
  final String apiKey;
  final String model;
  final String apiKeyHeader;
  final String chatPath;
  final AiReasoningEffort reasoningEffort;
  final AiResponseSpeed responseSpeed;
  final bool accountService;
  // Runtime account namespace, never a provider key and never exported.
  final String accountContext;
  bool get isConfigured =>
      accountService || (baseUrl.trim().isNotEmpty && apiKey.trim().isNotEmpty);
  static const accountTransportOrigin = 'https://loomex.account.invalid';
  String get clientBaseUrl =>
      accountService ? '$accountTransportOrigin/v1' : baseUrl;
  String get clientApiKey => accountService ? 'account-session' : apiKey;

  static final defaultLoomex = AiApiConfig.fromDraft(defaultAccountAiService);

  factory AiApiConfig.fromDraft(AiServiceSettingsDraft draft) {
    final managed = draft.provider == accountAiProvider;
    return AiApiConfig(
      name: managed ? defaultAccountAiService.name : draft.name.trim(),
      baseUrl: managed ? '' : draft.baseUrl.trim(),
      apiKey: managed ? '' : draft.apiKey.trim(),
      model: draft.model.trim(),
      apiKeyHeader: 'Authorization',
      reasoningEffort: AiReasoningEffort.fromStored(draft.effort),
      responseSpeed: AiResponseSpeed.fromStored(draft.tier),
      accountService: managed,
    );
  }

  String get providerId => switch (providerPreset) {
    AiProviderPreset.loomex => accountAiProvider,
    AiProviderPreset.openAi => 'builtin:openai',
    AiProviderPreset.deepSeek => 'builtin:deepseek',
    AiProviderPreset.custom =>
      normalizedName.isEmpty || isBuiltInProviderName(name)
          ? newAiProvider
          : 'custom:$normalizedName',
  };

  AiServiceSettingsDraft get draft => (
    provider: providerId,
    name: name,
    baseUrl: accountService ? '' : baseUrl,
    apiKey: accountService ? '' : apiKey,
    model: model,
    effort: reasoningEffort.requestValue,
    tier: responseSpeed.serviceTier ?? 'default',
  );

  /// A stable comparison key used for custom supplier presets.
  ///
  /// Supplier names are the user-facing identity of a saved custom preset;
  /// casing and surrounding whitespace must not create duplicate entries.
  String get normalizedName => name.trim().toLowerCase();

  static final defaultOpenAi = AiApiConfig.fromDraft(
    defaultAiServicePresets.firstWhere(
      (item) => item.provider == 'builtin:openai',
    ),
  );
  static final defaultDeepSeek = AiApiConfig.fromDraft(
    defaultAiServicePresets.firstWhere(
      (item) => item.provider == 'builtin:deepseek',
    ),
  );

  static const AiApiConfig defaultCustom = AiApiConfig(
    name: 'Custom OpenAI-compatible',
    baseUrl: '',
    apiKey: '',
    model: '',
    apiKeyHeader: 'Authorization',
    chatPath: '/chat/completions',
  );

  AiApiConfig copyWith({
    String? name,
    String? baseUrl,
    String? apiKey,
    String? model,
    String? apiKeyHeader,
    String? chatPath,
    AiReasoningEffort? reasoningEffort,
    AiResponseSpeed? responseSpeed,
    bool? accountService,
    String? accountContext,
  }) {
    return AiApiConfig(
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      apiKeyHeader: apiKeyHeader ?? this.apiKeyHeader,
      chatPath: chatPath ?? this.chatPath,
      reasoningEffort: reasoningEffort ?? this.reasoningEffort,
      responseSpeed: responseSpeed ?? this.responseSpeed,
      accountService: accountService ?? this.accountService,
      accountContext: accountContext ?? this.accountContext,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'name': name,
      'baseUrl': accountService ? '' : baseUrl,
      'apiKey': accountService ? '' : apiKey,
      'serviceMode': accountService ? 'account' : 'byok',
      'model': model,
      'apiKeyHeader': apiKeyHeader,
      'chatPath': chatPath,
      'reasoningEffort': reasoningEffort.name,
      'responseSpeed': responseSpeed.name,
    };
  }

  String toJson() => jsonEncode(toMap());

  static List<AiApiConfig> decodeList(String? source) {
    if (source == null || source.trim().isEmpty) {
      return const <AiApiConfig>[];
    }

    try {
      final Object? decoded = jsonDecode(source);
      if (decoded is! List<Object?>) {
        return const <AiApiConfig>[];
      }
      final Set<String> seenNames = <String>{};
      final List<AiApiConfig> result = <AiApiConfig>[];
      for (final Object? item in decoded) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        final AiApiConfig config = AiApiConfig.fromJson(jsonEncode(item));
        final bool isConfiguredBuiltIn =
            (config.providerPreset == AiProviderPreset.openAi ||
                config.providerPreset == AiProviderPreset.deepSeek) &&
            config.isConfigured;
        if ((config.providerPreset != AiProviderPreset.custom &&
                !isConfiguredBuiltIn) ||
            config.accountService ||
            config.normalizedName.isEmpty ||
            !seenNames.add(config.normalizedName)) {
          continue;
        }
        result.add(config);
      }
      return List<AiApiConfig>.unmodifiable(result);
    } catch (_) {
      return const <AiApiConfig>[];
    }
  }

  static String encodeList(Iterable<AiApiConfig> configs) {
    return jsonEncode(
      configs
          .map((AiApiConfig config) => config.toMap())
          .toList(growable: false),
    );
  }

  static bool isBuiltInProviderName(String value) {
    final String normalized = value.trim().toLowerCase();
    return normalized == defaultOpenAi.name.toLowerCase() ||
        normalized == defaultLoomex.name.toLowerCase() ||
        normalized == 'loomex' ||
        normalized == 'default ai service' ||
        normalized == defaultDeepSeek.name.toLowerCase() ||
        normalized == defaultCustom.name.toLowerCase();
  }

  AiProviderPreset get providerPreset => detectAiProviderPreset(this);

  static AiApiConfig fromJson(String? source) {
    if (source == null || source.trim().isEmpty) {
      return defaultOpenAi;
    }

    try {
      final Map<String, dynamic> json =
          jsonDecode(source) as Map<String, dynamic>;
      if (json['serviceMode'] == 'account') {
        return defaultLoomex.copyWith(
          model: (json['model'] as String?)?.trim() ?? '',
          reasoningEffort: AiReasoningEffort.fromStored(
            (json['reasoningEffort'] as String?) ??
                defaultLoomex.reasoningEffort.name,
          ),
          responseSpeed: AiResponseSpeed.fromStored(
            json['responseSpeed'] as String?,
          ),
        );
      }
      final String baseUrl =
          (json['baseUrl'] as String?)?.trim().isNotEmpty == true
          ? json['baseUrl'] as String
          : defaultOpenAi.baseUrl;
      if (_isRemovedMimoBaseUrl(baseUrl)) {
        return defaultOpenAi;
      }
      final AiApiConfig providerTemplate = detectAiProviderPreset(
        AiApiConfig(
          name: defaultOpenAi.name,
          baseUrl: baseUrl,
          apiKey: '',
          model: defaultOpenAi.model,
          apiKeyHeader: defaultOpenAi.apiKeyHeader,
        ),
      ).template;
      final String? storedModel = (json['model'] as String?)?.trim();
      final bool hasRemovedMimoModel = _isRemovedMimoModel(storedModel);
      return AiApiConfig(
        name: (json['name'] as String?)?.trim().isNotEmpty == true
            ? json['name'] as String
            : providerTemplate.name,
        baseUrl: baseUrl,
        apiKey: (json['apiKey'] as String?) ?? defaultOpenAi.apiKey,
        model:
            storedModel != null &&
                storedModel.isNotEmpty &&
                !hasRemovedMimoModel
            ? storedModel
            : providerTemplate.model,
        apiKeyHeader: providerTemplate.apiKeyHeader,
        chatPath: providerTemplate.chatPath,
        reasoningEffort: AiReasoningEffort.fromStored(
          json['reasoningEffort'] as String?,
        ),
        responseSpeed: AiResponseSpeed.fromStored(
          json['responseSpeed'] as String? ?? json['serviceTier'] as String?,
        ),
      );
    } catch (_) {
      return defaultOpenAi;
    }
  }
}

extension AiProviderPresetX on AiProviderPreset {
  AiApiConfig get template {
    switch (this) {
      case AiProviderPreset.loomex:
        return AiApiConfig.defaultLoomex;
      case AiProviderPreset.openAi:
        return AiApiConfig.defaultOpenAi;
      case AiProviderPreset.deepSeek:
        return AiApiConfig.defaultDeepSeek;
      case AiProviderPreset.custom:
        return AiApiConfig.defaultCustom;
    }
  }
}

bool _isRemovedMimoBaseUrl(String value) {
  final String normalized = value.trim().toLowerCase();
  return normalized.contains('xiaomimimo.com');
}

bool _isRemovedMimoModel(String? value) {
  return value?.trim().toLowerCase().startsWith('mimo-') == true;
}

AiProviderPreset detectAiProviderPreset(AiApiConfig config) {
  if (config.accountService) return AiProviderPreset.loomex;
  final String baseUrl = config.baseUrl.trim().toLowerCase();
  if (baseUrl.contains('api.openai.com')) {
    return AiProviderPreset.openAi;
  }
  if (baseUrl.contains('api.deepseek.com')) {
    return AiProviderPreset.deepSeek;
  }
  return AiProviderPreset.custom;
}
