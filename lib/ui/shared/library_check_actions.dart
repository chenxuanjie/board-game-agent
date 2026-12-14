import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_motion.dart';
import '../../features/library/state/library_updates_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import 'library_update_review.dart';

class LibraryCheckActions extends ConsumerWidget {
  const LibraryCheckActions({super.key, this.style});

  final ButtonStyle? style;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Consumer(
    builder: (context, ref, _) {
      final checking = ref.watch(
        libraryUpdatesProvider.select((s) => s.checking),
      );
      return OutlinedButton.icon(
        key: const ValueKey('library-check-quick'),
        style: style,
        onPressed: checking ? null : () => showLibraryUpdateReview(context),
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
