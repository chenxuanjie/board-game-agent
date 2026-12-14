import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/theme/color_scheme_option.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/skin_shop_models.dart';

final skinShopProvider = NotifierProvider<SkinShop, SkinShopState>(
  SkinShop.new,
);

final class SkinShop extends Notifier<SkinShopState>
    implements ScopedWorkParticipant {
  late ActiveAccountScope _scope;
  Future<void>? _tail;
  int _pending = 0;
  @override
  SkinShopState build() {
    _scope = ref.watch(activeAccountScopeProvider);
    ref.onDispose(
      ref.read(workspaceLifecycleProvider.notifier).registerParticipant(this),
    );
    return SkinShopState.initial();
  }

  @override
  String get participantId => 'skins';
  @override
  bool get isIdle => _pending == 0;
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() async {}
  @override
  Future<void> drainLocalWrites() async {
    await _tail;
  }

  Future<T> _serialize<T>(Future<T> Function() action) async {
    final epoch = _scope.epoch;
    final w = ref.read(workspaceLifecycleProvider.notifier);
    if (!w.canMutate(epoch) &&
        (!await w.awaitMutationsAllowed(epoch) || !w.canMutate(epoch))) {
      throw StateError('工作区正在切换或准备更新，请稍后重试');
    }
    _pending++;
    final operation = (_tail ?? Future<void>.value())
        .then((_) => action())
        .whenComplete(() {
          _pending--;
        });
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Future<void> _save(SkinShopState next) async {
    final scope = _scope;
    await scope.preferences.saveSkinShopState(next);
    if (ref.mounted && scope == _scope) state = next;
  }

  Future<void> restore() async {
    final scope = _scope;
    final saved = await scope.preferences.loadSkinShopState();
    if (!ref.mounted || scope != _scope) return;
    final next = _withSeasonalSkinAutoEquip(saved, DateTime.now());
    if (!identical(saved, next)) {
      try {
        await scope.preferences.saveSkinShopState(next);
      } catch (_) {
        debugPrint('[skins] seasonal preference not saved');
      }
    }
    if (ref.mounted && scope == _scope) state = next;
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final saved = await scope.preferences.loadSkinShopState();
    return () {
      state = _withSeasonalSkinAutoEquip(saved, DateTime.now());
    };
  }

  SkinShopState get skinShopState => state;

  int get skinCoins => state.coins;

  bool get canClaimFreeSkin => state.canClaimFree;

  bool hasCheckedInSkinShopToday({DateTime? now}) =>
      state.hasCheckedInOn(now ?? DateTime.now());

  int get skinCheckInStreak => state.checkInStreak;

  String equippedSkinIdFor(SkinSlot slot, {DateTime? now}) =>
      state.equippedIdFor(slot, now: now);

  SkinDefinition equippedSkinFor(SkinSlot slot, {DateTime? now}) =>
      state.equippedSkinFor(slot, now: now);

  bool isSkinOwned(String skinId) => state.isOwned(skinId);

  bool isSkinSeasonalFree(String skinId, {DateTime? now}) =>
      state.isSeasonalFree(skinId, now: now);

  bool isSkinUsable(String skinId, {DateTime? now}) =>
      state.isUsable(skinId, now: now);

  bool hasActiveSeasonalFreeSkin({DateTime? now}) {
    final DateTime clock = now ?? DateTime.now();
    return SkinShopCatalog.all.any(
      (SkinDefinition skin) =>
          !state.isOwned(skin.id) && skin.isSeasonalFreeOn(clock),
    );
  }

  /// Automatically equips any active limited-time seasonal skin marked with
  /// [SkinDefinition.autoEquipOnFirstSeasonalVisit] once per seasonal cycle
  /// when the user first opens or signs in during the window while still on the
  /// slot's default skin. Never consumes coins or the first-free-pick reward,
  /// and never overrides a choice once recorded for that cycle.
  Future<bool> applySeasonalSkinAutoEquip({DateTime? now}) =>
      _serialize(() async {
        final next = _withSeasonalSkinAutoEquip(state, now ?? DateTime.now());
        if (identical(next, state)) return false;
        await _save(next);
        return true;
      });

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

  Future<SkinCheckInResult> checkInForSkinCoins({DateTime? now}) =>
      _serialize(() async {
        final DateTime clock = (now ?? DateTime.now()).toLocal();
        final String todayKey = SkinShopState.formatDateKey(clock);
        if (state.lastCheckInDate == todayKey) {
          return SkinCheckInResult(
            succeeded: false,
            rewardCoins: 0,
            newBalance: state.coins,
            streak: state.checkInStreak,
          );
        }
        final String yesterdayKey = SkinShopState.formatDateKey(
          clock.subtract(const Duration(days: 1)),
        );
        final int nextStreak = state.lastCheckInDate == yesterdayKey
            ? state.checkInStreak + 1
            : 1;
        const int reward = SkinShopCatalog.dailyCheckInReward;
        final SkinShopState next = state.copyWith(
          coins: state.coins + reward,
          lastCheckInDate: todayKey,
          checkInStreak: nextStreak,
        );
        await _save(next);
        return SkinCheckInResult(
          succeeded: true,
          rewardCoins: reward,
          newBalance: next.coins,
          streak: next.checkInStreak,
        );
      });

  /// Permanently unlocks a skin using the user's one-time free pick when
  /// [allowFreeClaim] is true and available, or using accumulated coins.
  Future<SkinUnlockOutcome> unlockSkin(
    String skinId, {
    bool allowFreeClaim = true,
  }) => _serialize(() async {
    final SkinDefinition? skin = SkinShopCatalog.byId(skinId);
    if (skin == null) return SkinUnlockOutcome.notFound;
    if (state.isOwned(skinId)) {
      return SkinUnlockOutcome.alreadyOwned;
    }

    final SkinShopState next;
    final SkinUnlockOutcome outcome;
    if (allowFreeClaim && state.canClaimFree) {
      next = state.copyWith(
        freeClaimUsed: true,
        ownedSkinIds: <String>{...state.ownedSkinIds, skinId},
      );
      outcome = SkinUnlockOutcome.claimedFree;
    } else if (state.coins >= skin.priceCoins) {
      next = state.copyWith(
        coins: state.coins - skin.priceCoins,
        ownedSkinIds: <String>{...state.ownedSkinIds, skinId},
      );
      outcome = SkinUnlockOutcome.unlockedWithCoins;
    } else {
      return SkinUnlockOutcome.insufficientCoins;
    }

    await _save(next);
    return outcome;
  });

  /// Equips an owned or currently seasonal-free skin for [slot], optionally
  /// switching the global theme when the user confirms a theme recommendation.
  Future<void> equipSkin(
    SkinSlot slot,
    String skinId, {
    ColorSchemeOption? switchThemeTo,
    DateTime? now,
  }) => _serialize(() async {
    final DateTime clock = now ?? DateTime.now();
    if (!state.isUsable(skinId, now: clock)) return;
    final Map<SkinSlot, String> nextEquipped = <SkinSlot, String>{
      ...state.equippedBySlot,
      slot: skinId,
    };
    final SkinShopState next = state.copyWith(equippedBySlot: nextEquipped);
    final bool skinChanged =
        state.equippedIdFor(slot, now: clock) != skinId ||
        state.equippedBySlot[slot] != skinId;
    if (skinChanged) {
      await _save(next);
    }
    if (switchThemeTo != null &&
        ref.read(colorSchemeProvider) != switchThemeTo) {
      await ref
          .read(appSettingsProvider.notifier)
          .setColorScheme(switchThemeTo);
    }
  });
}
