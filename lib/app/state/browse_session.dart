import '../../features/games/models/game_info.dart';

/// Account-local presentation state, kept only for this application run.
/// Resource/cache and account synchronization never serialize this object.
class BrowseSession {
  String destination = 'home';
  String detailReturn = 'games';
  LibraryBrowseState library = LibraryBrowseState();
  final Map<String, double> pageOffsets = {};

  void reset() {
    destination = 'home';
    detailReturn = 'games';
    library = LibraryBrowseState();
    pageOffsets.clear();
  }
}

class LibraryBrowseState {
  String query = '';
  int category = 0;
  String sort = 'catalog';
  String? player, duration, weight;
  double? minScore;
  final Set<String> types = {};
  final Set<String> revealed = {};
  String? anchorId;
  int anchorIndex = 0;
  double anchorDelta = 0;
  double offset = 0;
  int positionRevision = 0;

  bool get hasFilters =>
      player != null ||
      duration != null ||
      weight != null ||
      minScore != null ||
      types.isNotEmpty;

  void resetPosition() {
    positionRevision++;
    anchorId = null;
    anchorIndex = 0;
    anchorDelta = offset = 0;
  }

  void clearFilters() {
    player = duration = weight = null;
    minScore = null;
    types.clear();
    sort = 'catalog';
    resetPosition();
  }

  void reset() {
    query = '';
    category = 0;
    clearFilters();
    revealed.clear();
  }

  static const categories = [
    'all',
    'strategy',
    'family',
    'party',
    'cooperative',
    'two_player',
  ];

  List<GameInfo> filter(List<GameInfo> source) {
    final needle = query.trim().toLowerCase();
    final result = source.where((game) {
      if (category > 0 &&
          category < categories.length &&
          !(category == 5
              ? game.supportedPlayers.contains(2)
              : game.browseCategories.contains(categories[category]))) {
        return false;
      }
      if (needle.isNotEmpty && !game.searchText.contains(needle)) {
        return false;
      }
      if (player != null &&
          !(player == '5+'
              ? game.supportedPlayers.any((p) => p >= 5)
              : game.supportedPlayers.contains(int.tryParse(player!)))) {
        return false;
      }
      final facts = game.browseFacts;
      if (types.isNotEmpty && !types.any(facts.types.contains)) return false;
      if (minScore != null && (game.numericScore ?? -1) < minScore!) {
        return false;
      }
      if (weight != null && !facts.weights.contains(weight)) return false;
      if (duration != null) {
        final time = facts.minutes;
        if (time == null) return false;
        return switch (duration) {
          '<30' => time.min < 30,
          '30-60' => time.max >= 30 && time.min <= 60,
          '60-120' => time.max >= 60 && time.min <= 120,
          '>120' => time.max > 120,
          _ => true,
        };
      }
      return true;
    }).toList();
    if (sort == 'name') result.sort((a, b) => a.title.compareTo(b.title));
    if (sort == 'score') {
      result.sort(
        (a, b) => (b.numericScore ?? -1).compareTo(a.numericScore ?? -1),
      );
    }
    return result;
  }
}
