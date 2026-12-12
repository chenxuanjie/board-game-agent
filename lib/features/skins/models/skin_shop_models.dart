import '../../../core/theme/color_scheme_option.dart';

/// Extensible customization slots managed by the Skin Shop.
///
/// Composer and workspace skins are independent, including their defaults.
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

/// Annual recurring date range (inclusive, in local calendar time) during which
/// a cosmetic skin is temporarily free to use.
class SkinSeasonalFreeWindow {
  const SkinSeasonalFreeWindow({
    required this.startMonth,
    required this.startDay,
    required this.endMonth,
    required this.endDay,
  });

  final int startMonth;
  final int startDay;
  final int endMonth;
  final int endDay;

  bool isActiveOn(DateTime date) {
    final DateTime local = date.toLocal();
    final int current = local.month * 100 + local.day;
    final int start = startMonth * 100 + startDay;
    final int end = endMonth * 100 + endDay;
    if (start <= end) {
      return current >= start && current <= end;
    }
    return current >= start || current <= end;
  }

  /// Stable identifier for the seasonal campaign cycle containing [date],
  /// e.g. `2026-11-25` for the 2026 Christmas window (Nov 25 – Dec 31).
  String cycleKeyFor(DateTime date) {
    final DateTime local = date.toLocal();
    final int current = local.month * 100 + local.day;
    final int start = startMonth * 100 + startDay;
    final int end = endMonth * 100 + endDay;
    final int cycleYear = (start > end && current <= end)
        ? local.year - 1
        : local.year;
    final String m = startMonth.toString().padLeft(2, '0');
    final String d = startDay.toString().padLeft(2, '0');
    return '$cycleYear-$m-$d';
  }
}

/// Declarative definition for one cosmetic skin inside [SkinShopCatalog].
class SkinDefinition {
  const SkinDefinition({
    required this.id,
    required this.slot,
    required this.nameZh,
    required this.nameEn,
    this.priceCoins = 0,
    this.recommendedTheme,
    this.isBuiltInDefault = false,
    this.seasonalFreeWindow,
    this.autoEquipOnFirstSeasonalVisit = false,
  });

  final String id;
  final SkinSlot slot;
  final String nameZh;
  final String nameEn;
  final int priceCoins;

  /// Null indicates the skin adapts cleanly to every global theme.
  final ColorSchemeOption? recommendedTheme;
  final bool isBuiltInDefault;

  /// Optional annual limited-time free trial window (e.g. Nov 25 – Dec 31).
  final SkinSeasonalFreeWindow? seasonalFreeWindow;

  /// When true, automatically equips this skin once per seasonal cycle when a
  /// user first enters/signs in during [seasonalFreeWindow] while on the
  /// default skin, without consuming coins or the first-free-pick reward.
  final bool autoEquipOnFirstSeasonalVisit;

  bool isSeasonalFreeOn(DateTime now) =>
      seasonalFreeWindow?.isActiveOn(now) ?? false;

  String? seasonalAutoKeyFor(DateTime now) {
    final SkinSeasonalFreeWindow? window = seasonalFreeWindow;
    if (window == null || !window.isActiveOn(now)) return null;
    return '$id:${window.cycleKeyFor(now)}';
  }

  String localizedName(bool isChinese) => isChinese ? nameZh : nameEn;
}

/// Static skin catalog organized by [SkinSlot].
abstract final class SkinShopCatalog {
  static const int dailyCheckInReward = 50;

  /// Annual Christmas season free-trial window: one month before Christmas
  /// (Nov 25) through New Year's Eve (Dec 31), inclusive.
  static const SkinSeasonalFreeWindow christmasFreeWindow =
      SkinSeasonalFreeWindow(
        startMonth: 11,
        startDay: 25,
        endMonth: 12,
        endDay: 31,
      );

  static const String composerDefaultId = 'composer_default';
  static const String composerFiresideId = 'composer_fireside_christmas';
  static const String composerFrostSnowId = 'composer_frost_snow';
  static const String composerAmalfiId = 'composer_amalfi_coast';

