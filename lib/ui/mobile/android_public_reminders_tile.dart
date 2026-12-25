import '../../features/community/services/android_interactions.dart';
import '../../features/community/state/game_comments_provider.dart';
import 'package:app_core/settings_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/android_public_reminders.dart';
import '../../features/identity/models/service_configuration.dart';
import '../../features/identity/state/account_runtime.dart';

/// Optional system-scheduled public reminders; available to guests as well.
class AndroidPublicRemindersTile extends ConsumerStatefulWidget {
  const AndroidPublicRemindersTile({
    super.key,
    required this.checkUpdates,
    this.isChinese = true,
    this.compact = false,
  });
  final bool checkUpdates;
  final bool isChinese;
  final bool compact;
  @override
  ConsumerState<AndroidPublicRemindersTile> createState() =>
      _AndroidPublicRemindersTileState();
}

class _AndroidPublicRemindersTileState
    extends ConsumerState<AndroidPublicRemindersTile>
    with WidgetsBindingObserver {
  bool _enabled = false, _allowed = false, _busy = true, _changing = false;
  int _generation = 0;
  final _cancellation = ReminderCancellation();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    _cancellation.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    if (_changing) return;
    final generation = _generation;
    try {
      final value = await AndroidPublicReminders.state(
        cancellation: _cancellation,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _enabled = value.enabled;
        _allowed = value.allowed;
        _busy = false;
      });
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _change(bool enabled) async {
    if (_busy) return;
    final origin =
        ref
            .read(accountStatusProvider)
            ?.actions
            .connection
            .configuration
            ?.origin ??
        Uri.parse(ServiceConfiguration.defaultUpdateOrigin);
    ++_generation;
    setState(() {
      _busy = true;
      _changing = true;
    });
    try {
      await AndroidPublicReminders.configure(
        origin,
        widget.checkUpdates,
        cancellation: _cancellation,
      );
      await AndroidPublicReminders.setEnabled(
        enabled,
        cancellation: _cancellation,
      );
      if (enabled && mounted) {
        await AndroidInteractions.bind(
          ref.read(commentsControllerProvider),
        ).catchError((Object _) {});
      }
      final value = await AndroidPublicReminders.state(
        cancellation: _cancellation,
      );
      if (!mounted) return;
      setState(() {
        _enabled = value.enabled;
        _allowed = value.allowed;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.isChinese
                  ? '无法启用后台提醒，请检查系统通知权限和服务地址'
                  : 'Could not enable reminders. Check notification permission and the service address.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _changing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStatusProvider);

    final bool permissionDenied = _enabled && !_allowed;
    final Widget? subtitleWidget = widget.compact
        ? (permissionDenied
              ? Text(
                  widget.isChinese
                      ? '系统通知已关闭，请在系统设置中允许通知'
                      : 'Enable notifications in system settings',
                )
              : null)
        : Text(
            permissionDenied
                ? (widget.isChinese
                      ? '系统通知已关闭，请在系统设置中允许通知'
                      : 'Enable notifications in system settings')
                : (widget.isChinese
                      ? '后台保持连接并显示常驻通知，系统限制可能中断'
                      : 'Keeps a connection and ongoing notification; system limits may interrupt it'),
          );
    final Widget tile = SwitchListTile.adaptive(
      key: const ValueKey('android-public-reminders'),
      contentPadding: widget.compact
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 2)
          : EdgeInsets.zero,
      value: _enabled,
      onChanged: _busy ? null : _change,
      secondary: widget.compact
          ? null
          : const Icon(Icons.notifications_active_outlined),
      title: Text(
        widget.isChinese ? 'NAS 实时更新提醒' : 'NAS live update reminders',
        style: widget.compact
            ? const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)
            : null,
      ),
      subtitle: subtitleWidget,
    );
    final account = ref.watch(commentsControllerProvider);
    Widget withInteractions(Widget child) {
      if (!_enabled || account == null || account.readOnly) return child;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          child,
          FutureBuilder<bool>(
            key: ValueKey(account.scope),
            future: AndroidInteractions.enabled(account),
            builder: (context, snapshot) => SwitchListTile.adaptive(
              key: const ValueKey('android-interaction-reminders'),
              value: snapshot.data ?? false,
              title: Text(
                widget.isChinese ? '回复与 @ 提醒' : 'Replies and mentions',
              ),
              subtitle: Text(
                widget.isChinese
                    ? '后台合并显示未读互动。应用进程被关闭后需重新打开。'
                    : 'Groups unread interactions. Reopen the app after the process stops.',
              ),
              onChanged: !snapshot.hasData || _busy
                  ? null
                  : (value) async {
                      setState(() => _busy = true);
                      try {
                        await AndroidInteractions.setEnabled(account, value);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('无法设置互动提醒，请检查登录状态和后台版本'),
                            ),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
            ),
          ),
        ],
      );
    }

    if (!widget.compact) return withInteractions(tile);
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return Theme(
      data: Theme.of(context).copyWith(
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.disabled)) {
              return style.isDark
                  ? Colors.white.withValues(alpha: 0.45)
                  : Colors.white.withValues(alpha: 0.9);
            }
            return Colors.white;
          }),
          trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
            final bool selected = states.contains(WidgetState.selected);
            if (states.contains(WidgetState.disabled)) {
              return style.switchInactiveTrackColor.withValues(alpha: 0.55);
            }
            return selected
                ? style.accentColor
                : style.switchInactiveTrackColor;
          }),
          trackOutlineColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.selected)) {
              return Colors.transparent;
            }
            return style.borderColor;
          }),
          trackOutlineWidth: const WidgetStatePropertyAll<double>(1),
        ),
      ),
      child: withInteractions(tile),
    );
  }
}
