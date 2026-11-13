import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/app_language.dart';
import '../../../core/theme/app_motion.dart';
import '../app_modals.dart';

class AgentWriteConfirmation {
  NavigatorState? Function()? resolveNavigator;

  Future<bool?> showDeleteComment({
    required String gameTitle,
    required String comment,
    required AppLanguage language,
    required Future<void> abort,
  }) async {
    final navigator = resolveNavigator?.call();
    if (navigator == null || !navigator.mounted) return null;
    final context = navigator.context;
    final zh = language == AppLanguage.zhHans;
    final action = zh ? '确认删除评论' : 'Confirm comment deletion';
    final description = zh
        ? '删除下方你在《$gameTitle》发表的评论。'
        : 'Delete the comment you posted on $gameTitle.';

    final route = DialogRoute<bool>(
      context: context,
      settings: const RouteSettings(name: 'agent_write_confirmation'),
      animationStyle: AppMotion.menuStyle(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(action),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(description),
            const SizedBox(height: 12),
            SelectableText(comment),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(zh ? '确认删除' : 'Delete'),
          ),
        ],
      ),
    );
    var aborted = false;
    unawaited(
      abort.then((_) {
        aborted = true;
        if (navigator.mounted && route.isActive) {
          navigator.removeRoute(route, false);
        }
      }),
    );
    final choice = await presentAppModal(
      context: context,
      kind: 'agent_write_confirmation',
      route: route,
    );
    if (aborted) return false;
    // A popped route without a result means the user dismissed it. A route
    // that never entered the navigator was suppressed by the modal guard.
    return choice ?? (route.navigator == null ? null : false);
  }
}
