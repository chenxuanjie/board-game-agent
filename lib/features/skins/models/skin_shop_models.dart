import '../../../core/theme/color_scheme_option.dart';

/// Extensible customization slots managed by the Skin Shop.
///
/// Only [composer] carries purchasable/claimable skins initially; additional
/// slots are modeled up front so future cosmetic categories (chat bubbles,
/// workspace backdrops, board-game card frames) drop in without changing state
/// persistence or shop routing.
enum SkinSlot {
  composer(code: 'composer', defaultSkinId: 'composer_default'),
  chatBubble(code: 'chat_bubble', defaultSkinId: 'chat_bubble_default'),
  workspaceBackdrop(
    code: 'workspace_backdrop',
    defaultSkinId: 'workspace_backdrop_default',
  ),
  gameCard(code: 'game_card', defaultSkinId: 'game_card_default');

  const SkinSlot({required this.code, required this.defaultSkinId});

  final String code;
  final String defaultSkinId;

  static SkinSlot? fromCode(String? code) {
    for (final SkinSlot slot in SkinSlot.values) {
      if (slot.code == code) return slot;
    }
    return null;
  }
}

/// Declarative definition for one cosmetic skin inside [SkinShopCatalog].
class SkinDefinition {
  const SkinDefinition({
    required this.id,
    required this.slot,
    required this.nameZh,
    required this.nameEn,
    required this.taglineZh,
    required this.taglineEn,
    this.badgeZh,
    this.badgeEn,
    this.priceCoins = 0,
    this.recommendedTheme,
    this.isBuiltInDefault = false,
  });

  final String id;
  final SkinSlot slot;
  final String nameZh;
  final String nameEn;
  final String taglineZh;
  final String taglineEn;
  final String? badgeZh;
  final String? badgeEn;
  final int priceCoins;

  /// Null indicates the skin adapts cleanly to every global theme.
  final ColorSchemeOption? recommendedTheme;
  final bool isBuiltInDefault;

  String localizedName(bool isChinese) => isChinese ? nameZh : nameEn;

  String localizedTagline(bool isChinese) => isChinese ? taglineZh : taglineEn;

  String? localizedBadge(bool isChinese) => isChinese ? badgeZh : badgeEn;
}

/// Static skin catalog organized by [SkinSlot].
abstract final class SkinShopCatalog {
  static const int dailyCheckInReward = 50;

  static const String composerDefaultId = 'composer_default';
  static const String composerFiresideId = 'composer_fireside_christmas';
  static const String composerFrostSnowId = 'composer_frost_snow';
  static const String composerCinemaStarlightId = 'composer_cinema_starlight';
  static const String composerParchmentId = 'composer_parchment_guild';

  static const List<SkinDefinition> all = <SkinDefinition>[
    SkinDefinition(
      id: composerDefaultId,
      slot: SkinSlot.composer,
      nameZh: '默认极简',
      nameEn: 'Clean Default',
      taglineZh: '原生克制外观，零额外特效开销',
      taglineEn: 'Crisp native composer with zero extra effects',
      priceCoins: 0,
      recommendedTheme: null,
      isBuiltInDefault: true,
    ),
    SkinDefinition(
      id: composerFiresideId,
      slot: SkinSlot.composer,
      nameZh: '壁炉圣诞夜',
      nameEn: 'Fireside Christmas',
      taglineZh: '底部壁炉暖渊、反重力鎏金余烬与指尖擦雾星纹',
      taglineEn:
          'Warm hearth underglow, rising gilded embers, and frosted glass',
      badgeZh: '限定动效',
      badgeEn: 'Animated',
      priceCoins: 200,
      recommendedTheme: ColorSchemeOption.warmwoodStudy,
    ),
    SkinDefinition(
      id: composerFrostSnowId,
      slot: SkinSlot.composer,
      nameZh: '冰霜落雪',
      nameEn: 'Frost & Snow Dust',
      taglineZh: '局部冬日飘雪帘、可拂散顶边积雪脊与黑曜石窗花冰霜',
      taglineEn:
          'Gentle snowfall curtain, brushable snow ridge, and frosted obsidian glass',
      badgeZh: '限定动效',
      badgeEn: 'Animated',
      priceCoins: 200,
      recommendedTheme: ColorSchemeOption.spatialCinema,
    ),
    SkinDefinition(
      id: composerCinemaStarlightId,
      slot: SkinSlot.composer,
      nameZh: '影院星轨',
      nameEn: 'Cinema Starlight',
      taglineZh: '深邃银幕底光与低饱和星红呼吸边框',
      taglineEn: 'Deep theatre underglow with subtle crimson breathing rim',
      badgeZh: '深色光效',
      badgeEn: 'Dark Glow',
      priceCoins: 200,
      recommendedTheme: ColorSchemeOption.spatialCinema,
    ),
    SkinDefinition(
      id: composerParchmentId,
      slot: SkinSlot.composer,
      nameZh: '羊皮纸桌游局',
      nameEn: 'Parchment Table',
      taglineZh: '温润手绘羊皮纸质感与复古烫金骰子角标',
      taglineEn: 'Tactile tabletop parchment surface with brass corner trim',
      badgeZh: '质感材质',
      badgeEn: 'Textured',
      priceCoins: 150,
      recommendedTheme: ColorSchemeOption.warmwoodStudy,
    ),
  ];

