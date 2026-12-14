part of '../settings_pane.dart';

class _LibraryConnectionsCard extends ConsumerWidget {
  const _LibraryConnectionsCard({
    required this.settingsController,
    required this.checking,
    required this.onCheckSources,
    this.onManageConnections,
  });

  final WebDavSettingsController? settingsController;
  final bool checking;
  final VoidCallback onCheckSources;
  final VoidCallback? onManageConnections;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);
    ref.watch(serviceConnectivityProvider);

    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final String cardTitle = copy.localized('资料与连接', 'Library & Connections');
    final ConnectivityState accessState = ref
        .read(serviceConnectivityProvider.notifier)
        .assetConnectivityStatus
        .state;
    final SettingsStatusTone accessTone = switch (accessState) {
      ConnectivityState.success => SettingsStatusTone.success,
      ConnectivityState.loading => SettingsStatusTone.info,
      ConnectivityState.failure => SettingsStatusTone.error,
      ConnectivityState.warning => SettingsStatusTone.warning,
      ConnectivityState.unknown => SettingsStatusTone.neutral,
    };

    void openResourceDetails() =>
        ResourceAccessSummary.showDetailsDialog(context);

    return SettingsGroupCard(
      key: ValueKey<String>('desktop-settings-card-$cardTitle'),
      children: <Widget>[
        SettingsRow(
          title: copy.localized('桌游检查', 'Game library checks'),
          subtitle: copy.localized(
            '检查公开桌游目录、封面与规则资料包是否有可用更新',
            'Check whether public game catalog, covers, and rule packs have updates',
          ),
          trailing: LibraryCheckActions(
            style: style.outlinedButtonStyle(context),
          ),
        ),
        SettingsRow(
          key: const ValueKey<String>('resource-access-summary'),
          title: copy.assetStatusTitle,
          titleBadge: SettingsStatusBadge(
            label: ResourceAccessSummary.statusLabel(ref, accessState),
            tone: accessTone,
            compact: true,
          ),
          subtitle: copy.localized(
            '检测公开资料服务连通性，可点击查看各资源源明细',
            'Check public resource service connectivity or inspect source details',
          ),
          onTap: openResourceDetails,
          trailing: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: style.px(8),
            runSpacing: style.px(8),
            children: <Widget>[
              TextButton(
                key: const ValueKey<String>(
                  'desktop-settings-resource-details',
                ),
                onPressed: openResourceDetails,
                style: style.textButtonStyle(context),
                child: Text(copy.localized('详情', 'Details')),
              ),
              OutlinedButton.icon(
                key: const ValueKey<String>('desktop-settings-test-sources'),
                onPressed: checking ? null : onCheckSources,
                icon: AnimatedSwitcher(
                  duration: style.duration(context),
                  switchInCurve: style.animationCurve,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.78,
                        end: 1.0,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: checking
                      ? SizedBox.square(
                          key: const ValueKey<String>('sources-checking'),
                          dimension: style.px(15),
                          child: CircularProgressIndicator(
                            strokeWidth: style.px(1.8),
                            color: style.accentColor,
                          ),
                        )
                      : Icon(
                          Icons.refresh_rounded,
                          key: const ValueKey<String>('sources-idle'),
                          size: style.px(17),
                        ),
                ),
                label: Text(copy.localized('检测资源访问', 'Check resource access')),
                style: style.outlinedButtonStyle(context),
              ),
            ],
          ),
        ),
        if (onManageConnections != null)
          SettingsRow(
            title: copy.localized('WebDAV 备用连接', 'WebDAV backup connection'),
            subtitle: copy.localized(
              '配置私有 WebDAV 资料库连接与凭据，作为备用访问源',
              'Configure private WebDAV repository connection and credentials as a backup source',
            ),
            trailing: OutlinedButton.icon(
              key: const ValueKey<String>('desktop-settings-webdav-config'),
              onPressed: checking ? null : onManageConnections,
              icon: Icon(Icons.link_rounded, size: style.px(17)),
              label: Text(copy.localized('管理连接', 'Manage connection')),
              style: style.outlinedButtonStyle(context),
            ),
          ),
      ],
    );
  }
}

class _AboutUpdatesCard extends ConsumerWidget {
  const _AboutUpdatesCard({
    required this.version,
    required this.onOpenAbout,
    required this.onCheckUpdates,
  });

  final Future<String> version;
  final VoidCallback onOpenAbout;
  final VoidCallback onCheckUpdates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);

    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final String cardTitle = kIsWeb
        ? copy.localized('关于', 'About')
        : copy.localized('关于与更新', 'About & Updates');
    return SettingsGroupCard(
      key: ValueKey<String>('desktop-settings-card-$cardTitle'),
      children: <Widget>[
        SettingsIdentityRow(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(style.px(13)),
            child: Image.asset(
              'assets/desktop/home/logo.png',
              width: style.px(48),
              height: style.px(48),
              fit: BoxFit.contain,
            ),
          ),
          title: copy.appTitle,
          subtitle: copy.localized(
            '桌游资料库与统一 AI 规则助手',
            'Board game library and unified AI rules helper',
          ),
          trailing: Container(
            padding: EdgeInsets.symmetric(
              horizontal: style.px(12),
              vertical: style.px(6),
            ),
            decoration: BoxDecoration(
              color: style.softSurfaceColor,
              borderRadius: BorderRadius.circular(style.px(8)),
              border: Border.all(color: style.borderColor),
            ),
            child: FutureBuilder<String>(
              future: version,
              builder: (context, snapshot) => Text(
                snapshot.data ?? copy.localized('读取中…', 'Loading…'),
                key: const ValueKey<String>('desktop-settings-app-version'),
                style: TextStyle(
                  fontSize: style.font(13),
                  fontWeight: FontWeight.w600,
                  color: style.textColor,
                ),
              ),
            ),
          ),
        ),
        SettingsRow(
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
            spacing: style.px(10),
            runSpacing: style.px(8),
            children: <Widget>[
              if (!kIsWeb)
                OutlinedButton.icon(
                  key: const ValueKey<String>('desktop-settings-check-updates'),
                  onPressed: onCheckUpdates,
                  icon: Icon(
                    Icons.system_update_alt_rounded,
                    size: style.px(17),
                  ),
                  label: Text(
                    copy.localized('检查 Windows 更新', 'Check Windows updates'),
                  ),
                  style: style.outlinedButtonStyle(context),
                ),
              FilledButton.icon(
                key: const ValueKey<String>('desktop-settings-open-about'),
                onPressed: onOpenAbout,
                icon: Icon(Icons.open_in_new_rounded, size: style.px(17)),
                label: Text(copy.localized('关于应用', 'About app')),
                style: style.primaryButtonStyle(context),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