  static const composerSkyId = 'composer_clear_sky';
  static const noonSkyId = 'workspace_clear_sky';
  static const sunlitPoolId = 'workspace_sunlit_pool';
  static const morningSkyId = 'workspace_morning_sky';

  static const List<SkinDefinition> all = <SkinDefinition>[
    SkinDefinition(
      id: composerDefaultId,
      slot: SkinSlot.composer,
      nameZh: '默认极简',
      nameEn: 'Clean Default',
      priceCoins: 0,
      recommendedTheme: null,
      isBuiltInDefault: true,
    ),
    SkinDefinition(
      id: composerFiresideId,
      slot: SkinSlot.composer,
      nameZh: '壁炉圣诞夜',
      nameEn: 'Fireside Christmas',
      priceCoins: 50,
      recommendedTheme: ColorSchemeOption.warmwoodStudy,
    ),
    SkinDefinition(
      id: composerFrostSnowId,
      slot: SkinSlot.composer,
      nameZh: '冰霜落雪',
      nameEn: 'Frost & Snow Dust',
      priceCoins: 100,
      recommendedTheme: ColorSchemeOption.spatialCinema,
      seasonalFreeWindow: christmasFreeWindow,
      autoEquipOnFirstSeasonalVisit: true,
    ),
    SkinDefinition(
      id: composerAmalfiId,
      slot: SkinSlot.composer,
      nameZh: '阿马尔菲海岸',
      nameEn: 'Amalfi Coast',
      priceCoins: 100,
      recommendedTheme: null,
    ),
    SkinDefinition(
      id: composerSkyId,
      slot: SkinSlot.composer,
      nameZh: '晴空流云',
      nameEn: 'Clear Sky',
    ),
    SkinDefinition(
      id: 'workspace_backdrop_default',
      slot: SkinSlot.workspaceBackdrop,
      nameZh: '默认背景',
      nameEn: 'Default backdrop',
      isBuiltInDefault: true,
    ),
    SkinDefinition(
      id: noonSkyId,
      slot: SkinSlot.workspaceBackdrop,
      nameZh: '午后晴空',
      nameEn: 'Afternoon Sky',
    ),
    SkinDefinition(
      id: morningSkyId,
      slot: SkinSlot.workspaceBackdrop,
      nameZh: '晨曦淡蓝',
      nameEn: 'Morning Sky',
    ),
    SkinDefinition(
      id: sunlitPoolId,
      slot: SkinSlot.workspaceBackdrop,
      nameZh: '日光泳池',
      nameEn: 'Sunlit Pool',
    ),
  ];

  static final Map<String, SkinDefinition> _byId = <String, SkinDefinition>{
    for (final SkinDefinition skin in all) skin.id: skin,
  };