  static final Map<String, SkinDefinition> _byId = <String, SkinDefinition>{
    for (final SkinDefinition skin in all) skin.id: skin,
  };

  static final Set<String> builtInDefaultIds = <String>{
    for (final SkinSlot slot in SkinSlot.values) slot.defaultSkinId,
    for (final SkinDefinition skin in all)
      if (skin.isBuiltInDefault) skin.id,
  };

  static SkinDefinition? byId(String id) => _byId[id];

  static List<SkinDefinition> forSlot(SkinSlot slot) => all
      .where((SkinDefinition skin) => skin.slot == slot)
      .toList(growable: false);

  static bool slotHasLiveItems(SkinSlot slot) =>
      all.any((SkinDefinition skin) => skin.slot == slot);

  static SkinDefinition defaultForSlot(SkinSlot slot) =>
      _byId[slot.defaultSkinId] ??
      SkinDefinition(
        id: slot.defaultSkinId,
        slot: slot,
        nameZh: '默认极简',
        nameEn: 'Default',
        taglineZh: '应用默认视觉样式',
        taglineEn: 'Default application style',
        isBuiltInDefault: true,
      );
}

/// Outcome of attempting to unlock or claim a skin.
enum SkinUnlockOutcome {
  claimedFree,
  unlockedWithCoins,
  alreadyOwned,
  insufficientCoins,
  notFound,
}

/// Result returned after attempting a daily coin check-in.
class SkinCheckInResult {
  const SkinCheckInResult({
    required this.succeeded,
    required this.rewardCoins,
    required this.newBalance,
    required this.streak,
  });

  final bool succeeded;
  final int rewardCoins;
  final int newBalance;
  final int streak;
}

/// Serializable user inventory, coin wallet, daily check-in progress, and
/// per-slot equipped skins.
class SkinShopState {
  SkinShopState({
    this.coins = 0,
    this.freeClaimUsed = false,
    this.lastCheckInDate,
    this.checkInStreak = 0,
    Set<String>? ownedSkinIds,
    Map<SkinSlot, String>? equippedBySlot,
  }) : ownedSkinIds = Set<String>.unmodifiable(<String>{
         ...SkinShopCatalog.builtInDefaultIds,
         ...?ownedSkinIds,
       }),
       equippedBySlot = Map<SkinSlot, String>.unmodifiable(<SkinSlot, String>{
         for (final SkinSlot slot in SkinSlot.values) slot: slot.defaultSkinId,
         ...?equippedBySlot,
       });

  factory SkinShopState.initial() => SkinShopState();

