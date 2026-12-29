import 'package:app_ai_assistant/app_ai_assistant.dart'
    show defaultAccountAiService, AiServiceCheckState;
import 'package:app_ai_assistant/model_access.dart';
import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/state/ai_config_provider.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/desktop_ai_settings_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/riverpod_test_harness.dart';

class _FakeAiService implements AiService {
  List<AiModel> models = const <AiModel>[];
  final List<AiApiConfig> checked = <AiApiConfig>[];

  @override
  Future<List<AiModel>> listModels(AiApiConfig config) async => models;

  @override
  Future<AiHealthResult> checkConnection(AiApiConfig config) async {
    checked.add(config);
    return const AiHealthResult(
      success: true,
      message: 'ok',
      latency: Duration.zero,
    );
  }

  @override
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
  }) => throw UnimplementedError();

  @override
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
  }) => throw UnimplementedError();

  @override
  void dispose() {}
}

class _InMemoryAccountPreferences extends PreferencesService {
  _InMemoryAccountPreferences(String userId) : super(identityUserId: userId);

  AccountAiPreferences stored = defaultAccountAiPreferences;
  int saveCount = 0;

  @override
  Future<AccountAiPreferences> loadAccountAiPreferences() async => stored;

  @override
  Future<void> saveAccountAiPreferences(
    AccountAiPreferences next, {
    bool includeModel = true,
  }) async {
    saveCount++;
    stored = (
      model: includeModel ? next.model.trim() : stored.model,
      reasoningEffort: next.reasoningEffort,
      responseSpeed: next.responseSpeed,
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'default AI service auto-selects first model without writing spurious cloud preference, isolates per account, and falls back when retired',
    () async {
      final aiService = _FakeAiService()
        ..models = const <AiModel>[
          AiModel(id: 'gpt-first'),
          AiModel(id: 'gpt-second'),
        ];
      final devicePrefs = PreferencesService();
      final alicePrefs = _InMemoryAccountPreferences('scope-alice');
      final bobPrefs = _InMemoryAccountPreferences('scope-bob');
      final container = createTestProviderContainer(
        overrides: [
          initialAccountScopeProvider.overrideWithValue(
            ActiveAccountScope.guest(
              preferences: devicePrefs,
              conversationStore: const ConversationStore(),
            ),
          ),
          aiConfigHooksProvider.overrideWithValue((
            service: aiService,
            invalidate: () {},
            clearRuns: (_) {},
            saveHistory: () {},
          )),
        ],
      );
      final coordinator = container.read(workspaceLifecycleProvider.notifier);
      final ai = container.read(aiConfigProvider.notifier);
      await ai.restore();

      Future<void> switchTo(String userId, PreferencesService prefs) async {
        await coordinator.switchScope(
          targetUserId: userId,
          targetScopeKey: 'scope-$userId',
          openNextScope: (epoch) async => ActiveAccountScope(
            epoch: epoch,
            userId: userId,
            scopeKey: 'scope-$userId',
            preferences: prefs,
            conversationStore: ConversationStore(
              identityUserId: 'scope-$userId',
            ),
          ),
          activateScope: (scope) async {
            final commit = await ai.readForReload(
              scope,
              const ScopeReloadHint(),
            );
            commit();
          },
        );
        ai.configureAccountAi('scope-$userId');
      }

      // Alice signs in with no saved preference -> falls back to first model
      // in memory without writing a spurious cloud preference mutation.
      await switchTo('alice', alicePrefs);
      await ai.refreshAiModels();
      expect(ai.aiApiConfig.accountService, isTrue);
      expect(ai.aiApiConfig.name, '默认AI服务');
      expect(ai.aiApiConfig.baseUrl, isEmpty);
      expect(ai.aiApiConfig.model, 'gpt-first');
      expect(alicePrefs.saveCount, 0);

      // Alice picks gpt-second -> persisted to Alice's account store only.
      await ai.setAiModel('gpt-second');
      await ai.setAiReasoningEffort(AiReasoningEffort.high);
      expect(alicePrefs.stored.model, 'gpt-second');
      expect(alicePrefs.stored.reasoningEffort, AiReasoningEffort.high);
      expect((await devicePrefs.loadAiApiConfig()).model, isEmpty);

      final aliceDraft = ai.aiApiConfig;
      await ai.saveAiApiConfig(aliceDraft.copyWith(model: ''));
      expect(ai.aiApiConfig.model, 'gpt-second');
      expect(alicePrefs.stored.model, 'gpt-second');

      // Switching to Bob does not leak Alice's preferred model.
      await switchTo('bob', bobPrefs);
      await ai.refreshAiModels();
      expect(ai.aiApiConfig.model, 'gpt-first');
      expect(ai.aiApiConfig.reasoningEffort, AiReasoningEffort.low);
      expect(bobPrefs.saveCount, 0);

      await expectLater(ai.saveAiApiConfig(aliceDraft), throwsStateError);
      expect(bobPrefs.saveCount, 0);
      expect(ai.aiApiConfig.model, 'gpt-first');

      // Remote sync updates Bob's preferred model on another device.
      bobPrefs.stored = (
        model: 'gpt-second',
        reasoningEffort: AiReasoningEffort.medium,
        responseSpeed: AiResponseSpeed.fast,
      );
      await coordinator.reloadIfIdle();
      expect(ai.aiApiConfig.model, 'gpt-second');
      expect(ai.aiApiConfig.reasoningEffort, AiReasoningEffort.medium);
      expect(ai.aiApiConfig.responseSpeed, AiResponseSpeed.fast);

      // Saving a BYOK provider does not overwrite Bob's cloud preference.
      final bobSavesBeforeByok = bobPrefs.saveCount;
      await ai.saveAiApiConfig(
        const AiApiConfig(
          name: 'My Relay',
          baseUrl: 'https://relay.example/v1',
          apiKey: 'secret-byok-key',
          model: 'relay-model',
          apiKeyHeader: 'Authorization',
        ),
      );
      expect(bobPrefs.saveCount, bobSavesBeforeByok);
      expect(bobPrefs.stored.model, 'gpt-second');

      // Switching back to Alice restores Alice's preference; if gpt-second is
      // retired from /models, active model falls back to the new first model
      // without erasing Alice's stored preference.
      aiService.models = const <AiModel>[AiModel(id: 'gpt-third')];
      await switchTo('alice', alicePrefs);
      expect(ai.aiApiConfig.accountService, isFalse);
      await ai.saveAiApiConfig(ai.accountServiceConfig);
      expect(ai.aiApiConfig.model, 'gpt-second');
      await ai.refreshAiModels();
      expect(ai.aiApiConfig.model, 'gpt-third');
      expect(alicePrefs.stored.model, 'gpt-second');
    },
  );

  test(
    'DesktopAiSettingsService allows saving default AI service with empty URL and key',
    () async {
      final aiService = _FakeAiService()
        ..models = const <AiModel>[AiModel(id: 'gpt-first')];
      final container = createTestProviderContainer(
        overrides: [
          aiConfigHooksProvider.overrideWithValue((
            service: aiService,
            invalidate: () {},
            clearRuns: (_) {},
            saveHistory: () {},
          )),
        ],
      );
      final ai = container.read(aiConfigProvider.notifier);
      ai.configureAccountAi('scope-user');
      final service = DesktopAiSettingsService(ai);
      final result = await service.saveAndCheck(defaultAccountAiService);
      expect(result.state, AiServiceCheckState.ready);
      expect(result.draft.baseUrl, isEmpty);
      expect(result.draft.apiKey, isEmpty);
      expect(result.draft.model, 'gpt-first');
      expect(aiService.checked.single.model, 'gpt-first');
    },
  );
}
