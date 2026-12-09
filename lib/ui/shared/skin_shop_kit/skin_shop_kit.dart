import 'package:app_core/settings_ui.dart';
import 'package:flutter/material.dart';

/// Pure UI definition for one customizable skin slot in [SkinShopPageView].
///
/// Kept free of application-specific imports so the entire `skin_shop_kit`
/// module can be extracted into `app_foundation` alongside `settings_ui`.
@immutable
class SkinShopSlotSpec {
  const SkinShopSlotSpec({
    required this.id,
    required this.label,
    required this.icon,
    this.tabKey,
    this.comingSoonTitle,
    this.comingSoonDescription,
    this.comingSoonBadgeLabel,
  });

  final String id;
  final String label;
  final IconData icon;
  final Key? tabKey;
  final String? comingSoonTitle;
  final String? comingSoonDescription;
  final String? comingSoonBadgeLabel;
}

/// Pure UI view data for one skin item displayed in the Skin Shop.
@immutable
class SkinShopItemViewData {
  const SkinShopItemViewData({
    required this.id,
    required this.slotId,
    required this.name,
    required this.tagline,
    required this.priceCoins,
    required this.owned,
    required this.equipped,
    required this.freeClaimAvailable,
    required this.thumbnailBuilder,
    required this.stagePreviewBuilder,
    this.seasonalFree = false,
    this.promoBadgeLabel,
    this.badgeLabel,
    this.recommendedThemeLabel,
    this.preferDarkStage = false,
  });

  final String id;
  final String slotId;
  final String name;
  final String tagline;
  final int priceCoins;
  final bool owned;
  final bool equipped;
  final bool freeClaimAvailable;
  final bool seasonalFree;
  final String? promoBadgeLabel;
  final WidgetBuilder thumbnailBuilder;
  final Widget Function(BuildContext context, bool previewDark)
  stagePreviewBuilder;
  final String? badgeLabel;
  final String? recommendedThemeLabel;
  final bool preferDarkStage;
}

/// Pure UI coin wallet + daily check-in + first-free-claim banner.
class SkinShopWalletBanner extends StatelessWidget {
  const SkinShopWalletBanner({
    super.key,
    required this.coinsLabel,
    required this.checkInButtonLabel,
    required this.checkedInToday,
    required this.onCheckIn,
    this.freeClaimLabel,
    this.streakLabel,
    this.checkInButtonKey,
  });

