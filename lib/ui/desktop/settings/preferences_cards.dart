part of '../settings_pane.dart';

class _GeneralCard extends StatelessWidget {
  const _GeneralCard({
    required this.controller,
    required this.saving,
    required this.onLanguage,
    required this.onStartupUpdates,
    required this.onVoiceReply,
  });

  final AppController controller;
  final bool saving;
  final ValueChanged<AppLanguage> onLanguage;
  final ValueChanged<bool> onStartupUpdates;
  final ValueChanged<bool> onVoiceReply;

  @override
  Widget build(BuildContext context) {
    final AppCopy copy = controller.copy;
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return SettingsGroupCard(
      key: ValueKey<String>(
        'desktop-settings-card-${copy.localized('通用', 'General')}',
      ),
      children: <Widget>[
        SettingsRow(
          title: copy.localized('界面语言', 'Interface language'),
          subtitle: copy.localized(
            '切换应用界面显示与提示语言',
            'Switch interface display and prompt language',
          ),
          trailing: SettingsDropdownField<AppLanguage>(
            formFieldKey: const ValueKey<String>('desktop-settings-language'),
            value: controller.language,
            items: AppLanguage.values,
            labelOf: (AppLanguage language) => language.label,
            enabled: !saving,
            width: style.px(210),
            onChanged: (AppLanguage? value) {
              if (value != null) onLanguage(value);
            },
          ),
        ),
        if (!kIsWeb)
          SettingsSwitchRow(
            key: const ValueKey<String>(
              'desktop-settings-startup-update-check',
            ),
            title: copy.localized('启动时检查更新', 'Check for updates on startup'),
            subtitle: copy.localized(
              '启动应用时自动检查当前平台的新版本',
              'Automatically check for updates on startup',
            ),
            value: controller.checkForUpdates,
            onChanged: saving ? null : onStartupUpdates,
          ),
        SettingsSwitchRow(
          key: const ValueKey<String>('desktop-settings-voice-reply'),
          title: copy.localized('语音朗读', 'Voice output'),
          subtitle: controller.voiceReplyAvailable
              ? copy.localized(
                  '回答完成后自动朗读内容',
                  'Read assistant replies aloud automatically',
                )
              : copy.localized('当前设备不可用', 'Unavailable on this device'),
          value: controller.voiceReplyEnabled,
          onChanged: !saving && controller.voiceReplyAvailable
              ? onVoiceReply
              : null,
        ),
      ],
    );
  }
}

