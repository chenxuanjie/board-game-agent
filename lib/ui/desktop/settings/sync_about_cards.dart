part of '../settings_pane.dart';

class _LibraryConnectionsCard extends StatelessWidget {
  const _LibraryConnectionsCard({
    required this.controller,
    required this.settingsController,
    required this.checking,
    required this.onCheckSources,
    this.onManageConnections,
    this.transferMenu,
  });

  final AppController controller;
  final WebDavSettingsController? settingsController;
  final bool checking;
  final VoidCallback onCheckSources;
  final VoidCallback? onManageConnections;
  final Widget? transferMenu;

  @override
  Widget build(BuildContext context) {
    final AppCopy copy = controller.copy;
    final String cardTitle = copy.localized('资料与连接', 'Library & Connections');
    return _SettingsGroupSurface(
      cardKey: ValueKey<String>('desktop-settings-card-$cardTitle'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _SettingsUtilityBar(
            summary: copy.localized(
              '检查本地桌游目录与规则书资料更新，并管理服务器与 WebDAV 资料源',
              'Check game catalog updates and manage resource server & WebDAV connections',
            ),
            trailing: transferMenu,
          ),
          const _SettingsGroupDivider(),
          _SettingsActionRow(
            title: copy.localized('桌游检查', 'Game library checks'),
            subtitle: copy.localized(
              '检查公开桌游目录、封面与规则资料包是否有可用更新',
              'Check whether public game catalog, covers, and rule packs have updates',
            ),
            trailing: LibraryCheckActions(
              controller: controller,
              style: _settingsButtonStyle(context),
            ),
          ),
          const _SettingsGroupDivider(),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: _px(context, 24),
              vertical: _px(context, 14),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final Widget checkButton = OutlinedButton.icon(
                  key: const ValueKey<String>('desktop-settings-test-sources'),
                  onPressed: checking ? null : onCheckSources,
                  icon: checking
                      ? SizedBox.square(
                          dimension: _px(context, 15),
                          child: CircularProgressIndicator(
                            strokeWidth: _px(context, 1.8),
                            color: desktopColors(context).orange,
                          ),
                        )
                      : Icon(Icons.refresh_rounded, size: _px(context, 17)),
                  label: Text(
                    copy.localized('检测资源访问', 'Check resource access'),
                  ),
                  style: _settingsButtonStyle(context),
                );
                if (constraints.maxWidth < 460) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      ResourceAccessSummary(controller: controller),
                      SizedBox(height: _px(context, 12)),
                      checkButton,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: ResourceAccessSummary(controller: controller),
                    ),
                    SizedBox(width: _px(context, 20)),
                    checkButton,
                  ],
                );
              },
            ),
          ),
          if (onManageConnections != null) ...<Widget>[
            const _SettingsGroupDivider(),
            _SettingsActionRow(
              title: copy.localized('WebDAV 备用连接', 'WebDAV backup connection'),
              subtitle: copy.localized(
                '配置私有 WebDAV 资料库连接与凭据，作为备用访问源',
                'Configure private WebDAV repository connection and credentials as a backup source',
              ),
              trailing: OutlinedButton.icon(
                key: const ValueKey<String>('desktop-settings-webdav-config'),
                onPressed: checking ? null : onManageConnections,
                icon: Icon(
                  Icons.account_circle_outlined,
                  size: _px(context, 17),
                ),
                label: Text(copy.localized('管理连接', 'Manage connection')),
                style: _settingsButtonStyle(context),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AboutUpdatesCard extends StatelessWidget {
  const _AboutUpdatesCard({
    required this.controller,
    required this.version,
    required this.onOpenAbout,
    required this.onCheckUpdates,
  });

  final AppController controller;
  final Future<String> version;
  final VoidCallback onOpenAbout;
  final VoidCallback onCheckUpdates;

  @override
  Widget build(BuildContext context) {
    final AppCopy copy = controller.copy;
    final String cardTitle = kIsWeb
        ? copy.localized('关于', 'About')
        : copy.localized('关于与更新', 'About & Updates');
    return _SettingsGroupSurface(
      cardKey: ValueKey<String>('desktop-settings-card-$cardTitle'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _SettingsActionRow(
            title: copy.localized('当前版本', 'Current version'),
            subtitle: copy.localized(
              '${copy.appTitle}桌面端运行版本',
              '${copy.appTitle} desktop build version',
            ),
            trailing: Container(
              padding: EdgeInsets.symmetric(
                horizontal: _px(context, 12),
                vertical: _px(context, 6),
              ),
              decoration: BoxDecoration(
                color: desktopColors(context).soft,
                borderRadius: BorderRadius.circular(_px(context, 8)),
                border: Border.all(
                  color: desktopTone(
                    context,
                    const Color(0x1FA76D48),
                    DesktopToneRole.line,
                  ),
                ),
              ),
              child: FutureBuilder<String>(
                future: version,
                builder: (context, snapshot) => Text(
                  snapshot.data ?? copy.localized('读取中…', 'Loading…'),
                  key: const ValueKey<String>('desktop-settings-app-version'),
                  style: TextStyle(
                    fontSize: _font(context, 13),
                    fontWeight: FontWeight.w600,
                    color: desktopColors(context).text,
                  ),
                ),
              ),
            ),
          ),
          const _SettingsGroupDivider(),
          _SettingsActionRow(
            title: kIsWeb
                ? copy.localized('应用信息', 'Application info')
                : copy.localized('软件更新与关于', 'Updates & about'),
            subtitle: kIsWeb
                ? copy.localized(
                    '查看应用详情与许可信息',
                    'View application details and license info',
                  )
                : copy.localized(
                    '检查 Windows 安装包更新，或查看应用说明与版本历史',
                    'Check for Windows installer updates or view application details',
                  ),
            trailing: Wrap(
              spacing: _px(context, 10),
              runSpacing: _px(context, 8),
              children: <Widget>[
                if (!kIsWeb)
                  OutlinedButton.icon(
                    key: const ValueKey<String>(
                      'desktop-settings-check-updates',
                    ),
                    onPressed: onCheckUpdates,
                    icon: Icon(
                      Icons.system_update_alt_rounded,
                      size: _px(context, 17),
                    ),
                    label: Text(
                      copy.localized('检查 Windows 更新', 'Check Windows updates'),
                    ),
                    style: _settingsButtonStyle(context),
                  ),
                FilledButton.icon(
                  key: const ValueKey<String>('desktop-settings-open-about'),
                  onPressed: onOpenAbout,
                  icon: Icon(Icons.open_in_new_rounded, size: _px(context, 17)),
                  label: Text(copy.localized('关于应用', 'About app')),
                  style: _settingsPrimaryButtonStyle(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