  final String coinsLabel;
  final String checkInButtonLabel;
  final bool checkedInToday;
  final VoidCallback? onCheckIn;
  final String? freeClaimLabel;
  final String? streakLabel;
  final Key? checkInButtonKey;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return SettingsGroupCard(
      padding: EdgeInsets.symmetric(
        horizontal: style.px(18),
        vertical: style.px(15),
      ),
      children: <Widget>[
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final bool stack = constraints.maxWidth < style.px(440);
            final Widget walletInfo = Row(
              children: <Widget>[
                Container(
                  width: style.px(42),
                  height: style.px(42),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: style.warningSurfaceColor,
                    borderRadius: BorderRadius.circular(style.px(12)),
                    border: Border.all(
                      color: style.warningColor.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Icon(
                    Icons.monetization_on_rounded,
                    size: style.px(22),
                    color: style.warningColor,
                  ),
                ),
                SizedBox(width: style.px(12)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: style.px(8),
                        runSpacing: style.px(4),
                        children: <Widget>[
                          Text(
                            coinsLabel,
                            key: const ValueKey<String>('skin-shop-coins'),
                            style: TextStyle(
                              fontSize: style.font(17),
                              height: 1.2,
                              fontWeight: FontWeight.w700,
                              color: style.textColor,
                            ),
                          ),
                          if (freeClaimLabel != null &&
                              freeClaimLabel!.isNotEmpty)
                            SettingsStatusBadge(
                              label: freeClaimLabel!,
                              tone: SettingsStatusTone.success,
                              compact: true,
                            ),
                        ],
                      ),
                      if (streakLabel != null &&
                          streakLabel!.isNotEmpty) ...<Widget>[
                        SizedBox(height: style.px(3)),
                        Text(
                          streakLabel!,
                          style: TextStyle(
                            fontSize: style.font(12.5),
                            color: style.secondaryTextColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );

            final Widget actionButton = checkedInToday
                ? OutlinedButton.icon(
                    key: checkInButtonKey,
                    onPressed: null,
                    icon: Icon(Icons.check_circle_rounded, size: style.px(17)),
                    label: Text(checkInButtonLabel),
                    style: style.outlinedButtonStyle(context),
                  )
                : FilledButton.icon(
                    key: checkInButtonKey,
                    onPressed: onCheckIn,
                    icon: Icon(
                      Icons.event_available_rounded,
                      size: style.px(17),
                    ),
                    label: Text(checkInButtonLabel),
                    style: style.primaryButtonStyle(context),
                  );

            if (stack) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  walletInfo,
                  SizedBox(height: style.px(12)),
                  actionButton,
                ],
              );
            }
            return Row(
              children: <Widget>[
                Expanded(child: walletInfo),
                SizedBox(width: style.px(14)),
                actionButton,
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Interactive live sandbox preview card placed at the top of a Skin Shop slot.
class SkinShopPreviewStage extends StatelessWidget {
  const SkinShopPreviewStage({
    super.key,
    required this.item,
    required this.previewDark,
    required this.onPreviewDarkChanged,
    required this.lightStageLabel,
    required this.darkStageLabel,
    required this.actionLabel,
    required this.actionPrimary,
    required this.onAction,
    this.actionKey,
    this.actionIcon,
  });

  final SkinShopItemViewData item;
  final bool previewDark;
  final ValueChanged<bool> onPreviewDarkChanged;
  final String lightStageLabel;
  final String darkStageLabel;
  final String actionLabel;
  final bool actionPrimary;
  final VoidCallback? onAction;
  final Key? actionKey;
  final IconData? actionIcon;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color stageBg = previewDark
        ? const Color(0xFF121311)
        : const Color(0xFFFFFAF4);
    final Color stageBorder = previewDark
        ? Colors.white.withValues(alpha: 0.12)
        : const Color(0x28A76D48);

    final Widget actionButton = actionPrimary
        ? FilledButton.icon(
            key: actionKey,
            onPressed: onAction,
            icon: Icon(actionIcon ?? Icons.auto_awesome_rounded, size: 17),
            label: Text(actionLabel),
            style: style.primaryButtonStyle(context),
          )
        : OutlinedButton.icon(
            key: actionKey,
            onPressed: onAction,
            icon: Icon(
              actionIcon ?? Icons.check_circle_outline_rounded,
              size: 17,
            ),
            label: Text(actionLabel),
            style: style.outlinedButtonStyle(context),
          );

    return SettingsGroupCard(
      footer: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final bool stack = constraints.maxWidth < style.px(460);
          final Widget taglineWidget = Text(
            item.tagline,
            style: TextStyle(
              fontSize: style.font(13),
              height: 1.35,
              color: style.secondaryTextColor,
            ),
          );
          if (stack) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                taglineWidget,
                SizedBox(height: style.px(12)),
                actionButton,
              ],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: taglineWidget),
              SizedBox(width: style.px(16)),
              actionButton,
            ],
          );
        },
      ),
      children: <Widget>[
        Padding(
          padding: EdgeInsets.all(style.px(18)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final bool compact = constraints.maxWidth < style.px(440);
                  final Widget meta = Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: style.px(8),
                    runSpacing: style.px(6),
                    children: <Widget>[
                      Text(
                        item.name,
                        key: const ValueKey<String>('skin-shop-preview-title'),
                        style: TextStyle(
                          fontSize: style.font(16),
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: style.textColor,
                        ),
                      ),
                      if (item.badgeLabel != null &&
                          item.badgeLabel!.isNotEmpty)
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: style.px(8),
                            vertical: style.px(3),
                          ),
                          decoration: BoxDecoration(
                            color: style.accentColor.withValues(
                              alpha: style.isDark ? 0.18 : 0.12,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            item.badgeLabel!,
                            style: TextStyle(
                              fontSize: style.font(11.5),
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              color: style.accentColor,
                            ),
                          ),
                        ),
                      if (item.promoBadgeLabel != null &&
                          item.promoBadgeLabel!.isNotEmpty)
                        SettingsStatusBadge(
                          label: item.promoBadgeLabel!,
                          tone: SettingsStatusTone.success,
                          compact: true,
                        ),
                      if (item.recommendedThemeLabel != null &&
                          item.recommendedThemeLabel!.isNotEmpty)
                        SettingsStatusBadge(
                          label: item.recommendedThemeLabel!,
                          tone: SettingsStatusTone.neutral,
                          compact: true,
                        ),
                    ],
                  );
                  final Widget backdropToggle = SettingsSegmentedControl<bool>(
                    key: const ValueKey<String>('skin-shop-backdrop-toggle'),
                    selectedValue: previewDark,
                    options: <SettingsSegmentOption<bool>>[
                      SettingsSegmentOption<bool>(
                        value: false,
                        label: lightStageLabel,
                      ),
                      SettingsSegmentOption<bool>(
                        value: true,
                        label: darkStageLabel,
                      ),
                    ],
                    onChanged: onPreviewDarkChanged,
                  );
                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        meta,
                        SizedBox(height: style.px(10)),
                        backdropToggle,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Expanded(child: meta),
                      SizedBox(width: style.px(12)),
                      backdropToggle,
                    ],
                  );
                },
              ),
              SizedBox(height: style.px(14)),
              AnimatedContainer(
                key: const ValueKey<String>('skin-shop-preview-stage'),
                duration: style.duration(context),
                curve: style.animationCurve,
                clipBehavior: Clip.antiAlias,
                padding: EdgeInsets.symmetric(
                  horizontal: style.px(16),
                  vertical: style.px(22),
                ),
                decoration: BoxDecoration(
                  color: stageBg,
                  borderRadius: BorderRadius.circular(style.px(12)),
                  border: Border.all(color: stageBorder),
                ),
                child: AnimatedSwitcher(
                  duration: style.contentDuration(context),
                  switchInCurve: style.animationCurve,
                  switchOutCurve: Curves.easeIn,
                  child: KeyedSubtree(
                    key: ValueKey<String>('${item.id}-$previewDark'),
                    child: item.stagePreviewBuilder(context, previewDark),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Responsive card grid for browsing skins within one [SkinShopSlotSpec].
class SkinShopGrid extends StatelessWidget {
  const SkinShopGrid({
    super.key,
    required this.items,
    required this.selectedItemId,
    required this.onSelectItem,
    required this.equippedLabel,
    required this.ownedLabel,
    required this.freeLabel,
    required this.priceLabelBuilder,
    this.seasonalFreeLabel,
    this.seasonalEquippedLabel,
  });

  final List<SkinShopItemViewData> items;
  final String selectedItemId;
  final ValueChanged<String> onSelectItem;
  final String equippedLabel;
  final String ownedLabel;
  final String freeLabel;
  final String Function(int priceCoins) priceLabelBuilder;
  final String? seasonalFreeLabel;
  final String? seasonalEquippedLabel;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final int columns = width >= style.px(620)
            ? 3
            : width >= style.px(300)
            ? 2
            : 1;
        final double spacing = style.px(12);
        final double cardWidth = (width - spacing * (columns - 1)) / columns;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: <Widget>[
            for (final SkinShopItemViewData item in items)
              SizedBox(
                width: cardWidth,
                child: _SkinShopItemCard(
                  item: item,
                  selected: item.id == selectedItemId,
                  equippedLabel: equippedLabel,
                  ownedLabel: ownedLabel,
                  freeLabel: freeLabel,
                  seasonalFreeLabel: seasonalFreeLabel ?? freeLabel,
                  seasonalEquippedLabel: seasonalEquippedLabel ?? equippedLabel,
                  priceLabel: priceLabelBuilder(item.priceCoins),
                  onTap: () => onSelectItem(item.id),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SkinShopItemCard extends StatefulWidget {
  const _SkinShopItemCard({
    required this.item,
    required this.selected,
    required this.equippedLabel,
    required this.ownedLabel,
    required this.freeLabel,
    required this.seasonalFreeLabel,
    required this.seasonalEquippedLabel,
    required this.priceLabel,
    required this.onTap,
  });

  final SkinShopItemViewData item;
  final bool selected;
  final String equippedLabel;
  final String ownedLabel;
  final String freeLabel;
  final String seasonalFreeLabel;
  final String seasonalEquippedLabel;
  final String priceLabel;
  final VoidCallback onTap;

  @override
  State<_SkinShopItemCard> createState() => _SkinShopItemCardState();
}

class _SkinShopItemCardState extends State<_SkinShopItemCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Duration duration = style.duration(context);
    final SkinShopItemViewData item = widget.item;
    final (
      String statusLabel,
      SettingsStatusTone statusTone,
    ) = item.equipped && !item.owned && item.seasonalFree
        ? (widget.seasonalEquippedLabel, SettingsStatusTone.success)
        : item.equipped
        ? (widget.equippedLabel, SettingsStatusTone.success)
        : item.owned
        ? (widget.ownedLabel, SettingsStatusTone.neutral)
        : item.seasonalFree
        ? (widget.seasonalFreeLabel, SettingsStatusTone.success)
        : item.freeClaimAvailable
        ? (widget.freeLabel, SettingsStatusTone.success)
        : (widget.priceLabel, SettingsStatusTone.warning);

    final Color borderColor = widget.selected
        ? style.accentColor
        : _hovered
        ? Color.lerp(style.strongBorderColor, style.accentColor, 0.45)!
        : style.borderColor;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: item.name,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey<String>('skin-shop-item-${item.id}'),
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(style.px(14)),
            child: AnimatedContainer(
              duration: duration,
              curve: style.animationCurve,
              transform: Matrix4.translationValues(
                0,
                _hovered && !widget.selected ? -style.px(2) : 0,
                0,
              ),
              padding: EdgeInsets.all(style.px(11)),
              decoration: BoxDecoration(
                color: widget.selected
                    ? style.selectedSurfaceColor
                    : style.cardColor,
                borderRadius: BorderRadius.circular(style.px(14)),
                border: Border.all(
                  color: borderColor,
                  width: widget.selected ? style.px(1.8) : 1,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: style.shadowColor.withValues(
                      alpha: _hovered ? (style.isDark ? 0.38 : 0.14) : 0.06,
                    ),
                    blurRadius: style.px(_hovered ? 14 : 10),
                    offset: Offset(0, style.px(_hovered ? 4 : 2)),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    height: style.px(78),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(style.px(9)),
                      child: AnimatedScale(
                        scale: _hovered ? 1.02 : 1.0,
                        duration: duration,
                        curve: style.animationCurve,
                        child: item.thumbnailBuilder(context),
                      ),
                    ),
                  ),
                  SizedBox(height: style.px(10)),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: style.font(14),
                            height: 1.2,
                            fontWeight: widget.selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: style.textColor,
                          ),
                        ),
                      ),
                      SizedBox(width: style.px(6)),
                      SettingsStatusBadge(
                        label: statusLabel,
                        tone: statusTone,
                        compact: true,
                      ),
                    ],
                  ),
                  if (item.recommendedThemeLabel != null &&
                      item.recommendedThemeLabel!.isNotEmpty) ...<Widget>[
                    SizedBox(height: style.px(5)),
                    Text(
                      item.recommendedThemeLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: style.font(11.5),
                        color: style.secondaryTextColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Calm placeholder card rendered for reserved future customization slots.
class SkinShopEmptySlotCard extends StatelessWidget {
  const SkinShopEmptySlotCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.badgeLabel,
  });

  final IconData icon;
  final String title;
  final String description;
  final String badgeLabel;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return SettingsGroupCard(
      padding: EdgeInsets.symmetric(
        horizontal: style.px(24),
        vertical: style.px(32),
      ),
      children: <Widget>[
        Center(
          child: Container(
            width: style.px(52),
            height: style.px(52),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: style.softSurfaceColor,
              borderRadius: BorderRadius.circular(style.px(15)),
              border: Border.all(color: style.borderColor),
            ),
            child: Icon(
              icon,
              size: style.px(24),
              color: style.secondaryTextColor,
            ),
          ),
        ),
        SizedBox(height: style.px(14)),
        Center(
          child: SettingsStatusBadge(
            label: badgeLabel,
            tone: SettingsStatusTone.neutral,
            compact: true,
          ),
        ),
        SizedBox(height: style.px(10)),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: style.font(16),
            fontWeight: FontWeight.w700,
            color: style.textColor,
          ),
        ),
        SizedBox(height: style.px(6)),
        Text(
          description,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: style.font(13),
            height: 1.45,
            color: style.secondaryTextColor,
          ),
        ),
      ],
    );
  }
}

