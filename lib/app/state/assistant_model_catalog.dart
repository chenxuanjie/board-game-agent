import 'package:app_ai_assistant/model_access.dart';
import 'package:app_ai_assistant_services/app_ai_assistant_services.dart';

import '../../features/assistant/models/ai_api_config.dart';
import '../../features/assistant/models/ai_model_policy.dart';

enum AiModelLoadState { idle, loading, success, empty, failure }

typedef _Source = (String, String, String, String, bool);

/// Discovery never changes the user's configured model or active run.
final class AssistantModelCatalog {
  AssistantModelCatalog({
    required this.fetch,
    required this.presentError,
    required this.changed,
  });

  final Future<List<AiModel>> Function(AiApiConfig) fetch;
  final String Function(Object) presentError;
  final void Function() changed;
  final _requests = AssistantModelLoader<_Source, List<AiModel>>();
  List<AiModel> _models = const [];
  List<AiModel> get models => _models;
  AiModelLoadState _state = AiModelLoadState.idle;
  AiModelLoadState get state => _state;
  bool _catalogLoaded = false;
  bool get hasLoadedCatalog => _catalogLoaded;
  String? _error;
  String? get error => _error;

  static _Source _source(AiApiConfig config) => (
    config.clientBaseUrl.trim(),
    config.clientApiKey.trim(),
    config.apiKeyHeader.trim().toLowerCase(),
    config.accountContext,
    config.accountService,
  );

  static bool sameSource(AiApiConfig a, AiApiConfig b) =>
      _source(a) == _source(b);

  void reset({bool loomex = false}) {
    _requests.invalidate();
    _models = loomex
        ? const [AiModel(id: AiApiConfig.defaultLoomexModel, ownedBy: 'loomex')]
        : const [];
    _catalogLoaded = false;
    _state = AiModelLoadState.idle;
    _error = null;
  }

  Future<List<AiModel>> refresh(AiApiConfig config) =>
      _requests.load(_source(config), (current) async {
        _state = AiModelLoadState.loading;
        _error = null;
        changed();
        try {
          final result = await fetch(config);
          if (!current()) return result;
          _models = List.unmodifiable(
            result.where((item) => AiModelPolicy.allowsModel(item.id)),
          );
          _catalogLoaded = true;
          _state = _models.isEmpty
              ? AiModelLoadState.empty
              : AiModelLoadState.success;
          changed();
          return _models;
        } catch (error) {
          if (current()) {
            if (!config.accountService && !_catalogLoaded) _models = const [];
            _state =
                error is AiProtocolException &&
                    error.message.toLowerCase().contains('empty model list')
                ? AiModelLoadState.empty
                : AiModelLoadState.failure;
            _error = presentError(error);
            changed();
          }
          rethrow;
        }
      });
}