  factory SkinShopState.fromMap(Map<String, dynamic> map) {
    final int rawCoins = map['coins'] is num
        ? (map['coins'] as num).toInt()
        : 0;
    final bool freeClaimUsed = map['freeClaimUsed'] == true;
    final String? lastDate =
        map['lastCheckInDate'] is String &&
            (map['lastCheckInDate'] as String).trim().isNotEmpty
        ? (map['lastCheckInDate'] as String).trim()
        : null;
    final int streak = map['checkInStreak'] is num
        ? (map['checkInStreak'] as num).toInt()
        : 0;
    final Set<String> owned = <String>{
      ...SkinShopCatalog.builtInDefaultIds,
      if (map['ownedSkinIds'] is List)
        ...(map['ownedSkinIds'] as List).whereType<String>(),
    };
    final Map<SkinSlot, String> equipped = <SkinSlot, String>{
      for (final SkinSlot slot in SkinSlot.values) slot: slot.defaultSkinId,
    };
    if (map['equippedBySlot'] is Map) {
      final Map<Object?, Object?> rawEquipped =
          map['equippedBySlot'] as Map<Object?, Object?>;
      for (final MapEntry<Object?, Object?> entry in rawEquipped.entries) {
        if (entry.key is! String || entry.value is! String) continue;
        final SkinSlot? slot = SkinSlot.fromCode(entry.key as String);
        final String skinId = entry.value as String;
        if (slot != null && owned.contains(skinId)) {
          equipped[slot] = skinId;
        }
      }
    }
    return SkinShopState(
      coins: rawCoins < 0 ? 0 : rawCoins,
      freeClaimUsed: freeClaimUsed,
      lastCheckInDate: lastDate,
      checkInStreak: streak < 0 ? 0 : streak,
      ownedSkinIds: owned,
      equippedBySlot: equipped,
    );
  }

  final int coins;
  final bool freeClaimUsed;
  final String? lastCheckInDate;
  final int checkInStreak;
  final Set<String> ownedSkinIds;
  final Map<SkinSlot, String> equippedBySlot;

  bool get canClaimFree => !freeClaimUsed;

  bool isOwned(String skinId) =>
      SkinShopCatalog.builtInDefaultIds.contains(skinId) ||
      ownedSkinIds.contains(skinId);

  String equippedIdFor(SkinSlot slot) {
    final String id = equippedBySlot[slot] ?? slot.defaultSkinId;
    return isOwned(id) ? id : slot.defaultSkinId;
  }

  SkinDefinition equippedSkinFor(SkinSlot slot) =>
      SkinShopCatalog.byId(equippedIdFor(slot)) ??
      SkinShopCatalog.defaultForSlot(slot);

  int missingCoinsFor(SkinDefinition skin) {
    if (isOwned(skin.id) || canClaimFree) return 0;
    final int diff = skin.priceCoins - coins;
    return diff > 0 ? diff : 0;
  }

  bool hasCheckedInOn(DateTime now) => lastCheckInDate == formatDateKey(now);

  static String formatDateKey(DateTime dt) {
    final DateTime local = dt.toLocal();
    final String y = local.year.toString().padLeft(4, '0');
    final String m = local.month.toString().padLeft(2, '0');
    final String d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  SkinShopState copyWith({
    int? coins,
    bool? freeClaimUsed,
    String? lastCheckInDate,
    int? checkInStreak,
    Set<String>? ownedSkinIds,
    Map<SkinSlot, String>? equippedBySlot,
  }) => SkinShopState(
    coins: coins ?? this.coins,
    freeClaimUsed: freeClaimUsed ?? this.freeClaimUsed,
    lastCheckInDate: lastCheckInDate ?? this.lastCheckInDate,
    checkInStreak: checkInStreak ?? this.checkInStreak,
    ownedSkinIds: ownedSkinIds ?? this.ownedSkinIds,
    equippedBySlot: equippedBySlot ?? this.equippedBySlot,
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    'schemaVersion': 1,
    'coins': coins,
    'freeClaimUsed': freeClaimUsed,
    'lastCheckInDate': lastCheckInDate,
    'checkInStreak': checkInStreak,
    'ownedSkinIds': ownedSkinIds.toList(growable: false),
    'equippedBySlot': <String, String>{
      for (final MapEntry<SkinSlot, String> entry in equippedBySlot.entries)
        entry.key.code: entry.value,
    },
  };
}
