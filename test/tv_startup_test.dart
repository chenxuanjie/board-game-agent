import 'package:board_game_agent/app/state/app_bootstrap.dart';
import 'package:board_game_agent/core/platform/android_tv.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';
import 'support/memory_conversation_store.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

class _Speech extends NoopCancelSpeech {
  int starts = 0;

  @override
  Future<bool> initialize({VoidCallback? onListeningStopped}) async {
    starts++;
    return false;
  }
}

class _Ai extends Fake implements AiService {
  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const device = MethodChannel('board_game_agent/device');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(device, null);
  });

  test('Android without device channel keeps the phone entry', () async {
    expect(await detectAndroidTv(), isFalse);
  });

  for (final tv in [true, false]) {
    test('Android TV = $tv initializes speech only on a phone', () async {
      messenger.setMockMethodCallHandler(device, (call) async {
        expect(call.method, 'isTelevision');
        return tv;
      });
      final speech = _Speech();
      final workspace = createTestWorkspace(
        preferencesService: PreferencesService(),
        aiService: _Ai(),
        gameManifestService: FixtureGameManifestService(),
        speechService: speech,
        ttsService: SilentTts(),
        conversationStore: MemoryConversationStore(),
      );
      addTearDown(() async {
        await workspace.disposeServices();
        workspace.dispose();
      });
      await workspace
          .read(appBootstrapProvider)
          .initialize(enableVoice: !await detectAndroidTv());
      expect(speech.starts, tv ? 0 : 1);
    });
  }
}
