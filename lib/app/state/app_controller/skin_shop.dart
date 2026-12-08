part of '../app_controller.dart';

extension AppSkinShopController on AppController {
  SkinShopState get skinShopState => _skinShopState;

  int get skinCoins => _skinShopState.coins;

  bool get canClaimFreeSkin => _skinShopState.canClaimFree;

  bool hasCheckedInSkinShopToday({DateTime? now}) =>
      _skinShopState.hasCheckedInOn(now ?? DateTime.now());

  int get skinCheckInStreak => _skinShopState.checkInStreak;

  String equippedSkinIdFor(SkinSlot slot) => _skinShopState.equippedIdFor(slot);

  SkinDefinition equippedSkinFor(SkinSlot slot) =>
      _skinShopState.equippedSkinFor(slot);

  bool isSkinOwned(String skinId) => _skinShopState.isOwned(skinId);

  Future<SkinCheckInResult> checkInForSkinCoins({DateTime? now}) async {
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

  /// Claims a skin using the user's one-time free pick when available, or
  /// unlocks it with accumulated check-in/event coins.
  Future<SkinUnlockOutcome> unlockSkin(String skinId) async {
    final SkinDefinition? skin = SkinShopCatalog.byId(skinId);
    if (skin == null) return SkinUnlockOutcome.notFound;
    if (_skinShopState.isOwned(skinId)) {
      return SkinUnlockOutcome.alreadyOwned;
    }

    final SkinShopState next;
    final SkinUnlockOutcome outcome;
    if (_skinShopState.canClaimFree) {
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

  /// Equips an already-owned skin for [slot], optionally switching the global
  /// theme at the same time when the user confirms a theme recommendation.
  Future<void> equipSkin(
    SkinSlot slot,
    String skinId, {
    ColorSchemeOption? switchThemeTo,
  }) async {
    if (!_skinShopState.isOwned(skinId)) return;
    final Map<SkinSlot, String> nextEquipped = <SkinSlot, String>{
      ..._skinShopState.equippedBySlot,
      slot: skinId,
    };
    final SkinShopState next = _skinShopState.copyWith(
      equippedBySlot: nextEquipped,
    );
    final bool skinChanged = _skinShopState.equippedIdFor(slot) != skinId;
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
