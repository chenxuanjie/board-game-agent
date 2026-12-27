import 'dart:async';
import 'dart:convert';
import 'package:app_client/app_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:board_game_agent/features/community/services/android_interactions.dart';
import 'package:board_game_agent/features/community/services/game_comments_service.dart';
import 'package:board_game_agent/features/community/services/interaction_sync.dart';

import 'package:board_game_agent/core/platform/android_public_reminders.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('board_game_agent/public_reminders');
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'only an opted-in account delegates a grant and late grants cannot cross logout',
    () async {
      SharedPreferences.setMockInitialValues({});
      final received = <Map>[];
      final started = Completer<void>(), reply = Completer<void>();
      final api = AppJsonClient(
        Uri.parse('https://example.test'),
        applicationId: 'board_game_agent',
        client: MockClient((req) async {
          expect(req.url.path, endsWith('/notifications/grant'));
          expect(req.headers['Authorization'], 'Bearer main');
          if (!started.isCompleted) started.complete();
          await reply.future;
          return http.Response('{"grant":"limited","user_id":"a"}', 200);
        }),
      );
      addTearDown(api.close);
      final service = GameCommentsService(
        client: api,
        scope: 'a',
        token: () async => 'main',
        isActive: () => true,
        displayName: () => 'Alice',
      );
      addTearDown(service.dispose);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'state') {
              return {'enabled': true, 'allowed': true};
            }
            final args = call.arguments as Map;
            received.add(args);
            return args['grant'] == 'limited';
          });
      await AndroidInteractions.bind(service);
      expect(received.single, isEmpty);
      final binding = AndroidInteractions.setEnabled(service, true);
      await started.future.timeout(const Duration(seconds: 3));
      await AndroidInteractions.bind(null);
      reply.complete();
      await binding;
      expect(received.any((m) => m.containsKey('grant')), isFalse);
      await AndroidInteractions.bind(service);
      expect(received.last['grant'], 'limited');
      expect(jsonEncode(received), isNot(contains('main')));
      await AndroidInteractions.setEnabled(service, false);
      expect(received.last, isEmpty);
    },
  );

  test('notification credential rejects other scopes and accounts', () async {
    var scope = 'public', user = 'alice';
    final api = AppJsonClient(
      Uri.parse('https://example.test'),
      applicationId: 'board_game_agent',
      client: MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer limited');
        return http.Response(
          jsonEncode({
            'endpoint': 'https://example.test/powersync',
            'user_id': user,
            'token': 'limited-sync',
            'sync_scope': scope,
            'app_id': 'board_game_agent',
          }),
          200,
        );
      }),
    );
    addTearDown(api.close);
    final connector = InteractionConnector(api, 'alice', 'limited');
    await expectLater(connector.fetchCredentials(), throwsStateError);
    scope = 'notify';
    user = 'bob';
    await expectLater(connector.fetchCredentials(), throwsStateError);
    user = 'alice';
    expect(await connector.fetchCredentials(), isNotNull);
  });

  test('one summary contains at most five rows and preserves total', () {
    final result = interactionSummary([
      for (var i = 0; i < 8; i++)
        {
          'total': 8,
          'kind': 'mention',
          'id': '$i',
          'actor_name': '桌友',
          'game_slug': 'cabo',
          'excerpt': '',
        },
    ]);
    expect(result['count'], 8);
    expect(result['items'], hasLength(5));
    expect(interactionSummary([])['count'], 0);
  });

  test(
    'guest configures public reminders without an app opt-in, even with release checks off',
    () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      await AndroidPublicReminders.configure(
        Uri.parse('https://example.org'),
        false,
      );
      expect(calls.single.method, 'configure');
      expect(calls.single.arguments, {
        'origin': 'https://example.org',
        'checkUpdates': false,
      });
    },
  );

  test(
    'Android permission status stays independent of account opt-in',
    () async {
      var allowed = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'state');
            return {'enabled': allowed, 'allowed': allowed};
          });
      expect((await AndroidPublicReminders.state()).enabled, isFalse);
      allowed = true;
      expect((await AndroidPublicReminders.state()).enabled, isTrue);
    },
  );

  test('other platforms do not call the Android channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(AndroidPublicReminders.supported, isFalse);
    expect((await AndroidPublicReminders.state()).enabled, isFalse);
    await AndroidPublicReminders.configure(
      Uri.parse('https://example.org'),
      true,
    );
  });
}
