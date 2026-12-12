import 'package:app_core/settings_ui.dart';
import 'package:flutter/material.dart';

import '../../app/state/app_controller.dart';
import '../../core/localization/app_copy.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/skins/models/skin_shop_models.dart';
import 'assistant/amalfi_composer_surface.dart';
import 'assistant/sky_scene.dart';
import 'assistant/fireside_composer_surface.dart';
import 'assistant/frost_snow_composer_surface.dart';
import 'skin_shop_kit/skin_shop_kit.dart';

/// Multi-slot Skin Shop screen shared by both desktop and mobile settings.
///
/// Hosts the coin wallet & daily check-in banner, multi-slot tabs (with
/// reserved future customization slots), interactive live composer sandbox,
/// responsive skin catalog grid, and non-blocking theme recommendation dialog.
class SkinShopScreen extends StatefulWidget {
  const SkinShopScreen({
    super.key,
    required this.controller,
    this.initialSlot = SkinSlot.composer,
    this.desktop = false,
    this.now,
  });

  final AppController controller;
  final SkinSlot initialSlot;
  final bool desktop;
  final DateTime? now;

  @override
  State<SkinShopScreen> createState() => _SkinShopScreenState();
}

class _SkinShopScreenState extends State<SkinShopScreen> {
  late SkinSlot _activeSlot;
  final Map<SkinSlot, String> _selectedBySlot = <SkinSlot, String>{};
  late bool _previewDark;
  bool _previewDarkTouched = false;

