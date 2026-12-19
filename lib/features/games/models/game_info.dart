import 'game_play_details.dart';
import '../../library/models/game_resource.dart';

class GameInfo {
  factory GameInfo.empty() {
    return GameInfo(
      id: '__empty__',
      slug: '__empty__',
      title: '暂无游戏',
      subtitle: '游戏资料尚未加载',
      aliases: const <String>[],
      designers: const <String>[],
      publishers: const <String>[],
      keywords: const <String>[],
      coverAssetPath: '',
      bannerAssetPath: '',
      galleryAssetPaths: const <String>[],
      cardAccent: 0xFF607D8B,
      score: '—',
      scoreCountLabel: '',
      browseCategories: const <String>[],
      releaseYear: '',
      categoryLine: '',
      learningDifficulty: '',
      perPlayerTime: '',
      setupTime: '',
      languageRequirement: '',
      supportedPlayers: const <int>[],
      recommendedPlayer: 0,
      rankBadges: const <String>[],
      rulebookAssetPath: '',
      faqAssetPath: '',
      knowledgeAssetPaths: const <String>[],
      heroTagline: '',
      assistantIntro: '',
      summary: '',
      mentorPitch: '',
      playTime: '',
      playerCount: '',
      complexity: '',
      roundFlow: const <String>[],
      assistantSkills: const <String>[],
      quickPrompts: const <String>[],
    );
  }

  GameInfo({
    required this.id,
    required this.slug,
    required this.title,
    required this.subtitle,
    this.editionLabel,
    List<String>? aliases,
    List<String>? designers,
    List<String>? publishers,
    List<String>? keywords,
    required this.coverAssetPath,
    required this.bannerAssetPath,
    List<String>? galleryAssetPaths,
    required this.cardAccent,
    required this.score,
    required this.scoreCountLabel,
    List<String>? browseCategories,
    required this.releaseYear,
    required this.categoryLine,
    required this.learningDifficulty,
    required this.perPlayerTime,
    required this.setupTime,
    required this.languageRequirement,
    required this.supportedPlayers,
    required this.recommendedPlayer,
    this.playDetails = const GamePlayDetails(),
    required this.rankBadges,
    required this.rulebookAssetPath,
    required this.faqAssetPath,
    List<String>? knowledgeAssetPaths,
    this.expansions = const [],
    List<GameResource>? resources,
    required this.heroTagline,
    required this.assistantIntro,
    required this.summary,
    required this.mentorPitch,
    required this.playTime,
    required this.playerCount,
    required this.complexity,
    required this.roundFlow,
    required this.assistantSkills,
    required this.quickPrompts,
  }) : aliases = List<String>.unmodifiable(aliases ?? const <String>[]),
       designers = List<String>.unmodifiable(designers ?? const <String>[]),
       publishers = List<String>.unmodifiable(publishers ?? const <String>[]),
       keywords = List<String>.unmodifiable(keywords ?? const <String>[]),
       browseCategories = List<String>.unmodifiable(
         browseCategories ?? const <String>[],
       ),
       galleryAssetPaths = List<String>.unmodifiable(
         (galleryAssetPaths ?? <String>[coverAssetPath, bannerAssetPath]).where(
           (path) => path.trim().isNotEmpty,
         ),
       ),
       knowledgeAssetPaths = List<String>.unmodifiable(
         (knowledgeAssetPaths ?? <String>[rulebookAssetPath, faqAssetPath])
             .where((path) => path.trim().isNotEmpty),
       ),
       resources = List<GameResource>.unmodifiable(
         resources ?? const <GameResource>[],
       );

  final String id;
  final String slug;
  final String title;
  final String subtitle;
  final String? editionLabel;
  final List<String> aliases;
  final List<String> designers;
  final List<String> publishers;
  final List<String> keywords;
  final String coverAssetPath;
  final String bannerAssetPath;
  final List<String> galleryAssetPaths;
  final int cardAccent;
  final String score;
  final String scoreCountLabel;

  /// Curated, language-independent categories used by mobile library filters.
  final List<String> browseCategories;
  final String releaseYear;
  final String categoryLine;
  final String learningDifficulty;
  final String perPlayerTime;
  final String setupTime;
  final String languageRequirement;
  final List<int> supportedPlayers;
  final int recommendedPlayer;
  final GamePlayDetails playDetails;
  final List<String> rankBadges;
  final String rulebookAssetPath;
  final String faqAssetPath;
  final List<String> knowledgeAssetPaths;
  final List<GameExpansion> expansions;
  final List<GameResource> resources;
  final String heroTagline;
  final String assistantIntro;
  final String summary;
  final String mentorPitch;
  final String playTime;
  final String playerCount;
  final String complexity;
  final List<String> roundFlow;
  final List<String> assistantSkills;
  final List<String> quickPrompts;
}

class GameExpansion {
  GameExpansion.fromMap(Map row)
    : display = Map<String, dynamic>.from(row['display'] as Map? ?? {}),
      year = row['release_year']?.toString() ?? '',
      id = row['expansion_id'] as String,
      defaultRuleset = row['default_ruleset'] as String?,
      titles = Map<String, String>.from(row['titles'] as Map),
      requires = List<String>.from(row['requires'] as List? ?? []),
      incompatible = List<String>.from(row['incompatible_with'] as List? ?? []),
      compatible = row['compatible_rulesets'] == 'all'
          ? const []
          : List<String>.from(row['compatible_rulesets'] as List? ?? []),
      status = row['status'] as String? ?? '',
      references = Map<String, dynamic>.from(
        row['incompatibility_refs'] as Map? ?? {},
      );
  final String id, status, year;
  final Map<String, dynamic> display;
  String get score => display['score']?.toString() ?? '';
  Map locale(bool zh) {
    final locales = display['locales'] as Map? ?? {};
    return locales[zh ? 'zhHans' : 'en'] as Map? ??
        locales['en'] as Map? ??
        locales['zhHans'] as Map? ??
        {};
  }

  String name(bool zh) => locale(zh)['title'] as String? ?? title(zh);

  final String? defaultRuleset;
  final Map<String, String> titles;
  final List<String> requires, incompatible, compatible;
  final Map<String, dynamic> references;
  String title(bool zh) =>
      titles[zh ? 'zhHans' : 'en'] ?? titles.values.firstOrNull ?? id;
}
