import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import 'community_emoji_catalog.dart';
import 'community_emoji_font.dart';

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

/// Curated lightweight Emoji keyboard themed with [AppPalette].
///
/// Uses the same-origin Web COLRv1 subset font (`BoardEmoji.ttf`) via
/// [CommunityEmojiFontLoader]: while Web font bytes are still loading, displays
/// a soft shimmer circle-matrix skeleton and fades smoothly into the real emoji
/// grid upon readiness — completely eliminating CanvasKit tofu `☒` boxes.
class CommunityEmojiPicker extends StatefulWidget {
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
  State<CommunityEmojiPicker> createState() => _CommunityEmojiPickerState();
}

class _CommunityEmojiPickerState extends State<CommunityEmojiPicker> {
  static const _recentStorageKey = 'board.community.recent_emojis.v1';
  static const _maxRecents = 24;

  // Tab 0 = 最近, Tab 1..5 = CommunityEmojiCatalog.categories (default to 表情).
  int _tabIndex = 1;
  List<String> _recents = List<String>.of(CommunityEmojiCatalog.quickRow);

  @override
  void initState() {
    super.initState();
    unawaited(CommunityEmojiFontLoader.ensureLoaded());
    unawaited(_loadRecents());
  }

  Future<void> _loadRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_recentStorageKey);
      if (!mounted || saved == null || saved.isEmpty) return;
      final valid = saved
          .where(CommunityEmojiCatalog.all.contains)
          .take(_maxRecents)
          .toList();
      if (valid.isNotEmpty) {
        setState(() => _recents = valid);
      }
    } catch (_) {
      // Non-fatal: keep curated popular fallback.
    }
  }

  void _pickEmoji(String emoji) {
    widget.onEmojiSelected(emoji);
    final updated = <String>[
      emoji,
      for (final existing in _recents)
        if (existing != emoji) existing,
    ].take(_maxRecents).toList();
    setState(() => _recents = updated);
    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setStringList(_recentStorageKey, updated))
          .catchError((Object _) => false),
    );
  }

  List<String> get _activeEmojis {
    if (_tabIndex == 0) return _recents;
    return CommunityEmojiCatalog.categories[_tabIndex - 1].emojis;
  }

  String get _activeTabId {
    if (_tabIndex == 0) return 'recent';
    return CommunityEmojiCatalog.categories[_tabIndex - 1].id;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 42).floor().clamp(7, 11);
        return Container(
          key: const ValueKey('community-emoji-picker'),
          height: widget.height,
          decoration: BoxDecoration(
            color: palette.surfaceContainer,
            border: Border(
              top: BorderSide(color: palette.outline.withValues(alpha: 0.35)),
            ),
          ),
          child: Column(
            children: [
              _buildCategoryBar(context),
              Expanded(
                child: ValueListenableBuilder<CommunityEmojiFontState>(
                  valueListenable: CommunityEmojiFontLoader.state,
                  builder: (context, fontState, _) {
                    final Widget body;
                    if (fontState == CommunityEmojiFontState.ready) {
                      body = _buildEmojiGrid(context, columns);
                    } else if (fontState == CommunityEmojiFontState.failed) {
                      body = _buildLoadFailed(context);
                    } else {
                      body = _EmojiGridSkeleton(
                        key: const ValueKey('community-emoji-skeleton'),
                        columns: columns,
                      );
                    }
                    return AnimatedSwitcher(
                      duration: AppMotion.duration(context, AppMotion.content),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: body,
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCategoryBar(BuildContext context) {
    final palette = AppPalette.of(context);
    final tabs = <({String id, String label, IconData icon})>[
      (id: 'recent', label: '常用', icon: Icons.schedule_rounded),
      for (final cat in CommunityEmojiCatalog.categories)
        (id: cat.id, label: cat.label, icon: cat.icon),
    ];

    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: palette.surfaceVariant.withValues(alpha: 0.72),
        border: Border(
          bottom: BorderSide(color: palette.outline.withValues(alpha: 0.22)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < tabs.length; i++)
                    _EmojiCategoryTab(
                      key: ValueKey('emoji-tab-${tabs[i].id}'),
                      icon: tabs[i].icon,
                      tooltip: tabs[i].label,
                      selected: _tabIndex == i,
                      onTap: () => setState(() => _tabIndex = i),
                    ),
                ],
              ),
            ),
          ),
          if (widget.onBackspacePressed != null)
            Tooltip(
              message: '删除',
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: const ValueKey('community-emoji-backspace'),
                  customBorder: const CircleBorder(),
                  onTap: widget.onBackspacePressed,
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: Icon(
                      Icons.backspace_outlined,
                      size: 18,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmojiGrid(BuildContext context, int columns) {
    final palette = AppPalette.of(context);
    final emojis = _activeEmojis;
    return MediaQuery.withNoTextScaling(
      child: GridView.builder(
        key: ValueKey('community-emoji-grid-$_activeTabId'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 4,
          crossAxisSpacing: 2,
          childAspectRatio: 1,
        ),
        itemCount: emojis.length,
        itemBuilder: (context, index) {
          final emoji = emojis[index];
          return Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey('picker-emoji-$emoji'),
              customBorder: const CircleBorder(),
              splashColor: palette.primary.withValues(alpha: 0.14),
              highlightColor: palette.primary.withValues(alpha: 0.08),
              onTap: () => _pickEmoji(emoji),
              child: Center(
                child: Text(
                  emoji,
                  style: const TextStyle(
                    fontSize: 23,
                    height: 1.15,
                    fontFamilyFallback: kCommunityEmojiFontFallback,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLoadFailed(BuildContext context) {
    final palette = AppPalette.of(context);
    return Center(
      key: const ValueKey('community-emoji-failed'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '表情字库暂未加载完成',
            style: TextStyle(fontSize: 13, color: palette.textSecondary),
          ),
          const SizedBox(height: 6),
          TextButton(
            key: const ValueKey('community-emoji-retry'),
            onPressed: () => unawaited(CommunityEmojiFontLoader.ensureLoaded()),
            child: const Text('重试加载'),
          ),
        ],
      ),
    );
  }
}

class _EmojiCategoryTab extends StatelessWidget {
  const _EmojiCategoryTab({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: AnimatedContainer(
            duration: AppMotion.duration(context, AppMotion.feedback),
            margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected
                  ? palette.primaryContainer.withValues(alpha: 0.85)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 18.5,
              color: selected ? palette.primary : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Soft shimmer circle matrix shown on Web while `BoardEmoji.ttf` finishes downloading.
class _EmojiGridSkeleton extends StatefulWidget {
  const _EmojiGridSkeleton({super.key, required this.columns});

  final int columns;

  @override
  State<_EmojiGridSkeleton> createState() => _EmojiGridSkeletonState();
}

class _EmojiGridSkeletonState extends State<_EmojiGridSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _shimmer.stop();
      _shimmer.value = 0;
    } else if (!_shimmer.isAnimating) {
      _shimmer.repeat();
    }
  }

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dotColor = palette.outline.withValues(alpha: 0.28);
    final grid = GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: widget.columns,
        mainAxisSpacing: 4,
        crossAxisSpacing: 2,
        childAspectRatio: 1,
      ),
      itemCount: widget.columns * 5,
      itemBuilder: (context, _) => Center(
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
        ),
      ),
    );
    if (AppMotion.reduced(context)) return grid;
    return AnimatedBuilder(
      animation: _shimmer,
      child: grid,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) {
          final center = -140 + _shimmer.value * (bounds.width + 280);
          return LinearGradient(
            colors: [
              Colors.transparent,
              palette.surface.withValues(alpha: 0.65),
              Colors.transparent,
            ],
          ).createShader(Rect.fromLTWH(center - 70, 0, 140, bounds.height));
        },
        child: child,
      ),
    );
  }
}
