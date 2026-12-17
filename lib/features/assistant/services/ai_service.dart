import 'package:app_ai_assistant/model_access.dart';

import '../models/ai_api_config.dart';
import '../models/ai_answer_mode.dart';
import '../models/ai_run.dart';
import '../../library/models/asset_source_config.dart';
import '../../../core/localization/app_language.dart';
import '../models/board_game_ai_answer.dart';
import '../models/chat_message.dart';
import '../../games/models/game_info.dart';
import '../models/rule_citation.dart';
import '../../library/services/remote_asset_service.dart';

/// A normalized application-level update from a streaming board-game answer.
///
/// [delta] is safe to append to the assistant draft. [answer] is populated on
/// the terminal event so the controller can persist provenance and evidence.
class BoardGameAiStreamEvent {
  const BoardGameAiStreamEvent({
    this.delta = '',
    this.answer,
    this.isDone = false,
    this.replaceDraft = false,
    this.status,
    this.statusDetail,
    this.citations = const <RuleCitation>[],
    this.runEvent,
    this.runResult,
    this.errorMessage,
    this.isFailure = false,
  });

  final String delta;
  final BoardGameAiAnswer? answer;
  final bool isDone;

  /// When true, [answer] replaces any accumulated draft text (for example
  /// after `AgUiRecovered`) instead of appending to existing partial deltas.
  final bool replaceDraft;
  final String? status, statusDetail;
  final List<RuleCitation> citations;
  final AiRunEvent? runEvent;

  /// The complete normalized run outcome, available on terminal events.
  ///
  /// Keeping this beside [runEvent] lets the controller render a readable
  /// failure summary from confirmed stage results without exposing provider
  /// payloads or rebuilding state from a single error string.
  final AiRunResult? runResult;
  final String? errorMessage;
  final bool isFailure;
}

abstract class AiService {
  Future<List<AiModel>> listModels(AiApiConfig config);

  Future<BoardGameAiAnswer> generateReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
  });

  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  });

  Future<AiHealthResult> checkConnection(AiApiConfig config);

  void dispose();
}

/// Optional provider-owned context reset for a cleared conversation.
abstract interface class AiConversationContextReset {
  Future<void> resetConversationContext({
    required String conversationId,
    required GameInfo game,
    required bool useGlobalMode,
  });
}
