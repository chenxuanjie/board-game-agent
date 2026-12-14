import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/mobile/home_screen.dart';
import 'package:board_game_agent/ui/shared/game_ranking_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/asset_fakes.dart';
import 'support/catalog_fixture.dart';
import 'support/workspace_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('mine exposes working ranking navigation on small phones', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _controller();
    addTearDown(controller.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await controller.catalog.reloadGames();
    for (final width in [320.0, 390.0]) {
      await tester.binding.setSurfaceSize(Size(width, 800));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: controller,
          child: MaterialApp(
            key: UniqueKey(),
            theme: AppTheme.buildTheme(controller.palette),
            routes: {
              GameRankingScreen.routeName: (_) =>
                  GameRankingScreen(onOpenGame: (_) {}),
            },
            home: HomeScreen(onOpenAbout: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-tab-mine')));
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('mobile-mine-service-2'));
      await tester.scrollUntilVisible(
        entry,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(GameRankingScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(GameRankingScreen), findsNothing);
    }
  });
}

ProviderContainer _controller() => createTestWorkspace(
  preferencesService: PreferencesService(),
  aiService: _Ai(),
  gameManifestService: FixtureGameManifestService(),
  remoteAssetService: EmptyAssetCache(),
  speechService: SpeechService(),
  ttsService: TtsService(),
);

class _Ai extends Fake implements AiService {}
