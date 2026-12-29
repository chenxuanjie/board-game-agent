import '../../library/state/update_history.dart';
import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:app_core/http_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:powersync/powersync.dart';
import '../../identity/services/board_sync_database.dart';
import 'interaction_sync.dart';
import 'board_public_sync.dart';

/// Headless Android engine owned by the user-enabled foreground service.
/// Public and unread-only streams never open the main account database.
Future<void> runAndroidRealtimeReminders() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('board_game_agent/realtime_reminders_service');
  AppJsonClient? client;
  BoardPublicSync? sync;
  PowerSyncDatabase? inbox;
  StreamSubscription<dynamic>? unread;

  var active = true;
  var privateActive = true;

  Future<void> clearInbox() async {
    privateActive = false;
    final db = inbox;
    inbox = null;
    await unread?.cancel();
    unread = null;
    if (db != null) {
      try {
        await db.disconnectAndClear().timeout(const Duration(seconds: 10));
      } finally {
        await db.close();
      }
    }
  }

  Future<void> closeResources() async {
    client?.cancelRequests();
    await unread?.cancel();
    unread = null;
    await inbox?.close().catchError((Object _) {});
    inbox = null;
    await sync?.close().catchError((Object _) {});
    client?.close();
    sync = null;
    client = null;
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'clearInteractions') await clearInbox();
    if (call.method == 'stop') {
      active = false;
      await closeResources();
    }
  });
  try {
    final settings = await channel
        .invokeMapMethod<String, dynamic>('settings')
        .timeout(const Duration(seconds: 10));
    final origin = AppJsonClient.parseOrigin(settings?['origin'] as String);
    final generation = settings?['generation'] as int;
    var lastCatalog = settings?['catalogRevision'] as int?;
    Future<void> listenInbox(AppJsonClient api, Map settings) async {
      final scope = settings['scope'] as String;
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope)) return;
      final db = await openBoardSyncDatabase(
        'board-reminders-$scope.sqlite',
        reminderSchema,
      );
      if (!active || !privateActive) {
        await db.close();
        return;
      }
      inbox = db;
      Future<void> send(
        String method, [
        List<Map<String, dynamic>> rows = const [],
      ]) async {
        if (!active || inbox != db) return;
        try {
          await channel
              .invokeMethod<void>(method, {
                'origin': origin.origin,
                'generation': generation,
                'scope': scope,
                ...interactionSummary(rows),
              })
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          /* service replaced */
        }
      }

      await db.disconnectAndClear();
      if (!active || inbox != db) return;
      await db.connect(
        connector: InteractionConnector(
          api,
          settings['user'] as String,
          settings['grant'] as String,
          onRevoked: () => unawaited(send('revoked')),
        ),
        options: SyncOptions(httpClient: createAppHttpClient),
      );
      if (!active || inbox != db) return;
      // Offline starts should wait for the first authoritative checkpoint.
      await db.waitForFirstSync();
      if (!active || inbox != db) return;
      unread = db
          .watch(reminderQuery)
          .listen(
            (rows) => unawaited(send('interactions', rows)),
            onError: (Object _) {},
          );
    }

    var delaySeconds = 1;
    while (active) {
      try {
        final nextClient = AppJsonClient(
          origin,
          applicationId: 'board_game_agent',
          client: createAppHttpClient(),
          requestTimeout: const Duration(seconds: 20),
        );
        client = nextClient;
        final nextSync = await BoardPublicSync.open(
          client: nextClient,
          active: () => active,
          storageNamespace: 'board-reminder-public-v1',
          refresh: (_, _) async {},
          refreshPublications: (publications) async {
            if (!active || publications.isEmpty) return;
            final catalog = publications
                .where((p) => p.topic == 'catalog')
                .firstOrNull;
            final details =
                catalog != null &&
                    catalog.revision > (lastCatalog ?? catalog.revision)
                ? await catalogNotification(nextClient, catalog.revision)
                : <String, dynamic>{};
            if (!active) return;
            await channel
                .invokeMethod<void>('publications', {
                  'origin': origin.origin,
                  'generation': generation,
                  'items': [
                    for (final item in publications)
                      {
                        'topic': item.topic,
                        if (item == catalog) ...details,
                        'revision': item.revision,
                        'channel': item.channel,
                        'platform': item.platform,
                        'architecture': item.architecture,
                      },
                  ],
                })
                .timeout(const Duration(seconds: 10));
            if (catalog != null) lastCatalog = catalog.revision;
          },
        );
        sync = nextSync;
        if (!active) {
          await closeResources();
          return;
        }
        await nextSync.start();
        if (settings?['interactions'] case final Map account) {
          unawaited(
            listenInbox(nextClient, account).catchError((Object _) {
              debugPrint('[reminders] private stream unavailable');
            }),
          );
        }
        await channel.invokeMethod<void>('started');
        return;
      } catch (_) {
        await closeResources();
        if (!active) return;
        await channel.invokeMethod<void>('waiting').catchError((Object _) {});
        await Future<void>.delayed(Duration(seconds: delaySeconds));
        delaySeconds = (delaySeconds * 2).clamp(1, 60);
      }
    }
  } catch (_) {
    active = false;
    await closeResources();
    await channel.invokeMethod<void>('failed').catchError((Object _) {});
  }
}

Future<Map<String, dynamic>> catalogNotification(
  AppJsonClient client,
  int revision,
) async {
  try {
    final data = await client.request(
      '/v1/catalog/notification?revision=$revision',
      get: true,
      timeout: const Duration(seconds: 6),
    );
    if (data['revision'] != revision) return {};
    final counts = data['counts'] as Map;
    final items = (data['items'] as List).cast<Map>();
    final total = counts.values.cast<int>().fold(0, (a, b) => a + b);
    if (total < 1 || items.length > 5 || items.length > total) return {};
    return {
      'title': publicationTitle(
        counts,
        total == 1 ? (items.singleOrNull?['title'] as String?) : null,
      ),
      'children': [
        for (final item in items)
          {
            'id': item['id'] as String,
            'title': item['title'] as String,
            'status': item['kind'] == 'added' ? '新上架桌游' : '资料已更新',
          },
      ],
      'total': total,
    };
  } catch (_) {
    return {};
  }
}