/// Soft-guidance user choice when equipping a skin that recommends another theme.
enum SkinThemeMismatchChoice { switchThemeAndEquip, keepThemeAndEquip }

/// Presents a non-blocking recommendation dialog when the skin's recommended
/// theme differs from the current global theme.
Future<SkinThemeMismatchChoice?> showSkinThemeRecommendationDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String switchAndEquipLabel,
  required String keepAndEquipLabel,
}) {
  final SettingsKitStyle style = SettingsKitScope.of(context);
  return showDialog<SkinThemeMismatchChoice>(
    context: context,
    builder: (BuildContext dialogContext) {
      return SettingsKitScope(
        style: style,
        child: AlertDialog(
          backgroundColor: style.cardColor,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(style.px(16)),
            side: BorderSide(color: style.borderColor),
          ),
          title: Text(
            title,
            style: TextStyle(
              fontSize: style.font(17),
              fontWeight: FontWeight.w700,
              color: style.textColor,
            ),
          ),
          content: Text(
            message,
            style: TextStyle(
              fontSize: style.font(13.5),
              height: 1.45,
              color: style.secondaryTextColor,
            ),
          ),
          actionsPadding: EdgeInsets.fromLTRB(
            style.px(18),
            0,
            style.px(18),
            style.px(16),
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('skin-shop-keep-theme-equip'),
              onPressed: () => Navigator.of(
                dialogContext,
              ).pop(SkinThemeMismatchChoice.keepThemeAndEquip),
              style: style.textButtonStyle(dialogContext),
              child: Text(keepAndEquipLabel),
            ),
            FilledButton(
              key: const ValueKey<String>('skin-shop-switch-theme-equip'),
              onPressed: () => Navigator.of(
                dialogContext,
              ).pop(SkinThemeMismatchChoice.switchThemeAndEquip),
              style: style.primaryButtonStyle(dialogContext),
              child: Text(switchAndEquipLabel),
            ),
          ],
        ),
      );
    },
  );
}
