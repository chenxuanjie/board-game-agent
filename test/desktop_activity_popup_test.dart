import 'package:app_ai_assistant/model_access.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/answer_source.dart';
import 'package:board_game_agent/features/assistant/models/board_game_ai_answer.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/theme.dart';
import 'package:board_game_agent/ui/desktop/workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/asset_fakes.dart';
import 'support/catalog_fixture.dart';
import 'support/workspace_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Noto Sans SC',
    )..addFont(rootBundle.load('assets/fonts/NotoSansSC-Variable.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets('activity popup keeps empty state and adapts to window width', (
    WidgetTester tester,
  ) async {
    final ProviderContainer controller = await _createController();
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final MapEntry<Size, double> testCase in <MapEntry<Size, double>>[
      const MapEntry<Size, double>(Size(1440, 900), 340),
      const MapEntry<Size, double>(Size(823, 900), 300),
      const MapEntry<Size, double>(Size(640, 480), 300),
    ]) {
      final Size size = testCase.key;
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(_buildApp(controller));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('account-menu-button')),
        findsOneWidget,
        reason: 'size=$size',
      );
      await tester.tap(find.byKey(const ValueKey('account-menu-button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('account-menu-notifications')),
      );
      await tester.pumpAndSettle();

      final Finder panel = find.byKey(
        const ValueKey<String>('desktop-activity-popup'),
      );
      expect(panel, findsOneWidget, reason: 'size=$size');
      expect(
        find.descendant(of: panel, matching: find.text('暂无消息')),
        findsOneWidget,
        reason: 'size=$size',
      );
      expect(
        find.descendant(of: panel, matching: find.text('刷新服务状态')),
        findsNothing,
        reason: 'size=$size',
      );
      final Size panelSize = tester.getSize(panel);
      expect(panelSize.width, greaterThan(0), reason: 'size=$size');
      expect(
        panelSize.width,
        lessThanOrEqualTo(testCase.value),
        reason: 'size=$size',
      );
      expect(
        panelSize.height,
        lessThanOrEqualTo(size.height - 24),
        reason: 'size=$size',
      );
      expect(tester.takeException(), isNull, reason: 'size=$size');

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
    }
  });
}

Widget _buildApp(ProviderContainer controller) {
  return UncontrolledProviderScope(
    container: controller,
    child: MaterialApp(
      theme: buildDesktopTheme(),
      home: DesktopWorkspace(onOpenAbout: () {}),
    ),
  );
}

Future<ProviderContainer> _createController() async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final ProviderContainer controller = createTestWorkspace(
    preferencesService: PreferencesService(),
    aiService: _FakeAiService(),
    gameManifestService: FixtureGameManifestService(),
    remoteAssetService: OfflineAssets(),
    speechService: SpeechService(),
    ttsService: TtsService(),
  );
  await controller.catalog.reloadGames();
  return controller;
}

class _FakeAiService implements AiService {
  @override
  Future<List<AiModel>> listModels(AiApiConfig config) async {
    return const <AiModel>[];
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
  }) async {
    return BoardGameAiAnswer(text: 'test', source: AnswerSource.generalAdvice);
  }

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
  }) async* {}

  @override
  Future<AiHealthResult> checkConnection(AiApiConfig config) async {
    return const AiHealthResult(
      success: true,
      message: 'test',
      latency: Duration.zero,
      model: '',
    );
  }

  @override
  void dispose() {}
}