  static final Set<String> builtInDefaultIds = <String>{
    // Included skins are available without spending the first-free-pick reward.
    composerSkyId, noonSkyId, morningSkyId, sunlitPoolId,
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

/// Serializable user inventory, coin wallet, daily check-in progress, seasonal
/// auto-equip markers, and per-slot equipped skins.
class SkinShopState {
  SkinShopState({
    this.coins = 0,
    this.freeClaimUsed = false,
    this.lastCheckInDate,
    this.checkInStreak = 0,
    Set<String>? ownedSkinIds,
    Map<SkinSlot, String>? equippedBySlot,
    Set<String>? autoAppliedSeasonalKeys,
  }) : ownedSkinIds = Set<String>.unmodifiable(<String>{
         ...SkinShopCatalog.builtInDefaultIds,
         ...?ownedSkinIds,
       }),
       equippedBySlot = Map<SkinSlot, String>.unmodifiable(<SkinSlot, String>{
         for (final SkinSlot slot in SkinSlot.values) slot: slot.defaultSkinId,
         ...?equippedBySlot,
       }),
       autoAppliedSeasonalKeys = Set<String>.unmodifiable(<String>{
         ...?autoAppliedSeasonalKeys,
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
        final SkinDefinition? skin = SkinShopCatalog.byId(skinId);
        final bool validSlotSkin =
            slot != null &&
            skin != null &&
            skin.slot == slot &&
            (owned.contains(skinId) || skin.seasonalFreeWindow != null);
        if (validSlotSkin) {
          equipped[slot] = skinId;
        }
      }
    }
    final Set<String> autoApplied = <String>{
      if (map['autoAppliedSeasonalKeys'] is List)
        ...(map['autoAppliedSeasonalKeys'] as List).whereType<String>(),
    };
    return SkinShopState(
      coins: rawCoins < 0 ? 0 : rawCoins,
      freeClaimUsed: freeClaimUsed,
      lastCheckInDate: lastDate,
      checkInStreak: streak < 0 ? 0 : streak,
      ownedSkinIds: owned,
      equippedBySlot: equipped,
      autoAppliedSeasonalKeys: autoApplied,
    );
  }

  final int coins;
  final bool freeClaimUsed;
  final String? lastCheckInDate;
  final int checkInStreak;
  final Set<String> ownedSkinIds;
  final Map<SkinSlot, String> equippedBySlot;
  final Set<String> autoAppliedSeasonalKeys;

  bool get canClaimFree => !freeClaimUsed;

  /// Whether the user permanently owns [skinId] (independent of temporary
  /// seasonal free-trial windows).
  bool isOwned(String skinId) =>
      SkinShopCatalog.builtInDefaultIds.contains(skinId) ||
      ownedSkinIds.contains(skinId);

  /// Whether [skinId] is currently in an active limited-time free window.
  bool isSeasonalFree(String skinId, {DateTime? now}) =>
      SkinShopCatalog.byId(skinId)?.isSeasonalFreeOn(now ?? DateTime.now()) ??
      false;

  /// Whether [skinId] can currently be equipped (permanently owned OR active
  /// limited-time seasonal free trial).
  bool isUsable(String skinId, {DateTime? now}) =>
      isOwned(skinId) || isSeasonalFree(skinId, now: now);

  String equippedIdFor(SkinSlot slot, {DateTime? now}) {
    final String id = equippedBySlot[slot] ?? slot.defaultSkinId;
    if (SkinShopCatalog.byId(id) == null) return slot.defaultSkinId;
    return isUsable(id, now: now) ? id : slot.defaultSkinId;
  }

  SkinDefinition equippedSkinFor(SkinSlot slot, {DateTime? now}) =>
      SkinShopCatalog.byId(equippedIdFor(slot, now: now)) ??
      SkinShopCatalog.defaultForSlot(slot);

  int missingCoinsFor(SkinDefinition skin, {bool allowFreeClaim = true}) {
    if (isOwned(skin.id) || (allowFreeClaim && canClaimFree)) return 0;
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
    Set<String>? autoAppliedSeasonalKeys,
  }) => SkinShopState(
    coins: coins ?? this.coins,
    freeClaimUsed: freeClaimUsed ?? this.freeClaimUsed,
    lastCheckInDate: lastCheckInDate ?? this.lastCheckInDate,
    checkInStreak: checkInStreak ?? this.checkInStreak,
    ownedSkinIds: ownedSkinIds ?? this.ownedSkinIds,
    equippedBySlot: equippedBySlot ?? this.equippedBySlot,
    autoAppliedSeasonalKeys:
        autoAppliedSeasonalKeys ?? this.autoAppliedSeasonalKeys,
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    'schemaVersion': 2,
    'coins': coins,
    'freeClaimUsed': freeClaimUsed,
    'lastCheckInDate': lastCheckInDate,
    'checkInStreak': checkInStreak,
    'ownedSkinIds': ownedSkinIds.toList(growable: false),
    'equippedBySlot': <String, String>{
      for (final MapEntry<SkinSlot, String> entry in equippedBySlot.entries)
        entry.key.code: entry.value,
    },
    'autoAppliedSeasonalKeys': autoAppliedSeasonalKeys.toList(growable: false),
  };
}
