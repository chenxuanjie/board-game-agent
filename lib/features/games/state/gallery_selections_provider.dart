import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../app/state/personal_projection.dart';
import '../models/game_info.dart';

final gallerySelectionsProvider =
    NotifierProvider<GallerySelections, Map<String, String>>(
      GallerySelections.new,
    );

final class GallerySelections extends PersonalProjection<Map<String, String>> {
  @override
  String get participantId => 'gallery';
  @override
  Map<String, String> initial() => const {};
  Future<void>? _tail;
  @override
  Future<void> drainLocalWrites() async {
    await _tail;
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final next = await scope.preferences.loadGameGallerySelections();
    return () {
      state = Map.unmodifiable(next);
    };
  }

  int gameGalleryIndex(GameInfo game, List<String> paths) {
    final path = state[game.slug];
    final index = path == null ? -1 : paths.indexOf(path);
    return index < 0 ? 0 : index;
  }

  Future<void> rememberGameGalleryImage(GameInfo game, String path) {
    if (!allowed || path.isEmpty) return Future.value();
    final current = scope;
    final write = (_tail ?? Future<void>.value()).then((_) async {
      await current.preferences.saveGameGallerySelection(game.slug, path);
      if (ref.mounted && scope == current) {
        state = Map.unmodifiable({...state, game.slug: path});
      }
    });
    _tail = write.catchError((Object _) {});
    return write;
  }
}
