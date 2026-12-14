import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/business_panes.dart';
import 'package:board_game_agent/ui/mobile/assistant_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

class _NoRequests extends Fake implements AiService {}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final width in [320.0, 390.0, 700.0, 760.0, 1280.0, 1440.0]) {
    testWidgets(
      'draft geometry stays stable at 1.5x width=$width',
      (tester) async {
        final controller = createTestWorkspace(
          preferencesService: PreferencesService(),
          aiService: _NoRequests(),
          gameManifestService: GameManifestService(),
          remoteAssetService: RemoteAssetService(),
          speechService: SpeechService(),
          ttsService: SilentTts(),
        )..history.openGlobalAssistant();
        addTearDown(controller.dispose);
        await tester.binding.setSurfaceSize(Size(width, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: controller,
            child: MaterialApp(
              theme: AppTheme.buildTheme(controller.palette),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(1.5)),
                child: child!,
              ),
              home: width >= 700
                  ? Scaffold(body: DesktopAssistantPane())
                  : AssistantChatScreen(useGlobalMode: true),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        final field = find.byKey(const ValueKey('assistant-draft'));
        final editor = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        final editable = tester.widget<EditableText>(editor);
        final glyph = TextPainter(
          text: TextSpan(text: '测', style: editable.style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(tester.element(editor)),
        )..layout();
        final length = ((tester.getSize(editor).width - 12) / glyph.width)
            .floor();
        glyph.dispose();
        await tester.enterText(field, '测' * length);
        for (var i = 0; i < 2; i++) {
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          final before = tester.getSize(editor);
          await tester.tap(field);
          await tester.pump();
          expect(tester.getSize(editor), before);
          await tester.pump(const Duration(milliseconds: 220));
          expect(tester.getSize(editor), before);
          expect(tester.takeException(), isNull);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
