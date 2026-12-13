import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('passes spoken text to TTS in the active app language', (
    tester,
  ) async {
    const channel = MethodChannel('flutter_tts');
    final messenger = tester.binding.defaultBinaryMessenger;
    final utterances = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isLanguageAvailable') return true;
      if (call.method == 'speak') {
        final args = call.arguments;
        utterances.add(args is Map ? args['text'] as String : args as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = TtsService();
    await service.initialize(AppLanguage.zhHans);
    await service.speak('1. 获得 **2** 分');
    await service.speak('~~已撤销~~');
    await service.setLanguage(AppLanguage.en);
    await service.speak('1. Draw **2** cards');
    expect(utterances, ['第1步，获得 2 分。', 'Step 1, Draw 2 cards.']);
  });
}
