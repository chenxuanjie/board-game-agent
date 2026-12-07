import 'dart:async';
import 'dart:convert';

import 'package:board_game_agent/app/state/app_controller.dart';
import 'package:board_game_agent/core/platform/browser_fullscreen.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/models/game_catalog_manifest.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/identity/services/account_service.dart';
import 'package:board_game_agent/features/television/tv_lan_client.dart';
import 'package:board_game_agent/features/television/tv_lan_protocol.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/desktop/game_detail_pane.dart';
import 'package:board_game_agent/ui/mobile/game_detail_screen.dart';
import 'package:board_game_agent/ui/mobile/connect_tv_screen.dart';
import 'package:board_game_agent/ui/mobile/connected_tv_card.dart';
import 'package:board_game_agent/ui/mobile/home_content.dart';
import 'package:board_game_agent/ui/mobile/settings_screen.dart';
import 'package:board_game_agent/ui/mobile/tv_remote_screen.dart';
import 'package:board_game_agent/ui/shared/account_scope.dart';
import 'package:board_game_agent/ui/tv/tv_game_detail.dart';
import 'package:board_game_agent/ui/tv/tv_workspace.dart';
import 'package:board_game_agent/ui/tv/web_tv_fullscreen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:powersync/powersync.dart' show HttpClientFactory;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';

