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

  Future<void> _openWindowsTv(BuildContext context) async {
    final navigator = Navigator.of(context);
    bool restoreWindow = false;
    try {
      if (!await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(true);
        restoreWindow = true;
      }
      if (!context.mounted) return;
      await navigator.push<void>(
        MaterialPageRoute(
          builder: (route) => TvWorkspace(
            controller: controller,
            localReceiver: true,
            onExitFullscreen: () => Navigator.of(route).pop(),
          ),
        ),
      );
    } finally {
      if (restoreWindow) await windowManager.setFullScreen(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppCopy copy = controller.copy;
    return _SettingsCard(
      icon: Icons.tune_rounded,
      title: copy.localized('通用', 'General'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const WebTvFullscreenSetting(),
          if (AccountScope.maybeOf(context) case final account?)
            ListTile(
              leading: const Icon(Icons.cast),
              title: Text(copy.localized('连接电视', 'Connect a TV')),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => ConnectTvScreen(account: account),
                ),
              ),
            ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
            ListTile(
              leading: const Icon(Icons.tv_rounded),
              title: Text(copy.localized('打开电视模式', 'Open TV mode')),
              onTap: () => _openWindowsTv(context),
            ),
          _FieldLabel(label: copy.localized('语言', 'Language')),
          SizedBox(height: _px(context, 5)),
          SizedBox(
            height: _px(context, 42),
            child: Theme(
              data: _dropdownTheme(context),
              child: DropdownButtonFormField<AppLanguage>(
                key: ValueKey<String>('desktop-settings-language'),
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
          SizedBox(height: _px(context, 7)),
          if (!kIsWeb) ...[
            _SettingSwitchRow(
              key: ValueKey<String>('desktop-settings-startup-update-check'),
              title: copy.localized('启动时检查更新', 'Check for updates on startup'),
              subtitle: copy.localized(
                '当前更新源仅支持 Android APK',
                'The current update source supports Android APK only',
              ),
              value: controller.checkForUpdates,
              onChanged: saving ? null : onStartupUpdates,
            ),
            SizedBox(height: _px(context, 4)),
          ],
          _SettingSwitchRow(
            key: ValueKey<String>('desktop-settings-voice-reply'),
            title: copy.localized('语音朗读', 'Voice output'),
            subtitle: controller.voiceReplyAvailable
                ? ''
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
    return _SettingsCard(
      icon: Icons.palette_outlined,
      title: copy.localized('外观与主题', 'Appearance & Theme'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              for (int index = 0; index < schemes.length; index++) ...<Widget>[
                if (index > 0) SizedBox(width: _px(context, 7)),
                Expanded(
                  child: _ThemePreview(
                    scheme: schemes[index],
                    selected: controller.colorScheme == schemes[index],
                    enabled: !saving,
                    label: controller.copy.colorSchemeName(schemes[index]),
                    onTap: () => onSelectTheme(schemes[index]),
                  ),
                ),
              ],
            ],
          ),
        ],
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
    required this.onTap,
  });

  final ColorSchemeOption scheme;
  final bool selected;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DesktopMetrics metrics = DesktopMetricsScope.of(context);
    final AppPalette palette = PaletteRegistry.of(scheme);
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
            borderRadius: BorderRadius.circular(metrics.radius(9)),
            child: AnimatedContainer(
              key: ValueKey<String>('desktop-settings-theme-${scheme.code}'),
              duration: AppMotion.duration(context),
              padding: EdgeInsets.all(metrics.px(5)),
              decoration: BoxDecoration(
                color: selected
                    ? desktopTone(
                        context,
                        Color(0xFFFFF2E9),
                        DesktopToneRole.selected,
                      )
                    : desktopColors(context).card,
                borderRadius: BorderRadius.circular(metrics.radius(9)),
                border: Border.all(
                  color: selected
                      ? desktopColors(context).orange
                      : desktopTone(
                          context,
                          Color(0x1AA76D48),
                          DesktopToneRole.line,
                        ),
                  width: selected ? metrics.px(1.5) : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    height: metrics.px(45),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(metrics.radius(5)),
                      child: _ThemeMiniature(palette: palette),
                    ),
                  ),
                  SizedBox(height: metrics.px(4)),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: metrics.font(11),
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: desktopColors(context).text,
                    ),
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
