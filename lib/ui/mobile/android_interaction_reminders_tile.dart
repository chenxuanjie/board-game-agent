import '../../features/community/services/android_interactions.dart';
import '../../features/community/state/game_comments_provider.dart';
import 'package:app_core/settings_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AndroidInteractionRemindersTile extends ConsumerStatefulWidget {
  const AndroidInteractionRemindersTile({super.key, required this.isChinese});
  final bool isChinese;

  @override
  ConsumerState<AndroidInteractionRemindersTile> createState() =>
      _AndroidInteractionRemindersTileState();
}

class _AndroidInteractionRemindersTileState
    extends ConsumerState<AndroidInteractionRemindersTile> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(commentsControllerProvider);
    if (account == null || account.readOnly) return const SizedBox.shrink();
    return FutureBuilder<bool>(
      key: ValueKey(account.scope),
      future: AndroidInteractions.enabled(account),
      builder: (context, snapshot) => SettingsCompactSwitchRow(
        key: const ValueKey('android-interaction-reminders'),
        value: snapshot.data ?? false,
        title: widget.isChinese ? '回复与 @ 提醒' : 'Replies and mentions',
        onChanged: !snapshot.hasData || _busy
            ? null
            : (value) async {
                setState(() => _busy = true);
                try {
                  await AndroidInteractions.setEnabled(account, value);
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          widget.isChinese
                              ? '无法设置互动提醒，请检查登录状态和系统通知权限'
                              : 'Check your sign-in and notification permissions.',
                        ),
                      ),
                    );
                  }
                } finally {
                  if (mounted) setState(() => _busy = false);
                }
              },
      ),
    );
  }
}