class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({
    required this.controller,
    required this.saving,
    required this.onSelectTheme,
  });

  final AppController controller;
  final bool saving;
  final ValueChanged<ColorSchemeOption> onSelectTheme;

  @override
  Widget build(BuildContext context) {
    const List<ColorSchemeOption> schemes = [
      ColorSchemeOption.warmwoodStudy,
      ColorSchemeOption.spatialCinema,
    ];
    final AppCopy copy = controller.copy;
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return SettingsGroupCard(
      key: ValueKey<String>(
        'desktop-settings-card-${copy.localized('外观与主题', 'Appearance & Theme')}',
      ),
      padding: EdgeInsets.all(style.px(24)),
      children: <Widget>[
        Text(
          copy.localized('外观与主题', 'Appearance & Theme'),
          style: TextStyle(
            fontSize: style.font(16),
            height: 1.25,
            fontWeight: FontWeight.w700,
            color: style.textColor,
          ),
        ),
        SizedBox(height: style.px(4)),
        Text(
          copy.colorSchemeHint,
          style: TextStyle(
            fontSize: style.font(13),
            height: 1.35,
            color: style.secondaryTextColor,
          ),
        ),
        SizedBox(height: style.px(18)),
        Row(
          children: <Widget>[
            for (int index = 0; index < schemes.length; index++) ...<Widget>[
              if (index > 0) SizedBox(width: style.px(16)),
              Expanded(
                child: _ThemePreview(
                  scheme: schemes[index],
                  selected: controller.colorScheme == schemes[index],
                  enabled: !saving,
                  label: controller.copy.colorSchemeName(schemes[index]),
                  statusText: controller.colorScheme == schemes[index]
                      ? copy.localized('使用中', 'Active')
                      : schemes[index] == ColorSchemeOption.spatialCinema
                      ? copy.localized('深色沉浸', 'Dark cinema')
                      : copy.localized('温暖浅色', 'Warm light'),
                  onTap: () => onSelectTheme(schemes[index]),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _SkinShopCard extends StatelessWidget {
  const _SkinShopCard({required this.controller, required this.onOpenShop});

  final AppController controller;
  final VoidCallback onOpenShop;

  @override
  Widget build(BuildContext context) {
    final AppCopy copy = controller.copy;
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final SkinDefinition equippedComposer = controller.equippedSkinFor(
      SkinSlot.composer,
    );
    final bool hasSeasonalFree = controller.hasActiveSeasonalFreeSkin();
    final bool canClaimFree = controller.canClaimFreeSkin;
    return SettingsGroupCard(
      key: ValueKey<String>(
        'desktop-settings-card-${copy.localized('皮肤商店', 'Skin Shop')}',
      ),
      children: <Widget>[
        SettingsRow(
          key: const ValueKey<String>('desktop-settings-skin-shop'),
          title: copy.localized('皮肤商店', 'Skin Shop'),
          titleBadge: SettingsStatusBadge(
            label: hasSeasonalFree
                ? copy.localized('限时免费', 'Limited free')
                : canClaimFree
                ? copy.localized('首款免费', '1 Free Pick')
                : copy.localized(
                    '${controller.skinCoins} 金币',
                    '${controller.skinCoins} coins',
                  ),
            tone: hasSeasonalFree || canClaimFree
                ? SettingsStatusTone.success
                : SettingsStatusTone.warning,
            compact: true,
          ),
          subtitle: copy.localized(
            'AI 输入栏：${equippedComposer.localizedName(true)} · 支持试玩预览与每日签到攒金币兑换',
            'AI Composer: ${equippedComposer.localizedName(false)} · Live preview & daily coin check-in',
          ),
          onTap: onOpenShop,
          trailing: OutlinedButton.icon(
            key: const ValueKey<String>('desktop-settings-open-skin-shop'),
            onPressed: onOpenShop,
            icon: Icon(Icons.storefront_outlined, size: style.px(17)),
            label: Text(copy.localized('进入商店', 'Open shop')),
            style: style.outlinedButtonStyle(context),
          ),
        ),
      ],
    );
  }
}

class _ThemePreview extends StatefulWidget {
  const _ThemePreview({
    required this.scheme,
    required this.selected,
    required this.enabled,
    required this.label,
    required this.statusText,
    required this.onTap,
  });

  final ColorSchemeOption scheme;
  final bool selected;
  final bool enabled;
  final String label;
  final String statusText;
  final VoidCallback onTap;

  @override
  State<_ThemePreview> createState() => _ThemePreviewState();
}

class _ThemePreviewState extends State<_ThemePreview> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final bool hoverActive = _hovered && widget.enabled;
    final Duration duration = style.duration(context);
    final Color borderColor = widget.selected
        ? style.accentColor
        : hoverActive
        ? Color.lerp(style.strongBorderColor, style.accentColor, 0.45)!
        : style.strongBorderColor;
    final TextStyle baseTitle =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final TextStyle baseStatus =
        Theme.of(context).textTheme.bodySmall ?? const TextStyle();

    return Tooltip(
      message: widget.label,
      child: Semantics(
        button: true,
        selected: widget.selected,
        enabled: widget.enabled,
        label: widget.label,
        child: MouseRegion(
          cursor: widget.enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: InkWell(
            onTap: widget.enabled ? widget.onTap : null,
            borderRadius: BorderRadius.circular(style.px(12)),
            child: AnimatedContainer(
              key: ValueKey<String>(
                'desktop-settings-theme-${widget.scheme.code}',
              ),
              duration: duration,
              curve: style.animationCurve,
              transform: Matrix4.translationValues(
                0,
                hoverActive && !widget.selected ? -style.px(2) : 0,
                0,
              ),
              padding: EdgeInsets.all(style.px(14)),
              decoration: BoxDecoration(
                color: widget.selected
                    ? style.selectedSurfaceColor
                    : hoverActive
                    ? Color.lerp(style.cardColor, style.softSurfaceColor, 0.35)
                    : style.cardColor,
                borderRadius: BorderRadius.circular(style.px(12)),
                border: Border.all(
                  color: borderColor,
                  width: widget.selected ? style.px(2) : 1,
                ),
                boxShadow: hoverActive
                    ? <BoxShadow>[
                        BoxShadow(
                          color: style.shadowColor.withValues(
                            alpha: style.isDark ? 0.38 : 0.14,
                          ),
                          blurRadius: style.px(12),
                          offset: Offset(0, style.px(4)),
                        ),
                      ]
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    height: style.px(88),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(style.px(8)),
                      child: AnimatedScale(
                        scale: hoverActive ? 1.025 : 1.0,
                        duration: duration,
                        curve: style.animationCurve,
                        child: ThemePreviewMiniature(scheme: widget.scheme),
                      ),
                    ),
                  ),
                  SizedBox(height: style.px(12)),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: AnimatedDefaultTextStyle(
                          duration: duration,
                          curve: style.animationCurve,
                          style: baseTitle.copyWith(
                            fontSize: style.font(14),
                            height: 1.2,
                            fontWeight: widget.selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: style.textColor,
                          ),
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      AnimatedDefaultTextStyle(
                        duration: duration,
                        curve: style.animationCurve,
                        style: baseStatus.copyWith(
                          fontSize: style.font(12.5),
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: widget.selected
                              ? (style.isDark
                                    ? Colors.white
                                    : style.accentColor)
                              : hoverActive
                              ? style.textColor
                              : style.secondaryTextColor,
                        ),
                        child: Text(widget.statusText),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
