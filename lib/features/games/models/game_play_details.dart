/// Optional catalog fields. Older cached editions only have recommended_player.
class GamePlayDetails {
  const GamePlayDetails({
    this.recommendedPlayers = const [],
    this.minimumAge,
    this.portability,
    this.tableSpace,
    this.cardSizes = const [],
    this.components = const [],
  });
  final List<int> recommendedPlayers;
  final int? minimumAge;
  final String? portability, tableSpace;
  final List<GameCardSize> cardSizes;
  final List<GameComponent> components;

  factory GamePlayDetails.fromCatalog(Map<String, dynamic> json) {
    final players = (json['recommended_players'] as List? ?? [])
        .whereType<int>()
        .where((p) => p > 0)
        .toSet();
    final single = json['recommended_player'] as int? ?? 0;
    if (players.isEmpty && single > 0) players.add(single);
    return GamePlayDetails(
      recommendedPlayers: List.unmodifiable(players.toList()..sort()),
      minimumAge: json['minimum_age'] as int?,
      portability: json['portability'] as String?,
      tableSpace: json['table_space'] as String?,
      cardSizes: List.unmodifiable(
        (json['card_sizes'] as List? ?? []).whereType<Map>().map(
          GameCardSize.fromCatalog,
        ),
      ),
      components: List.unmodifiable(
        (json['components'] as List? ?? []).whereType<Map>().map(
          GameComponent.fromCatalog,
        ),
      ),
    );
  }
}

class GameCardSize {
  GameCardSize.fromCatalog(Map json)
    : width = json['width_mm'] as num,
      height = json['height_mm'] as num,
      count = json['count'] as int?,
      sleeveWidth = json['sleeve']?['width_mm'] as num?,
      sleeveHeight = json['sleeve']?['height_mm'] as num?,
      specification = json['sleeve']?['specification'] as String?;
  final num width, height;
  final int? count;
  final num? sleeveWidth, sleeveHeight;
  final String? specification;
}

class GameComponent {
  GameComponent.fromCatalog(Map json)
    : name = Map.unmodifiable(Map<String, String>.from(json['name'] as Map)),
      count = json['count'] as int,
      unit = json['unit'] as String;
  final Map<String, String> name;
  final int count;
  final String unit;
}
