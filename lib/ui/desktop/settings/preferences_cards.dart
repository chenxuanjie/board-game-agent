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
    return _SettingsGroupSurface(
      cardKey: ValueKey<String>(
        'desktop-settings-card-${copy.localized('通用', 'General')}',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _SettingsActionRow(
            title: copy.localized('界面语言', 'Interface language'),
            subtitle: copy.localized(
              '切换应用界面显示与提示语言',
              'Switch interface display and prompt language',
            ),
            trailing: SizedBox(
              width: _px(context, 196),
              height: _px(context, 42),
              child: Theme(
                data: _dropdownTheme(context),
                child: DropdownButtonFormField<AppLanguage>(
                  key: const ValueKey<String>('desktop-settings-language'),
                  initialValue: controller.language,
                  isExpanded: true,
                  borderRadius: BorderRadius.circular(_px(context, 12)),
                  dropdownColor: desktopColors(context).card,
                  decoration: _fieldDecoration(context),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: _font(context, 13),
                    color: desktopColors(context).text,
                  ),
                  items: AppLanguage.values
                      .map(
                        (AppLanguage language) => DropdownMenuItem<AppLanguage>(
                          value: language,
                          child: _dropdownOption(
                            context,
                            language.label,
                            selected: language == controller.language,
                          ),
                        ),
                      )
                      .toList(growable: false),
                  selectedItemBuilder: (context) => <Widget>[
                    for (final language in AppLanguage.values)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(language.label),
                      ),
                  ],
                  onChanged: saving
                      ? null
                      : (value) {
                          if (value != null) onLanguage(value);
                        },
                ),
              ),
            ),
          ),
          if (!kIsWeb) ...<Widget>[
            const _SettingsGroupDivider(),
            _SettingSwitchRow(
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
          ],
          const _SettingsGroupDivider(),
          _SettingSwitchRow(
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
      ),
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
    return _SettingsGroupSurface(
      cardKey: ValueKey<String>(
        'desktop-settings-card-${copy.localized('外观与主题', 'Appearance & Theme')}',
      ),
      child: Padding(
        padding: EdgeInsets.all(_px(context, 24)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              copy.localized('外观与主题', 'Appearance & Theme'),
              style: TextStyle(
                fontSize: _font(context, 16),
                height: 1.25,
                fontWeight: FontWeight.w700,
                color: desktopColors(context).text,
              ),
            ),
            SizedBox(height: _px(context, 4)),
            Text(
              copy.colorSchemeHint,
              style: TextStyle(
                fontSize: _font(context, 13),
                height: 1.35,
                color: desktopColors(context).secondaryText,
              ),
            ),
            SizedBox(height: _px(context, 18)),
            Row(
              children: <Widget>[
                for (
                  int index = 0;
                  index < schemes.length;
                  index++
                ) ...<Widget>[
                  if (index > 0) SizedBox(width: _px(context, 16)),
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
        ),
      ),
    );
  }
}

class _ThemePreview extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = DesktopMetricsScope.of(context);
    final AppPalette palette = PaletteRegistry.of(scheme);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        enabled: enabled,
        label: label,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(metrics.radius(12)),
            child: AnimatedContainer(
              key: ValueKey<String>('desktop-settings-theme-${scheme.code}'),
              duration: AppMotion.duration(context),
              padding: EdgeInsets.all(metrics.px(14)),
              decoration: BoxDecoration(
                color: selected
                    ? desktopTone(
                        context,
                        const Color(0xFFFFF4ED),
                        DesktopToneRole.selected,
                      )
                    : desktopColors(context).card,
                borderRadius: BorderRadius.circular(metrics.radius(12)),
                border: Border.all(
                  color: selected
                      ? desktopColors(context).orange
                      : desktopTone(
                          context,
                          const Color(0x1FA76D48),
                          DesktopToneRole.line,
                        ),
                  width: selected ? metrics.px(2) : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    height: metrics.px(84),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(metrics.radius(8)),
                      child: _ThemeMiniature(palette: palette),
                    ),
                  ),
                  SizedBox(height: metrics.px(12)),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: metrics.font(14),
                            height: 1.2,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: desktopColors(context).text,
                          ),
                        ),
                      ),
                      Text(
                        statusText,
                        style: TextStyle(
                          fontSize: metrics.font(12.5),
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: selected
                              ? (isDark
                                    ? Colors.white
                                    : desktopColors(context).orange)
                              : desktopColors(context).secondaryText,
                        ),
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

class _ThemeMiniature extends StatelessWidget {
  const _ThemeMiniature({required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context) =>
      palette.scheme == ColorSchemeOption.spatialCinema
      ? Container(
          color: const Color(0xFF93836D),
          padding: const EdgeInsets.all(5),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: palette.surfaceContainer.withValues(alpha: .85),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: Colors.white.withValues(alpha: .22)),
            ),
            child: Row(
              children: [
                Container(width: 9, color: palette.surface),
                const SizedBox(width: 3),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        flex: 2,
                        child: Row(
                          children: [
                            Expanded(
                              flex: 5,
                              child: ColoredBox(color: palette.secondary),
                            ),
                            const SizedBox(width: 2),
                            Expanded(
                              flex: 2,
                              child: ColoredBox(color: palette.surfaceVariant),
                            ),
                            const SizedBox(width: 2),
                            Expanded(
                              flex: 2,
                              child: ColoredBox(color: palette.surfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Expanded(
                        child: Row(
                          children: [
                            for (var i = 0; i < 4; i++)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 2),
                                  child: ColoredBox(
                                    color: palette.primaryContainer,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        )
      : ColoredBox(
          color: palette.pageBackground,
          child: Padding(
            padding: EdgeInsets.all(5),
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 12,
                      height: 5,
                      decoration: BoxDecoration(
                        color: palette.primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Spacer(),
                    Container(
                      width: 7,
                      height: 4,
                      color: palette.textSecondary,
                    ),
                  ],
                ),
                SizedBox(height: 4),
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 16,
                        decoration: BoxDecoration(
                          color: palette.surfaceContainer,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          children: <Widget>[
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: palette.surface,
                                  borderRadius: BorderRadius.circular(2),
                                  border: Border.all(color: palette.outline),
                                ),
                              ),
                            ),
                            SizedBox(height: 3),
                            Expanded(
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: ColoredBox(
                                      color: palette.primaryContainer,
                                    ),
                                  ),
                                  SizedBox(width: 3),
                                  Expanded(
                                    child: ColoredBox(
                                      color: palette.secondaryContainer,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
}
