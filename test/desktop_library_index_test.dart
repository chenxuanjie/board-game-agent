import 'dart:io';

import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/library/state/library_source_provider.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_http_fixture.dart';
import 'support/workspace_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'library rows are derived from SQL resource metadata without document downloads',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp('board-index-');
      final fixture = CatalogHttpFixture();
      final c = createController(fixture, directory);
      addTearDown(() async {
        c.dispose();
        await directory.delete(recursive: true);
      });
      await c.catalog.reloadGames();
      fixture.requests.clear();
      await c.resources.refreshLibraryResources();
      expect(c.resources.libraryLoadState, LibraryLoadState.success);
      expect(c.resources.libraryResources.map((r) => r.id).toSet(), {
        'cabo-rules',
        'cabo-pdf',
      });
      expect(fixture.requests, isEmpty);
    },
  );
  test(
    'a restart restores an origin-scoped SQL snapshot and offline refresh preserves rows',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'board-index-offline-',
      );
      final firstFixture = CatalogHttpFixture();
      final first = createController(firstFixture, directory);
      await first.catalog.reloadGames();
      await first.resources.refreshLibraryResources();
      first.dispose();
      final offline = CatalogHttpFixture()..offline = true;
      final second = createController(offline, directory);
      addTearDown(() async {
        second.dispose();
        await directory.delete(recursive: true);
      });
      await second.catalog.reloadGames();
      await second.resources.refreshLibraryResources(force: true);
      expect(second.resources.libraryLoadState, LibraryLoadState.failure);
      expect(second.resources.libraryResources, hasLength(2));
      expect(second.games.single.id, 'cabo');
      expect(second.resources.libraryLoadError, isNotNull);
    },
  );
}

ProviderContainer createController(
  CatalogHttpFixture fixture,
  Directory directory,
) => createTestWorkspace(
  preferencesService: PreferencesService(),
  aiService: _NoAi(),
  gameManifestService: GameManifestService(),
  remoteAssetService: RemoteAssetService(
    client: fixture.client,
    cacheDirectory: directory,
    serviceOrigin: () => Uri.parse('https://api.test'),
  ),
  speechService: SpeechService(),
  ttsService: TtsService(),
);

class _NoAi extends Fake implements AiService {}
