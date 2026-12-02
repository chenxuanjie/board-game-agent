import 'dart:async';
import 'dart:convert';

import 'package:board_game_agent/app/state/app_controller.dart';
import 'package:board_game_agent/core/platform/browser_fullscreen.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/game_catalog_manifest.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/identity/services/account_service.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/shared/account_scope.dart';
import 'package:board_game_agent/ui/tv/tv_game_detail.dart';
import 'package:board_game_agent/ui/tv/tv_workspace.dart';
import 'package:board_game_agent/ui/tv/web_tv_fullscreen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('document fullscreen preserves the prior route and its state', (
    tester,
  ) async {
    final harness = await _pumpApp(tester);
    await tester.tap(find.text('打开上一页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('计数 0'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('TV 全屏'));
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsOneWidget);
    expect(find.text('退出全屏'), findsOneWidget);
    expect(find.text('计数 1'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TvGameDetail), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(find.byType(TvGameDetail), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TvGameDetail), findsOneWidget);

    // Equivalent to the browser ending the session through Esc.
    harness.fullscreen.value = BrowserFullscreenMode.windowed;
    await tester.pumpAndSettle();
    expect(find.byType(TvGameDetail), findsNothing);
    expect(find.byType(TvWorkspace), findsNothing);
    expect(find.text('计数 1'), findsOneWidget);
    expect(harness.navigator.currentState!.canPop(), isTrue);
  });

  testWidgets('browser fullscreen activates TV only on a wide viewport', (
    tester,
  ) async {
    final harness = await _pumpApp(tester, size: const Size(390, 844));
    expect(find.text('TV 全屏'), findsNothing);

    harness.fullscreen.value = BrowserFullscreenMode.browser;
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsNothing);
    harness.size.value = const Size(960, 540);
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsOneWidget);
    expect(find.text('退出全屏'), findsNothing);

    harness.fullscreen.value = BrowserFullscreenMode.windowed;
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsNothing);
    expect(find.text('TV 全屏'), findsOneWidget);
  });

  testWidgets('denied fullscreen leaves the web page available', (
    tester,
  ) async {
    final harness = await _pumpApp(tester);
    harness.fullscreen.granted = false;
    await tester.tap(find.text('TV 全屏'));
    await tester.pumpAndSettle();
    expect(find.text('浏览器无法进入全屏'), findsOneWidget);
    expect(find.byType(TvWorkspace), findsNothing);
  });

  testWidgets('fullscreen waits for startup before showing TV', (tester) async {
    final ready = Completer<void>();
    final harness = await _pumpApp(tester, initialization: ready.future);
    harness.fullscreen.value = BrowserFullscreenMode.document;
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsNothing);
    ready.complete();
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsOneWidget);
    await tester.tap(find.text('退出全屏'));
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsNothing);
  });

  testWidgets(
    'web fullscreen displays code fallback and connects without a TV key',
    (tester) async {
      const confirmation = '6e9169fb-384c-464f-a896-722db5bf1de7';
      final polls = <Map<String, dynamic>>[];
      final approve = Completer<void>();
      var signedIn = false;
      final session = {
        'app_id': 'board_game_agent',
        'user_id': 'a' * 64,
        'display_name': 'Alice',
        'access_token': 'opaque-test-access',
      };
      final harness = await _pumpApp(
        tester,
        accountResponse: (request) async {
          final action = request.url.pathSegments.last;
          if (action == 'restore' && !signedIn) {
            return http.Response('{"detail":"session_rejected"}', 401);
          }
          if (action == 'poll') {
            polls.add(jsonDecode(request.body) as Map<String, dynamic>);
            if (polls.last['confirmation_id'] == confirmation) {
              await approve.future;
              signedIn = true;
              return http.Response(
                jsonEncode({'status': 'approved', ...session}),
                200,
              );
            }
          }
          final result = switch (action) {
            'bootstrap' => {
              'csrf_token': 'test-csrf',
              'authenticated': signedIn,
            },
            'restore' => session,
            'start' => {
              'code': 'ABCD2345',
              'device_key': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
              'expires_in': 180,
              'discovery_id': '3e9169fb-384c-464f-a896-722db5bf1de5',
            },
            'poll' when polls.last['confirmation_id'] == null => {
              'status': 'confirmation_required',
              'confirmation_id': confirmation,
              'account_name': 'Alice',
            },
            _ => {'status': 'expired'},
          };
          return http.Response(jsonEncode(result), 200);
        },
      );

      await tester.tap(find.text('TV 全屏'));
      await tester.pumpAndSettle();
      final focus = find.text('用手机登录');
      expect(focus, findsOneWidget);
      await tester.tap(focus);
      await tester.pumpAndSettle();
      expect(find.textContaining('1DE5'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      await tester.tap(find.text('显示二维码和配对码'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('ABCD-2345'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('正在连接…'), findsOneWidget);
      expect(find.text('确认登录'), findsNothing);
      expect(find.text('已连接'), findsNothing);
      expect(polls.map((poll) => poll['confirmation_id']), [
        null,
        confirmation,
      ]);

      approve.complete();
      await tester.pumpAndSettle();
      expect(harness.account!.isSignedIn, isTrue);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('已连接'), findsOneWidget);
      expect(find.text('用手机登录'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.account!.dispose();
    },
  );
}

Future<
  ({
    _FullscreenFake fullscreen,
    ValueNotifier<Size> size,
    GlobalKey<NavigatorState> navigator,
    AccountService? account,
  })
>
_pumpApp(
  WidgetTester tester, {
  Size size = const Size(960, 540),
  Future<void>? initialization,
  FutureOr<http.Response> Function(http.Request)? accountResponse,
}) async {
  final viewport = ValueNotifier(size);
  final fullscreen = _FullscreenFake();
  final navigator = GlobalKey<NavigatorState>();
  final controller = AppController(
    preferencesService: PreferencesService(),
    aiService: _UnusedAi(),
    gameManifestService: _GameFixture(),
    remoteAssetService: RemoteAssetService(),
    speechService: SpeechService(),
    ttsService: TtsService(),
  );
  addTearDown(controller.dispose);
  addTearDown(fullscreen.dispose);
  addTearDown(viewport.dispose);
  await controller.reloadGames();
  final ready = initialization ?? Future<void>.value();
  final account = accountResponse == null
      ? null
      : AccountService(
          controller: controller,
          browserAccounts: true,
          browserOrigin: Uri.parse('https://games.test'),
          switchScope: (_) async {},
          publicSyncFactory:
              ({
                required client,
                required active,
                required refresh,
                required refreshPublications,
                onStatusChanged,
              }) async => throw StateError('No public sync in this login test'),
          httpClientFactory: () =>
              MockClient((request) async => accountResponse(request)),
        );
  await account?.initialize();

  final app = MaterialApp(
    navigatorKey: navigator,
    builder: (context, child) => ValueListenableBuilder(
      valueListenable: viewport,
      builder: (context, size, _) => WebTvFullscreen(
        controller: controller,
        navigatorKey: navigator,
        initialization: ready,
        viewport: size,
        fullscreen: fullscreen,
        child: child!,
      ),
    ),
    home: Scaffold(
      body: Column(
        children: [
          const WebTvFullscreenButton(),
          TextButton(
            onPressed: () => navigator.currentState!.push<void>(
              MaterialPageRoute(builder: (_) => const _PriorPage()),
            ),
            child: const Text('打开上一页'),
          ),
        ],
      ),
    ),
  );
  await tester.pumpWidget(
    account == null ? app : AccountScope(service: account, child: app),
  );
  await tester.pumpAndSettle();
  return (
    fullscreen: fullscreen,
    size: viewport,
    navigator: navigator,
    account: account,
  );
}

class _PriorPage extends StatefulWidget {
  const _PriorPage();

  @override
  State<_PriorPage> createState() => _PriorPageState();
}

class _PriorPageState extends State<_PriorPage> {
  var _count = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TextButton(
          onPressed: () => setState(() => _count++),
          child: Text('计数 $_count'),
        ),
        const WebTvFullscreenButton(),
      ],
    ),
  );
}

class _FullscreenFake extends BrowserFullscreen {
  bool granted = true;

  @override
  bool get canRequest => true;

  @override
  Future<bool> request() async {
    if (granted) value = BrowserFullscreenMode.document;
    return granted;
  }

  @override
  Future<bool> exit() async {
    value = BrowserFullscreenMode.windowed;
    return true;
  }
}

class _UnusedAi extends Fake implements AiService {}

class _GameFixture extends GameManifestService {
  @override
  Future<List<GameManifest>> loadEnabledGames({
    required RemoteAssetService remoteAssetService,
    List<AssetSourceConfig> sources = const [],
    bool preferRemote = false,
  }) async => [
    catalogGameFixture({
      'id': 'tv-test',
      'slug': 'tv-test',
      'locales': {
        'zhHans': {'title': '测试桌游'},
      },
    }),
  ];
}
