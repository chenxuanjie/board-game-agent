import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'workspace_consumer.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../../features/library/state/library_updates_provider.dart';
import 'package:flutter/material.dart';
import '../../app/state/app_controller.dart';
import '../../core/theme/app_motion.dart';
import 'library_update_review.dart';

class LibraryCheckActions extends StatelessWidget {
  const LibraryCheckActions({super.key, required this.controller, this.style});
  final AppController controller;
  final ButtonStyle? style;
  @override
  Widget build(BuildContext context) => WorkspaceConsumer(
    container: controller.providers,
    builder: (context, ref, _) {
      final checking = ref.watch(
        libraryUpdatesProvider.select((s) => s.checking),
      );
      return OutlinedButton.icon(
        key: const ValueKey('library-check-quick'),
        style: style,
        onPressed: checking
            ? null
            : () => showLibraryUpdateReview(context, controller),
        icon: AnimatedSwitcher(
          duration: AppMotion.duration(context),
          switchInCurve: AppMotion.curve,
          switchOutCurve: AppMotion.exitCurve,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.78, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: checking
              ? const SizedBox(
                  key: ValueKey<String>('library-check-loading'),
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(
                  Icons.refresh_rounded,
                  key: ValueKey<String>('library-check-idle'),
                  size: 17,
                ),
        ),
        label: Text(
          ref
              .watch(appCopyProvider)
              .localized('检查资料更新', 'Check library updates'),
        ),
      );
    },
  );
}
