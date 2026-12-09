import 'dart:math' as math;

import 'package:app_core/settings_ui.dart';
import 'package:flutter/material.dart';

import '../../app/state/app_controller.dart';
import '../../core/localization/app_copy.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/color_scheme_option.dart';
import '../../features/skins/models/skin_shop_models.dart';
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
  });

  final AppController controller;
  final SkinSlot initialSlot;
  final bool desktop;

  @override
  State<SkinShopScreen> createState() => _SkinShopScreenState();
}

class _SkinShopScreenState extends State<SkinShopScreen> {
  late SkinSlot _activeSlot;
  final Map<SkinSlot, String> _selectedBySlot = <SkinSlot, String>{};
  late bool _previewDark;
  bool _previewDarkTouched = false;

  @override
  void initState() {
    super.initState();
    _activeSlot = widget.initialSlot;
    for (final SkinSlot slot in SkinSlot.values) {
      _selectedBySlot[slot] = widget.controller.equippedSkinIdFor(slot);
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
    final String equippedId = widget.controller.equippedSkinIdFor(slot);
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
        .checkInForSkinCoins();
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
    SkinDefinition skin,
  ) async {
    final AppCopy copy = widget.controller.copy;
    final SkinUnlockOutcome outcome = await widget.controller.unlockSkin(
      skin.id,
    );
    if (!kitContext.mounted) return;
    switch (outcome) {
      case SkinUnlockOutcome.claimedFree:
      case SkinUnlockOutcome.unlockedWithCoins:
        await _equipWithThemeGuidance(kitContext, skin, unlockOutcome: outcome);
      case SkinUnlockOutcome.alreadyOwned:
        await _equipWithThemeGuidance(kitContext, skin);
      case SkinUnlockOutcome.insufficientCoins:
        if (!widget.controller.hasCheckedInSkinShopToday()) {
          await _handleCheckIn(kitContext);
        } else {
          _showToast(
            kitContext,
            copy.localized(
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

    await controller.equipSkin(skin.slot, skin.id);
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
      comingSoonBadgeLabel: copy.localized('即将开放', 'Coming soon'),
      comingSoonTitle: copy.localized(
        '界面氛围皮肤筹备中',
        'Workspace ambience coming soon',
      ),
      comingSoonDescription: copy.localized(
        '已为工作区氛围预留槽位，后续可叠加桌布质感、书房木纹或季节限定光影背景。',
        'Reserved for ambient workspace overlays such as tabletop textures, warm study grain, and seasonal lighting.',
      ),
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
    final bool equipped = controller.equippedSkinIdFor(skin.slot) == skin.id;
    return SkinShopItemViewData(
      id: skin.id,
      slotId: skin.slot.code,
      name: skin.localizedName(copy.isChinese),
      tagline: skin.localizedTagline(copy.isChinese),
      priceCoins: skin.priceCoins,
      owned: owned,
      equipped: equipped,
      freeClaimAvailable: !owned && controller.canClaimFreeSkin,
      badgeLabel: skin.localizedBadge(copy.isChinese),
      recommendedThemeLabel: _recommendedLabel(skin, copy),
      preferDarkStage: skin.recommendedTheme == ColorSchemeOption.spatialCinema,
      thumbnailBuilder: (BuildContext context) =>
          _ComposerSkinThumbnail(skinId: skin.id),
      stagePreviewBuilder: (BuildContext context, bool previewDark) =>
          _SkinComposerSandboxPreview(
            skinId: skin.id,
            previewDark: previewDark,
            isChinese: copy.isChinese,
            desktop: widget.desktop,
          ),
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
        final bool checkedInToday = controller.hasCheckedInSkinShopToday();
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
                    streakLabel: controller.skinCheckInStreak > 0
                        ? copy.localized(
                            '每日签到 +${SkinShopCatalog.dailyCheckInReward} 金币 · 已连续签到 ${controller.skinCheckInStreak} 天',
                            'Daily check-in +${SkinShopCatalog.dailyCheckInReward} coins · ${controller.skinCheckInStreak}-day streak',
                          )
                        : copy.localized(
                            '每日签到 +${SkinShopCatalog.dailyCheckInReward} 金币，攒够即可免费兑换皮肤',
                            'Check in daily for +${SkinShopCatalog.dailyCheckInReward} coins to unlock skins free',
                          ),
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
                      copy.localized(
                        '${activeSlotSpec.label} · 全部皮肤 (${viewItems.length})',
                        '${activeSlotSpec.label} · All Skins (${viewItems.length})',
                      ),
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
    final bool canClaimFree = controller.canClaimFreeSkin;
    final int missingCoins = controller.skinShopState.missingCoinsFor(skin);

    final String actionLabel;
    final bool actionPrimary;
    final IconData actionIcon;
    final VoidCallback? onAction;

    if (equipped) {
      actionLabel = copy.localized('当前使用中', 'Currently equipped');
      actionPrimary = false;
      actionIcon = Icons.check_circle_rounded;
      onAction = null;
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
/// Responds smoothly to focus and typing energy using implicit animations
/// (zero infinite repeating tickers) so users can test how each skin feels
/// before claiming or equipping it.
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
  bool _sentHintVisible = false;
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

  void _handleSandboxSend() {
    setState(() {
      _textController.clear();
      _sentHintVisible = true;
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
    final bool fireside =
        widget.skinId == SkinShopCatalog.composerFiresideId &&
        FiresideComposerSurface.supportsViewport(
          context,
          desktop: widget.desktop,
        );
    final bool frostSnow =
        widget.skinId == SkinShopCatalog.composerFrostSnowId &&
        FrostSnowComposerSurface.supportsViewport(
          context,
          desktop: widget.desktop,
        );
    final bool wideDecorated = fireside || frostSnow;

    final Widget composer = switch (widget.skinId) {
      SkinShopCatalog.composerFiresideId when fireside => Padding(
        padding: const EdgeInsets.fromLTRB(34, 44, 34, 16),
        child: FiresideComposerSurface(
          textController: _textController,
          focused: _focusNode.hasFocus,
          sendPulse: _sendPulse,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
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
            ),
          ),
        ),
      ),
      SkinShopCatalog.composerFiresideId => _buildCompactFiresideComposer(
        context,
        duration: duration,
        energy: energy,
        hintText: hintText,
      ),
      SkinShopCatalog.composerFrostSnowId when frostSnow => Padding(
        padding: const EdgeInsets.fromLTRB(26, 86, 26, 12),
        child: FrostSnowComposerSurface(
          focused: _focusNode.hasFocus,
          sendPulse: _sendPulse,
          curtainHeight: 96,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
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
            ),
          ),
        ),
      ),
      SkinShopCatalog.composerFrostSnowId => _buildCompactFrostSnowComposer(
        context,
        duration: duration,
        energy: energy,
        hintText: hintText,
      ),
      SkinShopCatalog.composerCinemaStarlightId =>
        _buildCinemaStarlightComposer(
          context,
          duration: duration,
          energy: energy,
          hintText: hintText,
        ),
      SkinShopCatalog.composerParchmentId => _buildParchmentComposer(
        context,
        duration: duration,
        energy: energy,
        hintText: hintText,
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            composer,
            SizedBox(height: fireside ? 22 : 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  Icons.touch_app_rounded,
                  size: 13,
                  color: dark
                      ? Colors.white.withValues(alpha: 0.48)
                      : const Color(0xFF8C7765),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    _sentHintVisible
                        ? (widget.isChinese
                              ? '试玩预览 · 当前仅预览效果，不消耗 AI 额度'
                              : 'Interactive preview · does not consume AI quota')
                        : widget.skinId == SkinShopCatalog.composerFrostSnowId
                        ? (widget.isChinese
                              ? '实时交互试玩区 · 划过或点击顶边积雪脊可拂散雪尘'
                              : 'Live sandbox · brush or click the top snow ridge')
                        : (widget.isChinese
                              ? '实时交互试玩区 · 点击输入可触发光效升温'
                              : 'Live interactive sandbox · type to warm up the glow'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: dark
                          ? Colors.white.withValues(alpha: 0.56)
                          : const Color(0xFF8C7765),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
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

  Widget _buildCompactFiresideComposer(
    BuildContext context, {
    required Duration duration,
    required double energy,
    required String hintText,
  }) {
    final double glowAlpha = 0.24 + energy * 0.26;
    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.curve,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFFFFFDF9), Color(0xFFFDF2E4)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Color.lerp(
            const Color(0xFFEBC8A0),
            const Color(0xFFE87A45),
            energy * 0.7,
          )!,
          width: 1.4,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0xFFF05136).withValues(alpha: glowAlpha),
            blurRadius: 24 + energy * 14,
            spreadRadius: -3,
            offset: Offset(0, 10 + energy * 3),
          ),
          BoxShadow(
            color: const Color(0xFFFFA64A).withValues(alpha: glowAlpha * 0.85),
            blurRadius: 16 + energy * 8,
            spreadRadius: -2,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22.6),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _FiresideFiligreePainter(energy: energy),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
              child: _composerInner(
                textColor: const Color(0xFF3E2617),
                hintColor: const Color(0xFF9F7B5E),
                hintText: hintText,
                chipColor: const Color(0xFFF7E4CC),
                chipTextColor: const Color(0xFF9C4E22),
                sendBackground: const Color(0xFFD95A2B),
                sendForeground: const Color(0xFFFFF8F0),
                chipLabel: widget.isChinese ? '壁炉暖光' : 'Fireside',
                chipIcon: Icons.local_fire_department_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactFrostSnowComposer(
    BuildContext context, {
    required Duration duration,
    required double energy,
    required String hintText,
  }) {
    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.curve,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF16171B), Color(0xFF111215)],
        ),
        borderRadius: BorderRadius.circular(21),
        border: Border.all(
          color: Color.lerp(
            const Color(0x33D7E6F8),
            const Color(0x66DCECFF),
            energy,
          )!,
          width: 1.2,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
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
        ),
      ),
    );
  }

  Widget _buildCinemaStarlightComposer(
    BuildContext context, {
    required Duration duration,
    required double energy,
    required String hintText,
  }) {
    final double glowAlpha = 0.24 + energy * 0.28;
    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.curve,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF202124), Color(0xFF141517)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Color.lerp(
            Colors.white.withValues(alpha: 0.16),
            const Color(0xFFE55348),
            0.25 + energy * 0.55,
          )!,
          width: 1.2,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0xFFE2463A).withValues(alpha: glowAlpha),
            blurRadius: 24 + energy * 12,
            spreadRadius: -3,
            offset: Offset(0, 9 + energy * 3),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.42),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20.8),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _StarlightArcPainter(energy: energy),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
              child: _composerInner(
                textColor: const Color(0xFFF5F3F0),
                hintColor: Colors.white.withValues(alpha: 0.44),
                hintText: hintText,
                chipColor: const Color(0xFF2B2223),
                chipTextColor: const Color(0xFFF28B82),
                sendBackground: const Color(0xFFE0483D),
                sendForeground: Colors.white,
                chipLabel: widget.isChinese ? '星轨微光' : 'Starlight',
                chipIcon: Icons.auto_awesome_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParchmentComposer(
    BuildContext context, {
    required Duration duration,
    required double energy,
    required String hintText,
  }) {
    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.curve,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFFFDF6E7), Color(0xFFF3E4C6)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Color.lerp(
            const Color(0xFFC8A165),
            const Color(0xFF9C6626),
            energy * 0.65,
          )!,
          width: 1.5,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(
              0xFF6B481F,
            ).withValues(alpha: 0.12 + energy * 0.06),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16.5),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _ParchmentCornerPainter(energy: energy),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
              child: _composerInner(
                textColor: const Color(0xFF3A2816),
                hintColor: const Color(0xFF8F7452),
                hintText: hintText,
                chipColor: const Color(0xFFEAD7B4),
                chipTextColor: const Color(0xFF6E4618),
                sendBackground: const Color(0xFF8C5828),
                sendForeground: const Color(0xFFFFF8EC),
                chipLabel: widget.isChinese ? '桌游羊皮纸' : 'Tabletop',
                chipIcon: Icons.casino_outlined,
              ),
            ),
          ],
        ),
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
    required String chipLabel,
    IconData chipIcon = Icons.auto_awesome_outlined,
    bool fireside = false,
    bool frostSnow = false,
  }) {
    final bool large = fireside || frostSnow;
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
                  decoration: fireside && !MediaQuery.highContrastOf(context)
                      ? const BoxDecoration(
                          gradient: FiresideComposerSurface.actionGradient,
                          shape: BoxShape.circle,
                        )
                      : null,
                  child: InkWell(
                    onTap: _handleSandboxSend,
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      width: large ? 40 : 30,
                      height: large ? 40 : 30,
                      child: Icon(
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
      SkinShopCatalog.composerCinemaStarlightId => _buildCinemaThumb(),
      SkinShopCatalog.composerParchmentId => _buildParchmentThumb(),
      _ => _buildDefaultThumb(context),
    };
  }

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

  Widget _buildCinemaThumb() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF141517), Color(0xFF0D0E10)],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      child: Center(
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            color: const Color(0xFF1D1E21),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: const Color(0xFFE0483D).withValues(alpha: 0.55),
              width: 1.1,
            ),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x50E2463A),
                blurRadius: 12,
                offset: Offset(0, 3),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.auto_awesome_rounded,
                size: 12,
                color: Color(0xFFF28B82),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  color: Color(0xFFE0483D),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildParchmentThumb() {
    return Container(
      color: const Color(0xFFF5EBD8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      child: Center(
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: <Color>[Color(0xFFFDF6E7), Color(0xFFF1E0BD)],
            ),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFC39B5D), width: 1.3),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.casino_outlined,
                size: 13,
                color: Color(0xFF8C5828),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD5BC91),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  color: Color(0xFF8C5828),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FiresideFiligreePainter extends CustomPainter {
  const _FiresideFiligreePainter({required this.energy});

  final double energy;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect hearthRect = Rect.fromLTWH(
      0,
      size.height * 0.45,
      size.width,
      size.height * 0.55,
    );
    final Paint hearthPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, 1.1),
        radius: 0.95,
        colors: <Color>[
          const Color(0xFFF05136).withValues(alpha: 0.16 + energy * 0.16),
          const Color(0xFFFFA64A).withValues(alpha: 0.10 + energy * 0.10),
          Colors.transparent,
        ],
      ).createShader(hearthRect);
    canvas.drawRect(hearthRect, hearthPaint);

    final Paint starPaint = Paint()
      ..color = const Color(0xFFD99646).withValues(alpha: 0.45 + energy * 0.30)
      ..style = PaintingStyle.fill;
    _drawFourPointStar(canvas, Offset(size.width - 28, 16), 5.5, starPaint);
    _drawFourPointStar(canvas, Offset(size.width - 48, 25), 3.4, starPaint);
    _drawFourPointStar(canvas, Offset(20, 14), 3.6, starPaint);

    final Paint emberPaint = Paint()
      ..color = const Color(0xFFE86F35).withValues(alpha: 0.28 + energy * 0.32);
    const List<Offset> embers = <Offset>[
      Offset(0.18, 0.84),
      Offset(0.36, 0.78),
      Offset(0.58, 0.86),
      Offset(0.76, 0.74),
      Offset(0.84, 0.88),
    ];
    for (int i = 0; i < embers.length; i++) {
      final Offset p = embers[i];
      canvas.drawCircle(
        Offset(p.dx * size.width, p.dy * size.height - energy * 5),
        1.6 + (i % 2) * 0.8,
        emberPaint,
      );
    }
  }

  void _drawFourPointStar(Canvas canvas, Offset c, double r, Paint paint) {
    final Path path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _FiresideFiligreePainter oldDelegate) =>
      oldDelegate.energy != energy;
}

