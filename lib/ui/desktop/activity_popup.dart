part of 'business_panes.dart';

class DesktopActivityPopup extends ConsumerWidget {
  const DesktopActivityPopup({
    super.key,
    required this.maxHeight,
    required this.onClose,
    required this.onActivityTap,
    required this.onGame,
  });
  final double maxHeight;
  final VoidCallback onClose;
  final ValueChanged<AppActivity> onActivityTap;
  final OpenPublication onGame;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Material(
    key: const ValueKey('desktop-activity-popup'),
    color: AppPalette.of(context).surface,
    elevation: 12,
    borderRadius: BorderRadius.circular(14),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '系统动态',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: ref.watch(appCopyProvider).dialogClose,
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Flexible(
              child: SystemPanel(
                onActivity: onActivityTap,
                onGame: (g, b) {
                  onClose();
                  onGame(g, b);
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
