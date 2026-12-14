part of '../app_controller.dart';

extension AppSkinShopController on AppController {
  SkinShopState get skinShopState => _skinShopState;

  int get skinCoins => _skinShopState.coins;

  bool get canClaimFreeSkin => _skinShopState.canClaimFree;

  bool hasCheckedInSkinShopToday({DateTime? now}) =>
      _skinShopState.hasCheckedInOn(now ?? DateTime.now());

  int get skinCheckInStreak => _skinShopState.checkInStreak;

  String equippedSkinIdFor(SkinSlot slot, {DateTime? now}) =>
      _skinShopState.equippedIdFor(slot, now: now);

  SkinDefinition equippedSkinFor(SkinSlot slot, {DateTime? now}) =>
      _skinShopState.equippedSkinFor(slot, now: now);

  bool isSkinOwned(String skinId) => _skinShopState.isOwned(skinId);

  bool isSkinSeasonalFree(String skinId, {DateTime? now}) =>
      _skinShopState.isSeasonalFree(skinId, now: now);

  bool isSkinUsable(String skinId, {DateTime? now}) =>
      _skinShopState.isUsable(skinId, now: now);

  bool hasActiveSeasonalFreeSkin({DateTime? now}) {
    final DateTime clock = now ?? DateTime.now();
    return SkinShopCatalog.all.any(
      (SkinDefinition skin) =>
          !_skinShopState.isOwned(skin.id) && skin.isSeasonalFreeOn(clock),
    );
  }

  /// Automatically equips any active limited-time seasonal skin marked with
  /// [SkinDefinition.autoEquipOnFirstSeasonalVisit] once per seasonal cycle
  /// when the user first opens or signs in during the window while still on the
  /// slot's default skin. Never consumes coins or the first-free-pick reward,
  /// and never overrides a choice once recorded for that cycle.
  Future<bool> applySeasonalSkinAutoEquip({
    DateTime? now,
    bool notify = true,
  }) async {
    if (preparingUpdate) return false;
    final next = _withSeasonalSkinAutoEquip(
      _skinShopState,
      now ?? DateTime.now(),
    );
    if (identical(next, _skinShopState)) return false;
    _skinShopState = next;
    if (notify) _notifyListeners();
    try {
      await _preferencesService.saveSkinShopState(next);
    } catch (_) {
      // Keep the seasonal auto-equip in memory even if storage is momentarily unavailable.
    }
    return true;
  }

  SkinShopState _withSeasonalSkinAutoEquip(SkinShopState state, DateTime now) {
    bool changed = false;
    final Map<SkinSlot, String> nextEquipped = <SkinSlot, String>{
      ...state.equippedBySlot,
    };
    final Set<String> nextAutoKeys = <String>{...state.autoAppliedSeasonalKeys};

    for (final SkinDefinition skin in SkinShopCatalog.all) {
      if (!skin.autoEquipOnFirstSeasonalVisit) continue;
      final String? autoKey = skin.seasonalAutoKeyFor(now);
      if (autoKey == null || nextAutoKeys.contains(autoKey)) continue;
      nextAutoKeys.add(autoKey);
      changed = true;
      final String currentId = state.equippedIdFor(skin.slot, now: now);
      if (currentId == skin.slot.defaultSkinId) {
        nextEquipped[skin.slot] = skin.id;
      }
    }

    if (!changed) return state;
    return state.copyWith(
      equippedBySlot: nextEquipped,
      autoAppliedSeasonalKeys: nextAutoKeys,
    );
  }

  Future<SkinCheckInResult> checkInForSkinCoins({DateTime? now}) async {
    if (preparingUpdate) throw StateError('正在准备安装更新，请稍后重试');
    final DateTime clock = (now ?? DateTime.now()).toLocal();
    final String todayKey = SkinShopState.formatDateKey(clock);
    if (_skinShopState.lastCheckInDate == todayKey) {
      return SkinCheckInResult(
        succeeded: false,
        rewardCoins: 0,
        newBalance: _skinShopState.coins,
        streak: _skinShopState.checkInStreak,
      );
    }
    final String yesterdayKey = SkinShopState.formatDateKey(
      clock.subtract(const Duration(days: 1)),
    );
    final int nextStreak = _skinShopState.lastCheckInDate == yesterdayKey
        ? _skinShopState.checkInStreak + 1
        : 1;
    const int reward = SkinShopCatalog.dailyCheckInReward;
    final SkinShopState next = _skinShopState.copyWith(
      coins: _skinShopState.coins + reward,
      lastCheckInDate: todayKey,
      checkInStreak: nextStreak,
    );
    _skinShopState = next;
    _notifyListeners();
    await _preferencesService.saveSkinShopState(next);
    return SkinCheckInResult(
      succeeded: true,
      rewardCoins: reward,
      newBalance: next.coins,
      streak: next.checkInStreak,
    );
  }

  /// Permanently unlocks a skin using the user's one-time free pick when
  /// [allowFreeClaim] is true and available, or using accumulated coins.
  Future<SkinUnlockOutcome> unlockSkin(
    String skinId, {
    bool allowFreeClaim = true,
  }) async {
    if (preparingUpdate) throw StateError('正在准备安装更新，请稍后重试');
    final SkinDefinition? skin = SkinShopCatalog.byId(skinId);
    if (skin == null) return SkinUnlockOutcome.notFound;
    if (_skinShopState.isOwned(skinId)) {
      return SkinUnlockOutcome.alreadyOwned;
    }

    final SkinShopState next;
    final SkinUnlockOutcome outcome;
    if (allowFreeClaim && _skinShopState.canClaimFree) {
      next = _skinShopState.copyWith(
        freeClaimUsed: true,
        ownedSkinIds: <String>{..._skinShopState.ownedSkinIds, skinId},
      );
      outcome = SkinUnlockOutcome.claimedFree;
    } else if (_skinShopState.coins >= skin.priceCoins) {
      next = _skinShopState.copyWith(
        coins: _skinShopState.coins - skin.priceCoins,
        ownedSkinIds: <String>{..._skinShopState.ownedSkinIds, skinId},
      );
      outcome = SkinUnlockOutcome.unlockedWithCoins;
    } else {
      return SkinUnlockOutcome.insufficientCoins;
    }

    _skinShopState = next;
    _notifyListeners();
    await _preferencesService.saveSkinShopState(next);
    return outcome;
  }

  /// Equips an owned or currently seasonal-free skin for [slot], optionally
  /// switching the global theme when the user confirms a theme recommendation.
  Future<void> equipSkin(
    SkinSlot slot,
    String skinId, {
    ColorSchemeOption? switchThemeTo,
    DateTime? now,
  }) async {
    if (preparingUpdate) throw StateError('正在准备安装更新，请稍后重试');
    final DateTime clock = now ?? DateTime.now();
    if (!_skinShopState.isUsable(skinId, now: clock)) return;
    final Map<SkinSlot, String> nextEquipped = <SkinSlot, String>{
      ..._skinShopState.equippedBySlot,
      slot: skinId,
    };
    final SkinShopState next = _skinShopState.copyWith(
      equippedBySlot: nextEquipped,
    );
    final bool skinChanged =
        _skinShopState.equippedIdFor(slot, now: clock) != skinId ||
        _skinShopState.equippedBySlot[slot] != skinId;
    if (skinChanged) {
      _skinShopState = next;
      _notifyListeners();
      await _preferencesService.saveSkinShopState(next);
    }
    if (switchThemeTo != null && _colorScheme != switchThemeTo) {
      await setColorScheme(switchThemeTo);
    }
  }
}
