import 'package:board_game_agent/app/state/app_controller.dart';
import 'package:board_game_agent/core/platform/android_tv.dart';
import 'package:board_game_agent/core/theme/app_palette.dart';
import 'package:board_game_agent/core/theme/palette_registry.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/conversation_store.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/game_catalog_manifest.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/models/cached_asset.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/library/services/tv_reading_history.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/main.dart';
import 'package:board_game_agent/ui/shared/documents/document_page_intent.dart';
import 'package:board_game_agent/ui/shared/documents/markdown_document_screen.dart';
import 'package:board_game_agent/ui/shared/remote_scroll_view.dart';
import 'package:board_game_agent/ui/tv/tv_focus_button.dart';
import 'package:board_game_agent/ui/tv/tv_game_detail.dart';
import 'package:board_game_agent/ui/tv/tv_workspace.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webdav_settings/webdav_settings.dart';

import 'support/catalog_fixture.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const reminders = MethodChannel('board_game_agent/public_reminders');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      reminders,
      (_) async => null,
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        reminders,
        null,
      ),
    );
  });

  test(
    'TV detection uses Android device mode and has a mobile fallback',
    () async {
      const channel = MethodChannel('board_game_agent/device');
      final messenger = binding.defaultBinaryMessenger;
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'isTelevision');
        return ++calls == 1;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await detectAndroidTv(), isTrue);
      expect(await detectAndroidTv(), isFalse);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(await detectAndroidTv(), isFalse);
      expect(calls, 2);
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await detectAndroidTv(), isFalse);
    },
  );

  test(
    'TV reading history keeps the guest and signed-in accounts separate',
    () async {
      const history = TvReadingHistory();
      await history.save(
        null,
        const TvReadingBookmark('guest-game', 'doc', (page: 1, offset: null)),
      );
      await history.save(
        'alice',
        const TvReadingBookmark('alice-game', 'doc', (page: 4, offset: null)),
      );
      expect((await history.load(null))?.gameId, 'guest-game');
      expect((await history.load('alice'))?.position.page, 4);
      expect(await history.load('bob'), isNull);
    },
  );

  testWidgets('D-pad opens a rulebook and Back restores both entry points', (
    tester,
  ) async {
    final controller = await _showTv(tester);
    final workspace = find.byType(TvWorkspace);
    expect(
      AppPalette.of(tester.element(workspace)),
      same(PaletteRegistry.warmwoodStudy),
    );
    expect(find.text('发现桌游'), findsOneWidget);

    await _press(tester, LogicalKeyboardKey.arrowRight);
    final selection = controller.dailyRecommendedGames[1];
    expect(_hasFocus(tester, selection.title), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    expect(
      tester.widget<TvGameDetail>(find.byType(TvGameDetail)).game,
      selection,
    );
    expect(_hasFocus(tester, '规则书'), isTrue);

    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(MarkdownDocumentScreen), findsOneWidget);
    final reading = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(RemoteScrollView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(reading.position.pixels, 0);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(reading.position.pixels, greaterThan(0));
    final readingContext = tester.element(find.byType(RemoteScrollView));
    Actions.maybeInvoke(readingContext, const DocumentPageIntent(1));
    await tester.pumpAndSettle();
    expect(
      reading.position.pixels,
      greaterThan(reading.position.viewportDimension),
    );
    Actions.maybeInvoke(readingContext, const DocumentPageIntent(-1));
    await tester.pumpAndSettle();
    expect(
      reading.position.pixels,
      lessThan(reading.position.viewportDimension),
    );
    final savedOffset = reading.position.pixels;

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, '规则书'), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, selection.title), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());

    await _showTv(tester);
    final resume = find.text('继续阅读');
    expect(resume, findsOneWidget);
    await tester.ensureVisible(resume);
    await tester.tap(resume);
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownDocumentScreen), findsOneWidget);
    final resumed = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(RemoteScrollView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(resumed.position.pixels, closeTo(savedOffset, .1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('D-pad reaches the sidebar, full catalog and next page', (
    tester,
  ) async {
    await _showTv(tester);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_hasFocus(tester, '发现'), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_hasFocus(tester, '桌游库'), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    expect(_hasFocus(tester, '桌游 1'), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    await _press(tester, LogicalKeyboardKey.select);
    expect(_hasFocus(tester, '桌游 25'), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('D-pad scrolls the cover shelf on a compact TV with large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = await _showTv(tester, size: const Size(720, 405));
    final horizontal = tester.state<ScrollableState>(
      find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.right,
          )
          .first,
    );
    expect(horizontal.position.pixels, 0);
    for (var move = 0; move < 4; move++) {
      await _press(tester, LogicalKeyboardKey.arrowRight);
    }
    final offset = horizontal.position.pixels;
    expect(offset, greaterThan(0));
    final selected = controller.dailyRecommendedGames[4];
    expect(_hasFocus(tester, selected.title), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    expect(
      tester.widget<TvGameDetail>(find.byType(TvGameDetail)).game,
      selected,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, selected.title), isTrue);
    expect(horizontal.position.pixels, closeTo(offset, .1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<AppController> _showTv(
  WidgetTester tester, {
  Size size = const Size(960, 540),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = AppController(
    preferencesService: PreferencesService(),
    aiService: _NoAi(),
    gameManifestService: _Catalog(),
    remoteAssetService: _Assets(),
    speechService: SpeechService(),
    ttsService: TtsService(),
    conversationStore: const ConversationStore(browserStorage: true),
  );
  addTearDown(controller.dispose);
  await controller.reloadGames();
  final settings = WebDavSettingsController(
    store: _Store(),
    connectionTester: _Tester(),
  );
  await tester.pumpWidget(
    BoardGameAgentApp(
      controller: controller,
      updateSettingsController: settings,
      isAndroidTv: true,
    ),
  );
  for (
    var frame = 0;
    frame < 40 && !tester.any(find.byType(TvWorkspace));
    frame++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(find.byType(TvWorkspace), findsOneWidget);
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

bool _hasFocus(WidgetTester tester, String label) {
  final button = FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<TvFocusButton>();
  if (button == null) return false;
  return tester.any(
    find.descendant(of: find.byWidget(button), matching: find.text(label)),
  );
}

class _NoAi extends Fake implements AiService {}

class _Catalog extends GameManifestService {
  @override
  Future<List<GameManifest>> loadEnabledGames({
    required RemoteAssetService remoteAssetService,
    List<AssetSourceConfig> sources = const [],
    bool preferRemote = false,
  }) async => List.generate(35, (index) {
    final number = index + 1;
    final id = 'sample-$number';
    return catalogGameFixture(
      {
        'id': id,
        'slug': id,
        'locales': {
          'zhHans': {'title': '桌游 $number', 'summary': '桌游简介。'},
        },
      },
      resourceManifest: {
        'resources': [
          {
            'id': '$id-rules',
            'path': 'docs/rules.md',
            'documentType': 'rulebook',
            'language': 'zhHans',
            'status': 'available',
            'enabled': true,
          },
        ],
      },
    );
  });
}

class _Assets extends RemoteAssetService {
  @override
  Future<CachedAsset?> ensureCached({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
    bool allowCachedFallback = true,
  }) async => !remotePath.endsWith('rules.md')
      ? null
      : CachedAsset(
          remotePath: remotePath,
          localPath: remotePath,
          exists: true,
          fromRemote: false,
        );

  @override
  Future<String?> loadText({
    required List<AssetSourceConfig> sources,
    required String remotePath,
  }) async =>
      List.generate(60, (index) => '## 第 $index 节\n\n桌游规则。').join('\n\n');
}

class _Store implements WebDavSettingsStore {
  @override
  Future<WebDavSettings?> load() async => null;

  @override
  Future<void> save(WebDavSettings settings) async {}
}

class _Tester implements WebDavConnectionTester {
  @override
  Future<WebDavConnectionTestResult> test(WebDavSettings settings) async =>
      const WebDavConnectionTestResult.success();
}