final _testAccess =
    'test.${base64Url.encode(utf8.encode('{"exp":4102444800}'))}.sig';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('home has no fullscreen launcher and settings can enter TV', (
    tester,
  ) async {
    final harness = await _pumpApp(tester);
    harness.navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          body: MobileHomeContent(
            controller: harness.controller,
            onSearch: () {},
            onOpenGame: (_) {},
            onOpenConversation: (_) {},
            onOpenAi: () {},
            onRankings: () {},
            onFavorites: () {},
            onRules: () {},
            onOpenNationalDay: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WebTvFullscreenSetting), findsNothing);
    expect(find.text('电视遥控器'), findsNothing);
    harness.navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => MobileSettingsScreen(
          controller: harness.controller,
          onOpenAbout: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.text('电视全屏');
    expect(entry, findsOneWidget);
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(TvWorkspace), findsOneWidget);
    harness.fullscreen.value = BrowserFullscreenMode.windowed;
    await tester.pumpAndSettle();
    expect(find.byType(MobileSettingsScreen), findsOneWidget);
  });

  testWidgets('document fullscreen preserves the prior route and its state', (
    tester,
  ) async {
    final harness = await _pumpApp(tester);
    await tester.tap(find.text('打开上一页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('计数 0'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('电视全屏'));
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
    expect(find.text('电视全屏'), findsNothing);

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
    expect(find.text('电视全屏'), findsOneWidget);
  });

  testWidgets('denied fullscreen leaves the web page available', (
    tester,
  ) async {
    final harness = await _pumpApp(tester);
    harness.fullscreen.granted = false;
    await tester.tap(find.text('电视全屏'));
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
      const remoteId = '4e9169fb-384c-464f-a896-722db5bf1de8';
      final polls = <Map<String, dynamic>>[];
      final approve = Completer<void>();
      var signedIn = false;
      var connected = false;
      Completer<void>? slowRead;
      var waitingForCommands = false;
      List<String> remoteKeys = [];
      List<Map<String, Object>>? remoteCommands;
      final heartbeatTvIds = <String>[];
      final remoteReadPaths = <String>{};
      String? stoppedTvId;
      final session = {
        'app_id': 'board_game_agent',
        'user_id': 'a' * 64,
        'display_name': 'Alice',
        'access_token': _testAccess,
        'dataset_id': 'fixture-dataset',
      };
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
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
          if (action == 'read' && slowRead != null) {
            waitingForCommands = true;
            await slowRead.future;
            waitingForCommands = false;
          }
          final result = switch (action) {
            'bootstrap' => {
              'csrf_token': 'test-csrf',
              'authenticated': signedIn,
            },
            'restore' => session,
            'heartbeat' => {
              'connected': connected,
              if (connected) 'remoteId': remoteId,
            },
            'read' => () {
              remoteReadPaths.add(request.url.path);
              final keys = remoteKeys;
              final commands = remoteCommands;
              remoteKeys = [];
              remoteCommands = null;
              return {'keys': keys, 'commands': ?commands};
            }(),
            'stop' => {'stopped': true},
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
          if (action == 'heartbeat') {
            heartbeatTvIds.add(request.url.pathSegments.reversed.elementAt(1));
          }
          if (action == 'stop') {
            stoppedTvId = request.url.pathSegments.reversed.elementAt(1);
          }
          return http.Response(jsonEncode(result), 200);
        },
      );

      await tester.tap(find.text('电视全屏'));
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
      expect(heartbeatTvIds, isNotEmpty);
      expect(find.textContaining('在线 ·'), findsOneWidget);

      connected = true;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.textContaining('已连接 ·'), findsOneWidget);
      expect(find.text('Alice 的手机已连接'), findsOneWidget);
      await harness.account!.controller.reloadGames();
      await tester.pumpAndSettle();
      expect(find.text('测试桌游'), findsWidgets);
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      remoteKeys = ['select'];
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(remoteKeys, isEmpty);
      expect(find.byType(TvGameDetail), findsOneWidget);
      remoteKeys = ['back'];
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.byType(TvGameDetail), findsNothing);
      await tester.tap(find.text('桌游库'));
      await tester.pumpAndSettle();
      remoteKeys = ['select'];
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.byType(TvGameDetail), findsOneWidget);
      remoteKeys = ['home'];
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.byType(TvGameDetail), findsNothing);
      expect(find.text('发现桌游'), findsOneWidget);
      final game = harness.account!.controller.games.single;
      remoteCommands = [
        {
          'open': {'gameId': game.id, 'target': 'detail'},
        },
      ];
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(tester.widget<TvGameDetail>(find.byType(TvGameDetail)).game, game);

      slowRead = Completer<void>();
      await tester.pump(const Duration(milliseconds: 450));
      expect(waitingForCommands, isTrue);
      final heartbeatsOnDetail = heartbeatTvIds.length;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(heartbeatTvIds.length, heartbeatsOnDetail + 2);
      expect(waitingForCommands, isTrue);
      expect(find.byType(TvGameDetail), findsOneWidget);
      slowRead.complete();
      slowRead = null;
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 8));
      expect(stoppedTvId, isNull);
      final heartbeatsBeforeResume = heartbeatTvIds.length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(heartbeatTvIds.length, heartbeatsBeforeResume + 1);
      expect(heartbeatTvIds.toSet(), hasLength(1));
      remoteKeys = ['back'];
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(remoteKeys, isEmpty);
      expect(remoteReadPaths.single, endsWith('/remote/$remoteId/read'));
      expect(find.byType(TvGameDetail), findsNothing);
      harness.fullscreen.value = BrowserFullscreenMode.windowed;
      await tester.pumpAndSettle();
      expect(stoppedTvId, heartbeatTvIds.first);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.account!.dispose();
    },
  );

  testWidgets(
    'LAN failure falls back to the same TV and home retains the remote session',
    (tester) async {
      const tvId = '3e9169fb-384c-464f-a896-722db5bf1de5';
      const remoteId = '4e9169fb-384c-464f-a896-722db5bf1de8';
      var status = 'available';
      var requests = 0;
      var localAttempts = 0;
      var statusRequests = 0;
      var disconnects = 0;
      var failStatusOnce = false;
      var failOpen = false;
      var failDiscovery = false;
      var discoveryReads = 0;
      final keys = <String>[];
      Map<dynamic, dynamic>? launched;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final harness = await _pumpApp(
        tester,
        tvLanConnector: (peer, {code, requestCode, connectTimeout}) async {
          localAttempts++;
          expect(peer.id, tvId);
          throw const TvLanFault(TvLanFault.unavailable, 'Browser denied LAN');
        },
        accountResponse: (request) {
          if ([
            'online',
            'nearby',
            'devices',
          ].contains(request.url.pathSegments.last)) {
            discoveryReads++;
            if (failDiscovery) return http.Response('{}', 503);
          }
          if (request.url.pathSegments.last == 'open' && failOpen) {
            return http.Response('{}', 503);
          }
          if (request.url.pathSegments.last == 'status') statusRequests++;
          if (request.url.pathSegments.last == 'status' && failStatusOnce) {
            failStatusOnce = false;
            return http.Response('{"detail":"tv_remote_unavailable"}', 404);
          }
          final payload = switch (request.url.pathSegments.last) {
            'bootstrap' => {'csrf_token': 'test-csrf', 'authenticated': true},
            'restore' => {
              'app_id': 'board_game_agent',
              'user_id': 'a' * 64,
              'display_name': 'Alice',
              'access_token': _testAccess,
              'dataset_id': 'fixture-dataset',
            },
            'online' => {
              'devices': [
                {
                  'id': tvId,
                  'kind': 'web',
                  'status': status,
                  'lan': {'id': tvId, 'host': '192.168.1.50', 'port': 8765},
                },
              ],
            },
            'connect' => () {
              expect(request.url.path, endsWith('/tv/online/$tvId/connect'));
              requests++;
              status = 'connecting';
              return {'requested': true, 'remoteId': remoteId};
            }(),
            'status' => {'connected': status == 'connected'},
            'key' => () {
              expect(request.url.path, endsWith('/remote/$remoteId/key'));
              keys.add((jsonDecode(request.body) as Map)['key'] as String);
              return {'connected': true};
            }(),
            'open' => () {
              expect(request.url.path, endsWith('/remote/$remoteId/open'));
              launched = jsonDecode(request.body) as Map;
              return {'connected': true};
            }(),
            'disconnect' => () {
              disconnects++;
              expect(
                request.url.path,
                endsWith('/remote/$remoteId/disconnect'),
              );
              status = 'available';
              return {'disconnected': true};
            }(),
            _ => {'devices': []},
          };
          return http.Response(jsonEncode(payload), 200);
        },
      );
      final account = harness.account!;
      await account.controller.reloadGames();
      final game = account.controller.games.single;
      harness.navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              GameDetailScreen(controller: account.controller, game: game),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('在电视上打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开规则书'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('网页全屏 · 1DE5'));
      await tester.pump();
      await tester.pump();
      expect(localAttempts, 1);
      expect(requests, 1);
      expect(find.text('正在连接…'), findsOneWidget);
      expect(find.text('已连接'), findsNothing);

      status = 'connected';
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pumpAndSettle();
      expect(find.byType(GameDetailScreen), findsOneWidget);
      expect(find.byType(ConnectTvScreen), findsNothing);
      expect(find.byType(TvRemoteScreen), findsNothing);
      expect(find.text('已发送到电视'), findsOneWidget);
      expect(launched, {'gameId': game.id, 'target': 'rulebook'});
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // An existing app-level session sends directly without navigation.
      await tester.tap(find.byTooltip('在电视上打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开桌游详情'));
      await tester.pumpAndSettle();
      expect(launched, {'gameId': game.id, 'target': 'detail'});
      expect(find.text('已发送到电视'), findsOneWidget);
      expect(find.byType(GameDetailScreen), findsOneWidget);
      expect(find.byType(ConnectTvScreen), findsNothing);
      expect(find.byType(TvRemoteScreen), findsNothing);
      expect(requests, 1);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      harness.navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            body: SingleChildScrollView(
              child: DesktopGameDetailPane(
                controller: account.controller,
                game: game,
                backTooltip: 'Back',
                onBack: () => harness.navigator.currentState!.pop(),
                onOpenRules: () {},
                onAskAi: () {},
                onToggleFavorite: (_) {},
                onOpenGame: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('在电视上打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开规则书'));
      await tester.pumpAndSettle();
      expect(find.byType(DesktopGameDetailPane), findsOneWidget);
      expect(find.byType(TvRemoteScreen), findsNothing);
      expect(launched, {'gameId': game.id, 'target': 'rulebook'});
      expect(requests, 1);
      harness.navigator.currentState!.pop();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      failOpen = true;
      await tester.tap(find.byTooltip('在电视上打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开规则书'));
      await tester.pumpAndSettle();
      expect(find.text('发送失败，请重试'), findsOneWidget);
      expect(find.byType(GameDetailScreen), findsOneWidget);
      expect(account.tvRemote.isConnected, isTrue);
      expect(requests, 1);
      failOpen = false;

      harness.navigator.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(find.text('电视遥控器'), findsOneWidget);
      expect(disconnects, 0);
      final statusChecksOnHome = statusRequests;
      for (var index = 0; index < 20; index++) {
        await tester.pump(const Duration(seconds: 2));
      }
      expect(statusRequests, statusChecksOnHome + 20);
      expect(account.tvRemote.isConnected, isTrue);
      expect(status, 'connected');
      await tester.tap(find.text('电视遥控器'));
      await tester.pumpAndSettle();
      expect(find.byType(TvRemoteScreen), findsOneWidget);
      expect(requests, 1);
      failStatusOnce = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('正在恢复连接…'), findsOneWidget);
      expect(find.text('连接已断开'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('已连接'), findsOneWidget);
      expect(requests, 1);
      await tester.tap(find.byTooltip('向右'));
      await tester.tap(find.byTooltip('确认'));
      for (final label in ['返回发现', '上一页', '下一页']) {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.tap(button);
      }
      await tester.pumpAndSettle();
      expect(keys, ['right', 'select', 'home', 'previousPage', 'nextPage']);

      harness.navigator.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(find.text('电视遥控器'), findsOneWidget);
      failDiscovery = true;
      final readsBeforeOpening = discoveryReads;
      harness.navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => ConnectTvScreen(account: account)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('已连接 ·'), findsOneWidget);
      expect(discoveryReads, readsBeforeOpening);
      expect(find.text('扫描电视二维码'), findsNothing);
      expect(find.text('输入电视配对码'), findsNothing);
      await tester.tap(find.text('切换电视'));
      await tester.pumpAndSettle();
      expect(find.text('可用电视'), findsOneWidget);
      expect(find.text('暂时无法读取在线电视。'), findsOneWidget);
      expect(find.text('扫描电视二维码'), findsNothing);
      failDiscovery = false;
      await tester.tap(find.text('取消切换'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('电视遥控器'));
      await tester.pumpAndSettle();
      expect(find.text('电视遥控器'), findsOneWidget);
      expect(find.text('已连接'), findsOneWidget);
      expect(requests, 1);
      expect(disconnects, 0);
      await tester.tap(find.byTooltip('向左'));
      await tester.pumpAndSettle();
      expect(keys.last, 'left');

      await tester.ensureVisible(find.text('退出连接'));
      await tester.tap(find.text('退出连接'));
      await tester.pumpAndSettle();
      expect(find.text('电视遥控器'), findsNothing);
      expect(status, 'available');
      expect(disconnects, 1);
      expect(account.tvRemote.connection, isNull);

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
    AppController controller,
  })
>
_pumpApp(
  WidgetTester tester, {
  Size size = const Size(960, 540),
  Future<void>? initialization,
  FutureOr<http.Response> Function(http.Request)? accountResponse,
  TvLanConnector? tvLanConnector,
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
          tvLanConnector: tvLanConnector,
          browserOrigin: Uri.parse('https://games.test'),
          switchScope: (_) async {},
          personalStoreFactory: (_, dataset) async =>
              _PresentationStore(dataset),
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
    theme: AppTheme.buildTheme(controller.palette),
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
          const WebTvFullscreenSetting(),
          const ConnectedTvCard(),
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
    controller: controller,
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
        const WebTvFullscreenSetting(),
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

class _PresentationStore extends Fake implements BoardPersonalStore {
  _PresentationStore(this.datasetId);

  @override
  final String datasetId;

  @override
  void addListener(VoidCallback listener) {}

  @override
  Future<Map<String, dynamic>> preferences() async => {'nickname': ''};

  @override
  Stream<Set<String>> watchPersonalChanges() => const Stream.empty();

  @override
  Future<void> connect(
    BoardSyncConnector connector, {
    HttpClientFactory? httpClient,
  }) async {}

  @override
  Future<void> close() async {}
}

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
