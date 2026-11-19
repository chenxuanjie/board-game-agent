import 'dart:async';
import 'package:app_client/app_client.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';
import 'package:sqlite_async/sqlite_async.dart';
import 'board_worker_version.dart';

Future<PowerSyncDatabase> openBoardSyncDatabase(
  String filename,
  Schema schema,
) async {
  final path = kIsWeb
      ? filename
      : '${(await getApplicationSupportDirectory()).path}/$filename';
  final base = Uri.base;
  final db = PowerSyncDatabase(
    schema: schema,
    path: path,
    sqliteOptions: SqliteOptions(
      webSqliteOptions: WebSqliteOptions(
        wasmUri: base.resolve('powersync/sqlite3.wasm').toString(),
        workerUri: base
            .resolve('powersync/powersync_db.worker.js')
            .replace(queryParameters: {'v': boardWorkerVersion})
            .toString(),
      ),
    ),
  );
  try {
    await db.initialize().timeout(const Duration(seconds: 15));
    return db;
  } catch (_) {
    unawaited(
      db.close().timeout(const Duration(seconds: 5)).catchError((Object _) {}),
    );
    rethrow;
  }
}

PowerSyncCredentials boardSyncCredentials(
  AppJsonClient client,
  Map<String, dynamic> data, {
  required String userId,
  String? syncScope,
}) {
  return PowerSyncCredentials.fromJson(
    SyncCredentialScope(
      serviceOrigin: client.origin,
      appId: 'board_game_agent',
      userId: userId,
      syncScope: syncScope,
      proxyEndpoint: client.baseUri.path == '/api/'
          ? client.baseUri.resolve('powersync/')
          : null,
    ).validate(data),
  );
}