  DateTime get _clock => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _activeSlot = widget.initialSlot;
    for (final SkinSlot slot in SkinSlot.values) {
      _selectedBySlot[slot] = widget.controller.equippedSkinIdFor(
        slot,
        now: _clock,
      );
    }
    final SkinDefinition initialSkin = _selectedSkinFor(_activeSlot);
    _previewDark = _preferredDarkFor(initialSkin);
  }

  bool _preferredDarkFor(SkinDefinition skin) {
    final ColorSchemeOption? recommended = skin.recommendedTheme;
    if (recommended != null) {
      return recommended == ColorSchemeOption.spatialCinema;
    }
    return widget.controller.colorScheme == ColorSchemeOption.spatialCinema;
  }

  SkinDefinition _selectedSkinFor(SkinSlot slot) {
    final List<SkinDefinition> items = SkinShopCatalog.forSlot(slot);
    if (items.isEmpty) return SkinShopCatalog.defaultForSlot(slot);
    final String? selectedId = _selectedBySlot[slot];
    for (final SkinDefinition item in items) {
      if (item.id == selectedId) return item;
    }
    final String equippedId = widget.controller.equippedSkinIdFor(
      slot,
      now: _clock,
    );
    for (final SkinDefinition item in items) {
      if (item.id == equippedId) return item;
    }
    return items.first;
  }

  void _selectSlot(SkinSlot slot) {
    if (_activeSlot == slot) return;
    setState(() {
      _activeSlot = slot;
      if (!_previewDarkTouched && SkinShopCatalog.slotHasLiveItems(slot)) {
        _previewDark = _preferredDarkFor(_selectedSkinFor(slot));
      }
    });
  }

  void _selectSkin(SkinDefinition skin) {
    setState(() {
      _selectedBySlot[skin.slot] = skin.id;
      if (skin.recommendedTheme != null) {
        _previewDark = skin.recommendedTheme == ColorSchemeOption.spatialCinema;
        _previewDarkTouched = false;
      }
    });
  }

  void _showToast(BuildContext context, String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleCheckIn(BuildContext context) async {
    final AppCopy copy = widget.controller.copy;
    final SkinCheckInResult result = await widget.controller
        .checkInForSkinCoins(now: _clock);
    if (!context.mounted) return;
    if (result.succeeded) {
      _showToast(
        context,
        copy.localized(
          '签到成功！+${result.rewardCoins} 金币（连续 ${result.streak} 天）',
          'Checked in! +${result.rewardCoins} coins (${result.streak}-day streak)',
        ),
      );
    } else {
      _showToast(
        context,
        copy.localized(
          '今日已完成签到，明天再来领金币吧',
          'Already checked in today. Come back tomorrow for more coins.',
        ),
      );
    }
  }

  Future<void> _claimOrUnlockAndEquip(
    BuildContext kitContext,
    SkinDefinition skin, {
    bool allowFreeClaim = true,
  }) async {
    final AppCopy copy = widget.controller.copy;
    final SkinUnlockOutcome outcome = await widget.controller.unlockSkin(
      skin.id,
      allowFreeClaim: allowFreeClaim,
    );
    if (!kitContext.mounted) return;
    switch (outcome) {
      case SkinUnlockOutcome.claimedFree:
      case SkinUnlockOutcome.unlockedWithCoins:
        await _equipWithThemeGuidance(kitContext, skin, unlockOutcome: outcome);
      case SkinUnlockOutcome.alreadyOwned:
        await _equipWithThemeGuidance(kitContext, skin);
      case SkinUnlockOutcome.insufficientCoins:
        if (!widget.controller.hasCheckedInSkinShopToday(now: _clock)) {
          await _handleCheckIn(kitContext);
        } else {
          _showToast(
            kitContext,
            !allowFreeClaim
                ? copy.localized(
                    '当前正在限时免费体验（至 12 月 31 日），攒够 ${skin.priceCoins} 金币可永久保留',
                    'Active free trial through Dec 31. Collect ${skin.priceCoins} coins to keep forever.',
                  )
                : copy.localized(
                    '金币不足，继续每日签到或参与活动即可攒够兑换',
                    'Not enough coins yet. Keep checking in daily to earn more.',
                  ),
          );
        }
      case SkinUnlockOutcome.notFound:
        return;
    }
  }

  Future<void> _equipWithThemeGuidance(
    BuildContext kitContext,
    SkinDefinition skin, {
    SkinUnlockOutcome? unlockOutcome,
  }) async {
    final AppController controller = widget.controller;
    final AppCopy copy = controller.copy;
    final String skinName = skin.localizedName(copy.isChinese);
    final ColorSchemeOption? recommended = skin.recommendedTheme;

    if (recommended != null && recommended != controller.colorScheme) {
      final String recommendedName = copy.colorSchemeName(recommended);
      final SkinThemeMismatchChoice?
      choice = await showSkinThemeRecommendationDialog(
        context: kitContext,
        title: copy.localized('搭配主题建议', 'Recommended theme'),
        message: copy.localized(
          '「$skinName」推荐搭配「$recommendedName」主题以获得更完整的层次与光效，但仍可在当前主题正常使用。',
          '"$skinName" is crafted for "$recommendedName" for the best visual depth, though you can still use it with your current theme.',
        ),
        switchAndEquipLabel: copy.localized(
          '切换为「$recommendedName」并使用',
          'Switch to $recommendedName & equip',
        ),
        keepAndEquipLabel: copy.localized('保持当前主题使用', 'Keep current theme'),
      );
      if (!kitContext.mounted) return;
      if (choice == null) {
        if (unlockOutcome == SkinUnlockOutcome.claimedFree) {
          _showToast(
            kitContext,
            copy.localized(
              '已免费领取「$skinName」，随时可点击启用',
              'Claimed "$skinName" for free. Equip it anytime.',
            ),
          );
        } else if (unlockOutcome == SkinUnlockOutcome.unlockedWithCoins) {
          _showToast(
            kitContext,
            copy.localized(
              '已兑换「$skinName」，随时可点击启用',
              'Unlocked "$skinName". Equip it anytime.',
            ),
          );
        }
        return;
      }
      final bool switchTheme =
          choice == SkinThemeMismatchChoice.switchThemeAndEquip;
      await controller.equipSkin(
        skin.slot,
        skin.id,
        switchThemeTo: switchTheme ? recommended : null,
        now: _clock,
      );
      if (!kitContext.mounted) return;
      _showToast(
        kitContext,
        switchTheme
            ? copy.localized(
                '已切换至「$recommendedName」并启用「$skinName」',
                'Switched to "$recommendedName" and equipped "$skinName"',
              )
            : copy.localized('已启用「$skinName」', 'Equipped "$skinName"'),
      );
      return;
    }

    await controller.equipSkin(skin.slot, skin.id, now: _clock);
    if (!kitContext.mounted) return;
    final String message = switch (unlockOutcome) {
      SkinUnlockOutcome.claimedFree => copy.localized(
        '已免费领取并启用「$skinName」',
        'Claimed for free and equipped "$skinName"',
      ),
      SkinUnlockOutcome.unlockedWithCoins => copy.localized(
        '已用金币兑换并启用「$skinName」',
        'Unlocked with coins and equipped "$skinName"',
      ),
      _ => copy.localized('已启用「$skinName」', 'Equipped "$skinName"'),
    };
    _showToast(kitContext, message);
  }

  List<SkinShopSlotSpec> _slotSpecs(AppCopy copy) => <SkinShopSlotSpec>[
    SkinShopSlotSpec(
      id: SkinSlot.composer.code,
      label: copy.localized('AI 输入栏', 'AI Composer'),
      icon: Icons.edit_note_rounded,
      tabKey: const ValueKey<String>('skin-shop-slot-composer'),
    ),
    SkinShopSlotSpec(
      id: SkinSlot.chatBubble.code,
      label: copy.localized('对话气泡', 'Chat Bubbles'),
      icon: Icons.chat_bubble_outline_rounded,
      tabKey: const ValueKey<String>('skin-shop-slot-chat_bubble'),
      comingSoonBadgeLabel: copy.localized('即将开放', 'Coming soon'),
      comingSoonTitle: copy.localized(
        '对话气泡皮肤筹备中',
        'Chat bubble skins coming soon',
      ),
      comingSoonDescription: copy.localized(
        '已为对话气泡预留独立槽位，后续将支持自定义问答气泡的纸质纹理、边框与氛围光效。',
        'A dedicated slot is reserved for custom chat bubble materials, borders, and subtle glow accents.',
      ),
    ),
    SkinShopSlotSpec(
      id: SkinSlot.workspaceBackdrop.code,
      label: copy.localized('界面氛围', 'Workspace Vibe'),
      icon: Icons.wallpaper_rounded,
      tabKey: const ValueKey<String>('skin-shop-slot-workspace_backdrop'),
    ),
    SkinShopSlotSpec(
      id: SkinSlot.gameCard.code,
      label: copy.localized('桌游卡片', 'Game Cards'),
      icon: Icons.style_outlined,
      tabKey: const ValueKey<String>('skin-shop-slot-game_card'),
      comingSoonBadgeLabel: copy.localized('即将开放', 'Coming soon'),
      comingSoonTitle: copy.localized(
        '桌游卡片边框筹备中',
        'Game card frames coming soon',
      ),
      comingSoonDescription: copy.localized(
        '已为书架卡片预留独立槽位，后续可为桌游封面换上烫金徽章、典藏卡框等陈列风格。',
        'Reserved for collectible card frames, gilded badges, and custom shelf accents on your game library.',
      ),
    ),
  ];

  String _recommendedLabel(SkinDefinition skin, AppCopy copy) {
    final ColorSchemeOption? recommended = skin.recommendedTheme;
    if (recommended == null) {
      return copy.localized('全主题适配', 'All themes');
    }
    return copy.localized(
      '推荐 ${copy.colorSchemeName(recommended)}',
      'Best in ${copy.colorSchemeName(recommended)}',
    );
  }

  SkinShopItemViewData _toViewData(SkinDefinition skin, AppCopy copy) {
    final AppController controller = widget.controller;
    final bool owned = controller.isSkinOwned(skin.id);
    final bool seasonalFree =
        !owned && controller.isSkinSeasonalFree(skin.id, now: _clock);
    final bool equipped =
        controller.equippedSkinIdFor(skin.slot, now: _clock) == skin.id;
    final String? promoLabel = seasonalFree
        ? copy.localized('限时免费 · 12/31 止', 'Free until Dec 31')
        : null;
    return SkinShopItemViewData(
      id: skin.id,
      slotId: skin.slot.code,
      name: skin.localizedName(copy.isChinese),
      priceCoins: skin.priceCoins,
      owned: owned,
      equipped: equipped,
      freeClaimAvailable:
          !owned && !seasonalFree && controller.canClaimFreeSkin,
      seasonalFree: seasonalFree,
      promoBadgeLabel: promoLabel,
      recommendedThemeLabel: _recommendedLabel(skin, copy),
      preferDarkStage: skin.recommendedTheme == ColorSchemeOption.spatialCinema,
      thumbnailBuilder: (BuildContext context) =>
          _ComposerSkinThumbnail(skinId: skin.id),
      stagePreviewBuilder: (context, previewDark) {
        final backdrop = skin.slot == SkinSlot.workspaceBackdrop;
        if (backdrop && skin.isBuiltInDefault) {
          return SizedBox(
            height: 150,
            child: Center(
              child: Icon(
                Icons.wallpaper_rounded,
                size: 42,
                color: previewDark ? Colors.white60 : Colors.black45,
              ),
            ),
          );
        }
        if (skin.id == SkinShopCatalog.sunlitPoolId) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SunlitPoolScene(
              dark: previewDark,
              child: const SizedBox(width: double.infinity, height: 224),
            ),
          );
        }
        final sandbox = _SkinComposerSandboxPreview(
          skinId: backdrop ? SkinShopCatalog.composerSkyId : skin.id,
          previewDark: previewDark,
          isChinese: copy.isChinese,
          desktop: widget.desktop,
        );
        if (!backdrop) return sandbox;
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SkyScene(
            morning: skin.id == SkinShopCatalog.morningSkyId,
            child: Padding(
              padding: const EdgeInsets.only(top: 90, bottom: 20),
              child: sandbox,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (BuildContext context, Widget? _) {
        final AppController controller = widget.controller;
        final AppCopy copy = controller.copy;
        final AppPalette palette = AppPalette.of(context);
        final SettingsKitStyle kitStyle = _skinShopKitStyle(context);
        final bool checkedInToday = controller.hasCheckedInSkinShopToday(
          now: _clock,
        );
        final List<SkinShopSlotSpec> slots = _slotSpecs(copy);
        final SkinShopSlotSpec activeSlotSpec = slots.firstWhere(
          (SkinShopSlotSpec spec) => spec.id == _activeSlot.code,
          orElse: () => slots.first,
        );
        final List<SkinDefinition> slotSkins = SkinShopCatalog.forSlot(
          _activeSlot,
        );
        final List<SkinShopItemViewData> viewItems = slotSkins
            .map((SkinDefinition skin) => _toViewData(skin, copy))
            .toList(growable: false);
        final SkinDefinition? selectedSkin = slotSkins.isEmpty
            ? null
            : _selectedSkinFor(_activeSlot);
        final SkinShopItemViewData? selectedView = selectedSkin == null
            ? null
            : viewItems.firstWhere(
                (SkinShopItemViewData item) => item.id == selectedSkin.id,
                orElse: () => viewItems.first,
              );

        return SettingsKitScope(
          style: kitStyle,
          child: Builder(
            builder: (BuildContext kitContext) {
              return SettingsSubPageScaffold(
                scaffoldKey: const ValueKey<String>('skin-shop-screen'),
                scrollKey: const ValueKey<String>('skin-shop-scroll'),
                title: copy.localized('皮肤商店', 'Skin Shop'),
                backgroundColor: palette.pageBackground,
                maxWidth: 860,
                children: <Widget>[
                  SkinShopWalletBanner(
                    coinsLabel: copy.localized(
                      '${controller.skinCoins} 金币',
                      '${controller.skinCoins} Coins',
                    ),
                    freeClaimLabel: controller.canClaimFreeSkin
                        ? copy.localized('首款免费任选', '1 Free Pick')
                        : null,
                    checkInButtonKey: const ValueKey<String>(
                      'skin-shop-checkin-button',
                    ),
                    checkInButtonLabel: checkedInToday
                        ? copy.localized('今日已签', 'Checked in')
                        : copy.localized(
                            '每日签到 +${SkinShopCatalog.dailyCheckInReward}',
                            'Check in +${SkinShopCatalog.dailyCheckInReward}',
                          ),
                    checkedInToday: checkedInToday,
                    onCheckIn: checkedInToday
                        ? null
                        : () => _handleCheckIn(kitContext),
                  ),
                  SizedBox(height: kitStyle.px(18)),
                  SettingsTabBar(
                    key: const ValueKey<String>('skin-shop-slot-tabs'),
                    tabs: <SettingsTabSpec>[
                      for (final SkinShopSlotSpec slot in slots)
                        SettingsTabSpec(
                          id: slot.id,
                          label: slot.label,
                          tabKey: slot.tabKey,
                          builder: (_) => const SizedBox.shrink(),
                        ),
                    ],
                    activeTabId: _activeSlot.code,
                    onSelect: (String id) {
                      final SkinSlot? nextSlot = SkinSlot.fromCode(id);
                      if (nextSlot != null) _selectSlot(nextSlot);
                    },
                  ),
                  SizedBox(height: kitStyle.px(18)),
                  if (selectedSkin != null && selectedView != null) ...<Widget>[
                    _buildPreviewStage(
                      kitContext: kitContext,
                      controller: controller,
                      copy: copy,
                      skin: selectedSkin,
                      item: selectedView,
                      checkedInToday: checkedInToday,
                    ),
                    SettingsSectionLabel(
                      activeSlotSpec.label,
                      topSpacing: 20,
                      bottomSpacing: 10,
                    ),
                    SkinShopGrid(
                      items: viewItems,
                      selectedItemId: selectedSkin.id,
                      onSelectItem: (String id) {
                        final SkinDefinition? tapped = SkinShopCatalog.byId(id);
                        if (tapped != null) _selectSkin(tapped);
                      },
                      equippedLabel: copy.localized('使用中', 'Active'),
                      ownedLabel: copy.localized('已拥有', 'Owned'),
                      freeLabel: copy.localized('首款免费', 'Free pick'),
                      seasonalFreeLabel: copy.localized('限时免费', 'Limited free'),
                      seasonalEquippedLabel: copy.localized(
                        '限免使用中',
                        'Free trial',
                      ),
                      priceLabelBuilder: (int coins) =>
                          copy.localized('$coins 金币', '$coins coins'),
                    ),
                  ] else
                    SkinShopEmptySlotCard(
                      key: ValueKey<String>(
                        'skin-shop-empty-${activeSlotSpec.id}',
                      ),
                      icon: activeSlotSpec.icon,
                      badgeLabel:
                          activeSlotSpec.comingSoonBadgeLabel ??
                          copy.localized('即将开放', 'Coming soon'),
                      title:
                          activeSlotSpec.comingSoonTitle ??
                          activeSlotSpec.label,
                      description: activeSlotSpec.comingSoonDescription ?? '',
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildPreviewStage({
    required BuildContext kitContext,
    required AppController controller,
    required AppCopy copy,
    required SkinDefinition skin,
    required SkinShopItemViewData item,
    required bool checkedInToday,
  }) {
    final bool owned = item.owned;
    final bool equipped = item.equipped;
    final bool seasonalFree = item.seasonalFree;
    final bool canClaimFree = controller.canClaimFreeSkin;
    final int missingCoins = controller.skinShopState.missingCoinsFor(skin);
    final int missingBuyoutCoins = controller.skinShopState.missingCoinsFor(
      skin,
      allowFreeClaim: false,
    );

    final String actionLabel;
    final bool actionPrimary;
    final IconData actionIcon;
    final VoidCallback? onAction;

    if (owned && equipped) {
      actionLabel = copy.localized('当前使用中', 'Currently equipped');
      actionPrimary = false;
      actionIcon = Icons.check_circle_rounded;
      onAction = null;
    } else if (seasonalFree && equipped) {
      if (missingBuyoutCoins == 0) {
        actionLabel = copy.localized(
          '${skin.priceCoins} 金币永久保留',
          'Keep forever · ${skin.priceCoins} coins',
        );
        actionPrimary = true;
        actionIcon = Icons.monetization_on_rounded;
        onAction = () =>
            _claimOrUnlockAndEquip(kitContext, skin, allowFreeClaim: false);
      } else {
        actionLabel = checkedInToday
            ? copy.localized(
                '限免中 · 还差 $missingBuyoutCoins 金币永久保留',
                'Free trial · need $missingBuyoutCoins to keep',
              )
            : copy.localized(
                '限免使用中 · 签到攒买断金币',
                'Free trial · check in to keep',
              );
        actionPrimary = false;
        actionIcon = Icons.event_available_rounded;
        onAction = () =>
            _claimOrUnlockAndEquip(kitContext, skin, allowFreeClaim: false);
      }
    } else if (seasonalFree) {
      actionLabel = copy.localized('限时免费使用', 'Use free now');
      actionPrimary = true;
      actionIcon = Icons.ac_unit_rounded;
      onAction = () => _equipWithThemeGuidance(kitContext, skin);
    } else if (owned) {
      actionLabel = copy.localized('立即使用', 'Equip now');
      actionPrimary = true;
      actionIcon = Icons.check_rounded;
      onAction = () => _equipWithThemeGuidance(kitContext, skin);
    } else if (canClaimFree) {
      actionLabel = copy.localized('免费领取（首款自选）', 'Claim free (1st pick)');
      actionPrimary = true;
      actionIcon = Icons.card_giftcard_rounded;
      onAction = () => _claimOrUnlockAndEquip(kitContext, skin);
    } else if (missingCoins == 0) {
      actionLabel = copy.localized(
        '${skin.priceCoins} 金币兑换',
        'Unlock · ${skin.priceCoins} coins',
      );
      actionPrimary = true;
      actionIcon = Icons.monetization_on_rounded;
      onAction = () => _claimOrUnlockAndEquip(kitContext, skin);
    } else {
      actionLabel = checkedInToday
          ? copy.localized('还差 $missingCoins 金币', 'Need $missingCoins more')
          : copy.localized(
              '还差 $missingCoins 金币 · 去签到',
              'Need $missingCoins · Check in',
            );
      actionPrimary = false;
      actionIcon = Icons.event_available_rounded;
      onAction = () => _claimOrUnlockAndEquip(kitContext, skin);
    }

    return SkinShopPreviewStage(
      item: item,
      previewDark: _previewDark,
      onPreviewDarkChanged: (bool dark) => setState(() {
        _previewDark = dark;
        _previewDarkTouched = true;
      }),
      lightStageLabel: copy.localized('暖木背景', 'Warmwood'),
      darkStageLabel: copy.localized('影院背景', 'Cinema'),
      actionKey: const ValueKey<String>('skin-shop-primary-action'),
      actionLabel: actionLabel,
      actionPrimary: actionPrimary,
      actionIcon: actionIcon,
      onAction: onAction,
    );
  }
}

/// Interactive sandbox preview for composer skins inside [SkinShopPreviewStage].
///
/// The sandbox reuses the equipped surface and keeps drafts local.
class _SkinComposerSandboxPreview extends StatefulWidget {
  const _SkinComposerSandboxPreview({
    required this.skinId,
    required this.previewDark,
    required this.isChinese,
    required this.desktop,
  });

  final String skinId;
  final bool previewDark;
  final bool isChinese;
  final bool desktop;

  @override
  State<_SkinComposerSandboxPreview> createState() =>
      _SkinComposerSandboxPreviewState();
}

class _SkinComposerSandboxPreviewState
    extends State<_SkinComposerSandboxPreview> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  int _sendPulse = 0;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_refresh);
    _textController.addListener(_refresh);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_refresh);
    _textController.removeListener(_refresh);
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  double get _energy {
    final double focusBoost = _focusNode.hasFocus ? 0.42 : 0.0;
    final double typingBoost = (_textController.text.trim().length / 18).clamp(
      0.0,
      0.58,
    );
    return (focusBoost + typingBoost).clamp(0.0, 1.0);
  }

  final _sendKey = GlobalKey();
  void _handleSandboxSend() {
    SkyScene.launch(context, _sendKey.currentContext);
    setState(() {
      _textController.clear();
      _sendPulse++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = widget.previewDark;
    final double energy = _energy;
    final Duration duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.feedback;
    final String hintText = widget.isChinese
        ? '在这里试打几字，体验输入栏皮肤手感与光效...'
        : 'Type here to test this composer skin feel & glow...';
    final bool fireside = widget.skinId == SkinShopCatalog.composerFiresideId;
    final bool frostSnow = widget.skinId == SkinShopCatalog.composerFrostSnowId;
    final bool decorated =
        fireside ||
        frostSnow ||
        widget.skinId == SkinShopCatalog.composerAmalfiId ||
        widget.skinId == SkinShopCatalog.composerSkyId;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool compactPreview =
            decorated &&
            FrostSnowComposerSurface.isCompactViewport(
              context,
              availableWidth: constraints.maxWidth,
            );
        final bool wideDecorated = decorated && !compactPreview;

        final Widget composer = switch (widget.skinId) {
          SkinShopCatalog.composerFiresideId => Padding(
            padding: compactPreview
                ? const EdgeInsets.fromLTRB(10, 52, 10, 10)
                : const EdgeInsets.fromLTRB(34, 44, 34, 16),
            child: FiresideComposerSurface(
              textController: _textController,
              focused: _focusNode.hasFocus,
              sendPulse: _sendPulse,
              compact: compactPreview,
              emberHeight: compactPreview ? 58 : null,
              child: Padding(
                padding: compactPreview
                    ? const EdgeInsets.fromLTRB(14, 12, 12, 10)
                    : const EdgeInsets.fromLTRB(20, 16, 16, 12),
                child: _composerInner(
                  textColor: FiresideComposerSurface.textColor,
                  hintColor: FiresideComposerSurface.hintColor,
                  cursorColor: FiresideComposerSurface.actionColor,
                  hintText: hintText,
                  chipColor: const Color(0xFFF7E4CC),
                  chipTextColor: const Color(0xFF8F4221),
                  sendBackground: FiresideComposerSurface.actionColor,
                  sendForeground: Colors.white,
                  chipLabel: widget.isChinese ? '壁炉暖光' : 'Fireside',
                  chipIcon: Icons.local_fire_department_rounded,
                  fireside: true,
                  compact: compactPreview,
                ),
              ),
            ),
          ),
          SkinShopCatalog.composerFrostSnowId => Padding(
            padding: compactPreview
                ? const EdgeInsets.fromLTRB(10, 56, 10, 8)
                : const EdgeInsets.fromLTRB(26, 86, 26, 12),
            child: FrostSnowComposerSurface(
              focused: _focusNode.hasFocus,
              sendPulse: _sendPulse,
              compact: compactPreview,
              curtainHeight: compactPreview ? 62 : 96,
              child: Padding(
                padding: compactPreview
                    ? const EdgeInsets.fromLTRB(14, 12, 12, 10)
                    : const EdgeInsets.fromLTRB(20, 16, 16, 12),
                child: _composerInner(
                  textColor: FrostSnowComposerSurface.textColor,
                  hintColor: FrostSnowComposerSurface.hintColor,
                  cursorColor: const Color(0xFFBAE6FD),
                  hintText: hintText,
                  chipColor: Colors.white.withValues(alpha: 0.08),
                  chipTextColor: const Color(0xFFD7ECFF),
                  sendBackground: FrostSnowComposerSurface.actionBackground,
                  sendForeground: FrostSnowComposerSurface.actionForeground,
                  chipLabel: widget.isChinese ? '冰霜落雪' : 'Frost & Snow',
                  chipIcon: Icons.ac_unit_rounded,
                  frostSnow: true,
                  compact: compactPreview,
                ),
              ),
            ),
          ),
          SkinShopCatalog.composerSkyId => Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compactPreview ? 8 : 24,
              vertical: 12,
            ),
            child: SkyComposerSurface(
              controller: _textController,
              focused: _focusNode.hasFocus,
              sendPulse: _sendPulse,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: _composerInner(
                  textColor: SkyComposerSurface.ink,
                  hintColor: SkyComposerSurface.hint,
                  cursorColor: SkyComposerSurface.cursor,
                  hintText: hintText,
                  chipColor: const Color(0xb8ffffff),
                  chipTextColor: SkyComposerSurface.tool,
                  sendBackground: SkyComposerSurface.cursor,
                  sendForeground: Colors.white,
                  sendGradient: SkyComposerSurface.action,
                  chipLabel: widget.isChinese ? '晴空助手' : 'Clear Sky',
                  chipIcon: Icons.cloud_outlined,
                  compact: compactPreview,
                ),
              ),
            ),
          ),
          SkinShopCatalog.composerAmalfiId => Padding(
            padding: compactPreview
                ? const EdgeInsets.fromLTRB(10, 12, 10, 16)
                : const EdgeInsets.fromLTRB(26, 16, 26, 34),
            child: AmalfiComposerSurface(
              textController: _textController,
              focused: _focusNode.hasFocus,
              sendPulse: _sendPulse,
              compact: compactPreview,
              keyboardOpen: MediaQuery.viewInsetsOf(context).bottom > 0,
              child: Padding(
                padding: compactPreview
                    ? const EdgeInsets.fromLTRB(14, 12, 12, 10)
                    : const EdgeInsets.fromLTRB(20, 16, 16, 12),
                child: _composerInner(
                  textColor: AmalfiComposerSurface.textColor,
                  hintColor: AmalfiComposerSurface.hintColor,
                  cursorColor: AmalfiComposerSurface.cursorColor,
                  hintText: hintText,
                  chipColor: const Color(0xFFDDF2FA),
                  chipTextColor: AmalfiComposerSurface.toolColor,
                  sendBackground: AmalfiComposerSurface.actionBackground,
                  sendForeground: AmalfiComposerSurface.actionForeground,
                  sendGradient: AmalfiComposerSurface.actionGradient,
                  chipLabel: widget.isChinese ? '阿马尔菲海岸' : 'Amalfi Coast',
                  chipIcon: Icons.waves_rounded,
                  compact: compactPreview,
                ),
              ),
            ),
          ),
          _ => _buildDefaultComposer(
            context,
            duration: duration,
            energy: energy,
            dark: dark,
            hintText: hintText,
          ),
        };

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wideDecorated ? 820 : 560),
            child: composer,
          ),
        );
      },
    );
  }

  Widget _buildDefaultComposer(
    BuildContext context, {
    required Duration duration,
    required double energy,
    required bool dark,
    required String hintText,
  }) {
    final Color surface = dark ? const Color(0xFF1F201E) : Colors.white;
    final Color border = _focusNode.hasFocus
        ? (dark ? const Color(0xFFE05246) : const Color(0xFFD96B38))
        : (dark
              ? Colors.white.withValues(alpha: 0.14)
              : const Color(0x2EA76D48));
    final Color textColor = dark ? Colors.white : const Color(0xFF2B2118);
    final Color hintColor = dark
        ? Colors.white.withValues(alpha: 0.45)
        : const Color(0xFF9A8775);
    final Color accent = dark
        ? const Color(0xFFE05246)
        : const Color(0xFFD96B38);

    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.curve,
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border, width: _focusNode.hasFocus ? 1.4 : 1),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: (dark ? Colors.black : const Color(0xFF704728)).withValues(
              alpha: dark ? 0.32 : 0.08 + energy * 0.04,
            ),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: _composerInner(
        textColor: textColor,
        hintColor: hintColor,
        hintText: hintText,
        chipColor: dark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFF6EFE7),
        chipTextColor: dark
            ? Colors.white.withValues(alpha: 0.72)
            : const Color(0xFF7A6351),
        sendBackground: accent,
        sendForeground: Colors.white,
        chipLabel: widget.isChinese ? '规则问答' : 'Rules Q&A',
      ),
    );
  }

  Widget _composerInner({
    required Color textColor,
    required Color hintColor,
    Color? cursorColor,
    required String hintText,
    required Color chipColor,
    required Color chipTextColor,
    required Color sendBackground,
    required Color sendForeground,
    Gradient? sendGradient,
    required String chipLabel,
    IconData chipIcon = Icons.auto_awesome_outlined,
    bool fireside = false,
    bool frostSnow = false,
    bool compact = false,
  }) {
    final bool large =
        (fireside || frostSnow || sendGradient != null) && !compact;
    final gradient = MediaQuery.highContrastOf(context)
        ? null
        : sendGradient ??
              (fireside ? FiresideComposerSurface.actionGradient : null);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const ValueKey<String>('skin-shop-sandbox-input'),
          controller: _textController,
          focusNode: _focusNode,
          cursorColor: cursorColor,
          minLines: 1,
          maxLines: 2,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _handleSandboxSend(),
          style: TextStyle(
            fontSize: large ? 15 : 13.5,
            height: large ? 1.6 : 1.35,
            color: textColor,
          ),
          decoration: InputDecoration(
            isDense: true,
            filled: false,
            fillColor: Colors.transparent,
            hoverColor: Colors.transparent,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 4),
            hintText: hintText,
            hintStyle: TextStyle(fontSize: large ? 15 : 13.5, color: hintColor),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: chipColor,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(chipIcon, size: 13, color: chipTextColor),
                  const SizedBox(width: 4),
                  Text(
                    chipLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: chipTextColor,
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: frostSnow && !MediaQuery.highContrastOf(context)
                    ? FrostSnowComposerSurface.actionShadows
                    : null,
              ),
              child: Material(
                color: sendBackground,
                borderRadius: BorderRadius.circular(999),
                child: Ink(
                  decoration: gradient != null
                      ? BoxDecoration(
                          gradient: gradient,
                          shape: BoxShape.circle,
                        )
                      : null,
                  child: InkWell(
                    key: _sendKey,
                    onTap: _handleSandboxSend,
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      width: large ? 40 : 30,
                      height: large ? 40 : 30,
                      child: widget.skinId == SkinShopCatalog.composerSkyId
                          ? Center(
                              child: SkyActionIcon(
                                pulse: _sendPulse,
                                voice: false,
                              ),
                            )
                          : Icon(
                              Icons.arrow_upward_rounded,
                              size: large ? 20 : 16,
                              color: sendForeground,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Miniature thumbnail artwork rendered inside each [SkinShopGrid] card.
class _ComposerSkinThumbnail extends StatelessWidget {
  const _ComposerSkinThumbnail({required this.skinId});

  final String skinId;

  @override
  Widget build(BuildContext context) {
    return switch (skinId) {
      SkinShopCatalog.composerFiresideId => _buildFiresideThumb(),
      SkinShopCatalog.composerFrostSnowId => _buildFrostSnowThumb(),
      SkinShopCatalog.composerAmalfiId => _buildAmalfiThumb(),
      SkinShopCatalog.composerSkyId ||
      SkinShopCatalog.noonSkyId ||
      SkinShopCatalog.morningSkyId => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              skinId == SkinShopCatalog.morningSkyId
                  ? const Color(0xff9bcdfa)
                  : const Color(0xff4da4f4),
              const Color(0xffeff9ff),
            ],
          ),
        ),
        child: Center(
          child: skinId == SkinShopCatalog.composerSkyId
              ? Container(
                  height: 38,
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xeaffffff),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.cloud_outlined,
                        color: SkyComposerSurface.cursor,
                        size: 16,
                      ),
                      Spacer(),
                      Icon(
                        Icons.near_me_outlined,
                        color: SkyComposerSurface.cursor,
                        size: 18,
                      ),
                    ],
                  ),
                )
              : const Icon(
                  Icons.flight_takeoff_rounded,
                  color: Colors.white,
                  size: 40,
                ),
        ),
      ),
      SkinShopCatalog.sunlitPoolId => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [Color(0xffe1faff), Color(0xff81d8fc)],
          ),
        ),
        child: Center(
          child: Icon(Icons.pool_rounded, color: Color(0xff0877a4), size: 38),
        ),
      ),
      'workspace_backdrop_default' => const Center(
        child: Icon(Icons.wallpaper_rounded),
      ),
      _ => _buildDefaultThumb(context),
    };
  }

  Widget _buildAmalfiThumb() => Container(
    color: const Color(0xFFE6F4FA),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
    child: Center(
      child: Container(
        height: 42,
        padding: const EdgeInsets.fromLTRB(10, 0, 8, 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF95CBE1)),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFFFFAF2),
              Colors.white,
              Color(0xFF84CFEA),
              Color(0xFF3D9CD9),
            ],
            stops: [0, .70, .76, 1],
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x484CB8DF),
              blurRadius: 9,
              offset: Offset(0, 5),
            ),
          ],
        ),
        child: Row(
          children: [
            const Expanded(
              child: Divider(color: Color(0xFFB6CDD9), endIndent: 10),
            ),
            Container(
              width: 18,
              height: 18,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: AmalfiComposerSurface.actionGradient,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildDefaultThumb(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      color: isDark ? const Color(0xFF171816) : const Color(0xFFF6EFE7),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      child: Center(
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF232422) : Colors.white,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.14)
                  : const Color(0x28A76D48),
            ),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.18)
                        : const Color(0xFFDCCFC2),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFFE05246)
                      : const Color(0xFFD96B38),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFiresideThumb() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFFFFF8EF), Color(0xFFFCE8D5)],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      child: Center(
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: <Color>[Color(0xFFFFFDF9), Color(0xFFFDF0DF)],
            ),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: const Color(0xFFE8B986), width: 1.2),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x55F05136),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.auto_awesome_rounded,
                size: 13,
                color: Color(0xFFD9873B),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8CEB2),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  color: Color(0xFFD95A2B),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFrostSnowThumb() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF07080B), Color(0xFF101217)],
        ),
      ),
      child: Stack(
        children: <Widget>[
          const Positioned(
            left: 26,
            top: 9,
            child: _SnowThumbDot(size: 2.2, opacity: 0.72),
          ),
          const Positioned(
            left: 72,
            top: 6,
            child: _SnowThumbDot(size: 1.8, opacity: 0.56),
          ),
          const Positioned(
            right: 54,
            top: 10,
            child: _SnowThumbDot(size: 2.4, opacity: 0.78),
          ),
          const Positioned(
            right: 22,
            top: 7,
            child: _SnowThumbDot(size: 1.7, opacity: 0.62),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 22, 14, 14),
            child: Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Container(
                    height: 36,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[Color(0xFF17191E), Color(0xFF111216)],
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0x52D7E6F8),
                        width: 1.0,
                      ),
                      boxShadow: const <BoxShadow>[
                        BoxShadow(
                          color: Color(0x2AB9DAFF),
                          blurRadius: 10,
                          offset: Offset(0, -1),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: <Widget>[
                        const Icon(
                          Icons.ac_unit_rounded,
                          size: 12,
                          color: Color(0xFFD7ECFF),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Container(
                            height: 5.5,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          width: 17,
                          height: 17,
                          decoration: const BoxDecoration(
                            color: Color(0xFFF8FAFC),
                            shape: BoxShape.circle,
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: Color(0x45FFFFFF),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 11,
                    right: 11,
                    top: -2.0,
                    height: 3.5,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[Color(0xFFFAFDFF), Color(0xFFBAD4EC)],
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

SettingsKitStyle _skinShopKitStyle(BuildContext context) {
  final AppPalette palette = AppPalette.of(context);
  final bool isDark = Theme.of(context).brightness == Brightness.dark;
  return SettingsKitStyle(
    cardColor: palette.surface,
    softSurfaceColor: isDark ? palette.inputSurface : const Color(0xFFF5EFE8),
    textColor: palette.textPrimary,
    secondaryTextColor: palette.textSecondary,
    accentColor: palette.primary,
    onAccentColor: Colors.white,
    actionForegroundColor: palette.textPrimary,
    borderColor: palette.outline.withValues(alpha: isDark ? 0.24 : 0.45),
    strongBorderColor: palette.outline.withValues(alpha: isDark ? 0.38 : 0.72),
    shadowColor: palette.shadow.withValues(alpha: isDark ? 0.28 : 0.05),
    selectedSurfaceColor: isDark
        ? palette.primary.withValues(alpha: 0.16)
        : const Color(0xFFFFF4ED),
    successColor: palette.success,
    successSurfaceColor: palette.success.withValues(
      alpha: isDark ? 0.16 : 0.12,
    ),
    warningColor: palette.warning,
    warningSurfaceColor: palette.warning.withValues(
      alpha: isDark ? 0.16 : 0.12,
    ),
    errorColor: palette.error,
    errorSurfaceColor: palette.error.withValues(alpha: isDark ? 0.18 : 0.12),
    switchInactiveTrackColor: isDark
        ? const Color(0xFF3A3937)
        : const Color(0xFFE6DDD3),
    isDark: isDark,
    animationDuration: AppMotion.feedback,
    contentAnimationDuration: AppMotion.content,
    animationCurve: AppMotion.curve,
  );
}

class _SnowThumbDot extends StatelessWidget {
  const _SnowThumbDot({required this.size, required this.opacity});

  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFE8F4FF).withValues(alpha: opacity),
        shape: BoxShape.circle,
      ),
    );
  }
}
