import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/connectivity_status.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../features/library/models/asset_source_config.dart';
import '../../features/library/state/service_connectivity_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import 'app_modals.dart';
import 'resource_source_list.dart';

/// Public catalog availability with application-service details on demand.
class ResourceAccessSummary extends ConsumerWidget {
  const ResourceAccessSummary({
    super.key,
    this.onEdit,
    this.onReorder,
    this.onRefresh,
    this.refreshing = false,
    this.refreshEnabled = true,
  });

  final ValueChanged<AssetSourceConfig>? onEdit;
  final void Function(int, int)? onReorder;
  final VoidCallback? onRefresh;
  final bool refreshing;
  final bool refreshEnabled;

  static String statusLabel(WidgetRef ref, ConnectivityState state) => ref
      .read(appSettingsProvider.notifier)
      .copy
      .localized(
        switch (state) {
          ConnectivityState.success => '资源可用',
          ConnectivityState.loading => '正在检测',
          ConnectivityState.failure => '暂不可用',
          _ => '尚未检测',
        },
        switch (state) {
          ConnectivityState.success => 'Available',
          ConnectivityState.loading => 'Checking',
          ConnectivityState.failure => 'Unavailable',
          _ => 'Not checked',
        },
      );

  static void showDetailsDialog(
    BuildContext context, {
    ValueChanged<AssetSourceConfig>? onEdit,
    void Function(int, int)? onReorder,
  }) {
    showAppDialog<void>(
      context: context,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          ref.watch(serviceConnectivityProvider);
          final checking = ref
              .read(serviceConnectivityProvider.notifier)
              .assetSourceStatuses
              .values
              .any((s) => s.isLoading);
          return AlertDialog(
            title: Text(
              ref
                  .read(appSettingsProvider.notifier)
                  .copy
                  .localized('应用服务', 'Application service'),
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildAvailability(context, ref),
                    const SizedBox(height: 12),
                    Text(
                      ref
                          .read(appSettingsProvider.notifier)
                          .copy
                          .localized(
                            '公开资料由当前应用服务提供',
                            'Public resources are provided by the current application service',
                          ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    ResourceSourceList(
                      sources: ref
                          .read(serviceConnectivityProvider.notifier)
                          .assetSourceConfigs,
                      statuses: ref
                          .read(serviceConnectivityProvider.notifier)
                          .assetSourceStatuses,
                      copy: ref.read(appSettingsProvider.notifier).copy,
                      checking: checking,
                      showDetails: true,
                      // Close before editing so navigation is not hidden by the modal.
                      onEdit: onEdit == null
                          ? null
                          : (source) {
                              Navigator.of(context).pop();
                              onEdit(source);
                            },
                      onReorder: onReorder,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  ref.read(appSettingsProvider.notifier).copy.dialogClose,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static Widget _buildAvailability(BuildContext context, WidgetRef ref) {
    final state = ref
        .read(serviceConnectivityProvider.notifier)
        .assetConnectivityStatus
        .state;
    final palette = AppPalette.of(context);
    final color = switch (state) {
      ConnectivityState.success => palette.success,
      ConnectivityState.failure => palette.error,
      _ => palette.textSecondary,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          state == ConnectivityState.success
              ? Icons.check_circle_outline_rounded
              : Icons.circle_outlined,
          size: 16,
          color: color,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            statusLabel(ref, state),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }

  Widget _availability(BuildContext context, WidgetRef ref) =>
      _buildAvailability(context, ref);

  void _details(BuildContext context, WidgetRef ref) =>
      showDetailsDialog(context, onEdit: onEdit, onReorder: onReorder);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);
    ref.watch(serviceConnectivityProvider);
    final checking =
        refreshing ||
        ref
            .read(serviceConnectivityProvider.notifier)
            .assetConnectivityStatus
            .isLoading ||
        ref
            .read(serviceConnectivityProvider.notifier)
            .assetSourceStatuses
            .values
            .any((status) => status.isLoading);
    return ListTile(
      key: const ValueKey('resource-access-summary'),
      contentPadding: EdgeInsets.zero,
      title: Text(ref.read(appSettingsProvider.notifier).copy.assetStatusTitle),
      subtitle: _availability(context, ref),
      trailing: onRefresh == null
          ? const Icon(Icons.info_outline_rounded)
          : _ResourceRefreshButton(
              checking: checking,
              tooltip: ref
                  .read(appSettingsProvider.notifier)
                  .copy
                  .localized(
                    checking ? '正在刷新资源访问' : '刷新资源访问',
                    checking
                        ? 'Refreshing resource access'
                        : 'Refresh resource access',
                  ),
              onPressed: refreshEnabled && !checking ? onRefresh : null,
            ),
      onTap: () => _details(context, ref),
    );
  }
}

class _ResourceRefreshButton extends StatefulWidget {
  const _ResourceRefreshButton({
    required this.checking,
    required this.tooltip,
    this.onPressed,
  });
  final bool checking;
  final String tooltip;
  final VoidCallback? onPressed;
  @override
  State<_ResourceRefreshButton> createState() => _ResourceRefreshButtonState();
}

class _ResourceRefreshButtonState extends State<_ResourceRefreshButton>
    with SingleTickerProviderStateMixin {
  late final _rotation = AnimationController(
    vsync: this,
    duration: AppMotion.refreshCycle,
  );
  void _updateRotation() {
    if (widget.checking && !AppMotion.reduced(context)) {
      if (!_rotation.isAnimating) _rotation.repeat();
    } else {
      _rotation.stop();
      _rotation.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateRotation();
  }

  @override
  void didUpdateWidget(_ResourceRefreshButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateRotation();
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('resource-access-refresh'),
    tooltip: widget.tooltip,
    onPressed: widget.onPressed,
    icon: RotationTransition(
      key: const ValueKey('resource-access-refresh-rotation'),
      turns: _rotation,
      child: const Icon(Icons.refresh_rounded),
    ),
  );
}
