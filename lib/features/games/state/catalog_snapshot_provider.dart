import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/game_info.dart';

/// Phase 3 will move catalog loading here. Only a validated result is published.
final catalogSnapshotProvider =
    NotifierProvider<CatalogSnapshot, List<GameInfo>>(CatalogSnapshot.new);

final class CatalogSnapshot extends Notifier<List<GameInfo>> {
  @override
  List<GameInfo> build() => const [];
  void replace(List<GameInfo> games) => state = List.unmodifiable(games);
}
