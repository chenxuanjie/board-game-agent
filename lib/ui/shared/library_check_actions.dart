import 'package:flutter/material.dart';
import '../../app/state/app_controller.dart';
import '../../core/theme/app_motion.dart';
import 'library_update_review.dart';

class LibraryCheckActions extends StatelessWidget {
  const LibraryCheckActions({super.key, required this.controller, this.style});
  final AppController controller;
  final ButtonStyle? style;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => OutlinedButton.icon(
      key: const ValueKey('library-check-quick'),
      style: style,
      onPressed: controller.checkingLibraryUpdate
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
        child: controller.checkingLibraryUpdate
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
      label: Text(controller.copy.localized('检查资料更新', 'Check library updates')),
    ),
  );
}
