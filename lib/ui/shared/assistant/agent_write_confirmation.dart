import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/app_language.dart';
import '../../../core/theme/app_motion.dart';
import '../../../features/assistant/services/app_write_tools.dart';
import '../app_modals.dart';

class AgentWriteConfirmation {
  NavigatorState? Function()? resolveNavigator;

  Future<bool?> show(
    AppWriteIntent intent,
    AppLanguage language,
    Future<void> abort,
  ) async {
    final navigator = resolveNavigator?.call();
    if (navigator == null || !navigator.mounted) return null;
    final context = navigator.context;
    final zh = language == AppLanguage.zhHans;
    final kind = intent.kind;
    final title = intent.game.title;
    final action = zh ? kind.zh : kind.en;
    final description = kind.isVote
        ? zh
              ? '在「国庆聚会 · 桌游清单」中对《$title》执行「$action」。'
              : 'Apply “$action” to $title on the National Day games ballot.'
        : kind == AppWriteKind.comment
        ? zh
              ? '以下评论将以你的账号公开发布在《$title》的评论区。'
              : 'The following comment will be published publicly under your account on $title.'
        : kind == AppWriteKind.deleteComment
        ? zh
              ? '删除下方你在《$title》发表的评论。'
              : 'Delete the comment you posted on $title.'
        : kind == AppWriteKind.addFavorite
        ? zh
              ? '将《$title》加入你的收藏。'
              : 'Add $title to your favorites.'
        : zh
        ? '将《$title》从你的收藏中移除。'
        : 'Remove $title from your favorites.';

    final route = DialogRoute<bool>(
      context: context,
      settings: const RouteSettings(name: 'agent_write_confirmation'),
      animationStyle: AppMotion.menuStyle(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(zh ? '确认$action' : 'Confirm: $action'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(description),
            if (intent.comment case final body?) ...[
              const SizedBox(height: 12),
              SelectableText(body),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(zh ? '确认$action' : 'Confirm'),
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