class _StarlightArcPainter extends CustomPainter {
  const _StarlightArcPainter({required this.energy});

  final double energy;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint arcPaint = Paint()
      ..color = const Color(0xFFE55348).withValues(alpha: 0.16 + energy * 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final Rect oval = Rect.fromLTWH(
      -size.width * 0.12,
      size.height * 0.35,
      size.width * 1.24,
      size.height * 1.3,
    );
    canvas.drawArc(oval, -math.pi * 0.82, math.pi * 0.64, false, arcPaint);

    final Paint dotPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28 + energy * 0.26);
    canvas.drawCircle(Offset(size.width * 0.78, 16), 1.4, dotPaint);
    canvas.drawCircle(Offset(size.width * 0.86, 26), 1.1, dotPaint);
    canvas.drawCircle(Offset(size.width * 0.68, 22), 0.9, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _StarlightArcPainter oldDelegate) =>
      oldDelegate.energy != energy;
}

class _ParchmentCornerPainter extends CustomPainter {
  const _ParchmentCornerPainter({required this.energy});

  final double energy;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint linePaint = Paint()
      ..color = const Color(0xFFB98B48).withValues(alpha: 0.32 + energy * 0.24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final RRect inner = RRect.fromRectAndRadius(
      Rect.fromLTWH(5, 5, size.width - 10, size.height - 10),
      const Radius.circular(12),
    );
    canvas.drawRRect(inner, linePaint);
  }

  @override
  bool shouldRepaint(covariant _ParchmentCornerPainter oldDelegate) =>
      oldDelegate.energy != energy;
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
