import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';

/// Inserts [emoji] at the current selection of [controller] while respecting [maxLength].
void insertEmojiAtSelection(
  TextEditingController controller,
  String emoji, {
  int maxLength = 1000,
}) {
  final value = controller.value;
  final text = value.text;
  final sel = value.selection;
  final start = sel.isValid && sel.start >= 0
      ? sel.start.clamp(0, text.length)
      : text.length;
  final end = sel.isValid && sel.end >= start
      ? sel.end.clamp(start, text.length)
      : start;
  final next = text.replaceRange(start, end, emoji);
  if (next.length > maxLength) return;
  final cursor = start + emoji.length;
  controller.value = TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: cursor),
  );
}

/// Shared Emoji keyboard themed with [AppPalette] for comments and future rooms.
class CommunityEmojiPicker extends StatelessWidget {
  const CommunityEmojiPicker({
    super.key,
    required this.onEmojiSelected,
    this.onBackspacePressed,
    this.height = 256,
  });

  final ValueChanged<String> onEmojiSelected;
  final VoidCallback? onBackspacePressed;
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 42).floor().clamp(7, 12);
        return Container(
          key: const ValueKey('community-emoji-picker'),
          height: height,
          decoration: BoxDecoration(
            color: palette.surfaceContainer,
            border: Border(
              top: BorderSide(color: palette.outline.withValues(alpha: 0.45)),
            ),
          ),
          child: EmojiPicker(
            onEmojiSelected: (_, emoji) => onEmojiSelected(emoji.emoji),
            onBackspacePressed: onBackspacePressed,
            config: Config(
              height: height,
              locale: const Locale('zh'),
              checkPlatformCompatibility: false,
              emojiTextStyle: const TextStyle(
                fontSize: 22,
                fontFamilyFallback: [
                  'Segoe UI Emoji',
                  'Apple Color Emoji',
                  'Noto Color Emoji',
                ],
              ),
              emojiViewConfig: EmojiViewConfig(
                columns: columns,
                emojiSizeMax: 26,
                verticalSpacing: 2,
                horizontalSpacing: 2,
                gridPadding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 4,
                ),
                backgroundColor: palette.surfaceContainer,
                noRecents: Text(
                  '暂无常用表情',
                  style: TextStyle(color: palette.textSecondary, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ),
              categoryViewConfig: CategoryViewConfig(
                tabBarHeight: 40,
                initCategory: Category.SMILEYS,
                recentTabBehavior: RecentTabBehavior.POPULAR,
                backgroundColor: palette.surfaceVariant,
                indicatorColor: palette.primary,
                iconColor: palette.textSecondary,
                iconColorSelected: palette.primary,
                backspaceColor: palette.primary,
                dividerColor: palette.outline.withValues(alpha: 0.3),
              ),
              bottomActionBarConfig: BottomActionBarConfig(
                enabled: true,
                showBackspaceButton: onBackspacePressed != null,
                showSearchViewButton: true,
                backgroundColor: palette.surfaceVariant,
                buttonColor: palette.surfaceContainer,
                buttonIconColor: palette.textPrimary,
              ),
              searchViewConfig: SearchViewConfig(
                backgroundColor: palette.surfaceVariant,
                buttonIconColor: palette.textSecondary,
                hintText: '搜索表情',
                inputTextStyle: TextStyle(
                  color: palette.textPrimary,
                  fontSize: 14,
                ),
                hintTextStyle: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 14,
                ),
              ),
              skinToneConfig: SkinToneConfig(
                dialogBackgroundColor: palette.surface,
                indicatorColor: palette.outline,
              ),
            ),
          ),
        );
      },
    );
  }
}
