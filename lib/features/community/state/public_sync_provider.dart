import 'package:app_client/app_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../identity/state/service_connection_provider.dart';
import '../../settings/services/public_release_monitor.dart';
import '../services/board_public_sync.dart';
import 'game_comments_provider.dart';

final publicReleaseMonitorProvider =
    NotifierProvider<ReleaseMonitorBinding, PublicReleaseMonitor?>(
      ReleaseMonitorBinding.new,
    );

final class ReleaseMonitorBinding extends Notifier<PublicReleaseMonitor?> {
  @override
  PublicReleaseMonitor? build() => null;
  void attach(PublicReleaseMonitor? monitor) => state = monitor;
}

final publicSyncProvider = NotifierProvider<PublicSync, String?>(
  PublicSync.new,
);

/// One public subscription per origin, independent of authentication changes.
final class PublicSync extends Notifier<String?> {
  @override
  String? build() => null;
  BoardPublicSync? _sync;
  int _generation = 0;
  bool _foreground = true;
  PublicSyncFactory? _factory;
  AppJsonClient? _client;
  Future<void> Function(int?)? _refreshLibrary;
  Future<void> Function()? _refreshStatistics;
  Future<void>? _starting;
  String? get error => state;
  Future<void> connect({
    required AppJsonClient client,
    required PublicSyncFactory factory,
    required Future<void> Function(int?) refreshLibrary,
    required Future<void> Function() refreshStatistics,
  }) {
    _factory = factory;
    _client = client;
    _refreshLibrary = refreshLibrary;
    _refreshStatistics = refreshStatistics;
    return retry();
  }

  Future<void> _start(AppJsonClient client) async {
    final generation = ++_generation;
    bool valid() =>
        ref.mounted &&
        generation == _generation &&
        ref.read(serviceConnectionProvider)?.origin == client.origin;
    BoardPublicSync? next;
    try {
      next = await _factory!(
        client: client,
        active: valid,
        onStatusChanged: () {
          if (valid()) state = _sync?.error;
        },
        refreshPublications: (publications) async {
          if (!valid()) throw StateError('Public service changed');
          int? revision;
          for (final item in publications.where(
            (item) => item.topic == 'catalog',
          )) {
            if (revision == null || item.revision > revision) {
              revision = item.revision;
            }
          }
          await Future.wait<void>([
            if (publications.isEmpty || revision != null)
              _refreshLibrary!(revision),
            if (ref.read(publicReleaseMonitorProvider) case final monitor?)
              monitor.refresh(client.origin, publications),
          ]);
          if (!valid()) throw StateError('Public service changed');
        },
        refresh: (statistics, games) async {
          if (!valid()) throw StateError('Account changed');
          if (statistics) await _refreshStatistics!();
          if (!valid()) throw StateError('Public service changed');
          final comments = ref.read(commentsControllerProvider);
          if (comments != null) {
            await comments.initialize();
            if (!valid()) throw StateError('Account changed');
            if (comments.pending || comments.error != null) {
              await comments.synchronize();
            } else if (games.any(comments.watchedGames.contains)) {
              await comments.refreshGames(games);
            }
            if (!valid() ||
                !identical(ref.read(commentsControllerProvider), comments) ||
                comments.error != null) {
              throw StateError('Comments unavailable');
            }
          }
        },
      );
      if (!valid()) {
        await next.close();
        return;
      }
      state = null;
      _sync = next;
      await next.start();
      if (valid() && !_foreground) await next.setForeground(false);
    } catch (_) {
      await next?.close().catchError((Object _) {});
      if (valid()) {
        if (identical(_sync, next)) _sync = null;
        state = '公共数据实时更新未完成，请重试';
      }
    }
  }

  Future<void> retry() => setForeground(true);
  Future<void> setForeground(bool enabled) async {
    _foreground = enabled;
    final sync = _sync;
    if (sync == null) {
      final client = _client;
      if (enabled && client != null) {
        final generation = _generation;
        await (_starting ??= _start(client).whenComplete(() {
          if (_generation == generation + 1) _starting = null;
        }));
      }
      return;
    }
    try {
      await sync.setForeground(enabled);
      if (ref.mounted && identical(sync, _sync)) state = sync.error;
    } catch (_) {
      if (ref.mounted && identical(sync, _sync)) state = '公共数据实时更新未完成，请重试';
    }
  }

  Future<void> stop() async {
    _generation++;
    final sync = _sync;
    _sync = null;
    _client = null;
    _starting = null;
    _refreshLibrary = null;
    _refreshStatistics = null;
    if (ref.mounted) state = null;
    await sync?.close().catchError((Object _) {});
  }
}
