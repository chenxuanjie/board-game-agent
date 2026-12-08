import 'package:flutter/material.dart';

/// Pure UI design tokens for reusable tabbed settings pages.
///
/// Kept free of application-specific imports so the entire `settings_kit`
/// module can be extracted into a shared package (e.g. `app_foundation`)
/// with minimal friction.
@immutable
class SettingsKitStyle {
  const SettingsKitStyle({
    required this.cardColor,
    required this.softSurfaceColor,
    required this.textColor,
    required this.secondaryTextColor,
    required this.accentColor,
    required this.onAccentColor,
    required this.actionForegroundColor,
    required this.borderColor,
    required this.strongBorderColor,
    required this.shadowColor,
    required this.selectedSurfaceColor,
    required this.successColor,
    required this.successSurfaceColor,
    required this.warningColor,
    required this.warningSurfaceColor,
    required this.errorColor,
    required this.errorSurfaceColor,
    required this.switchInactiveTrackColor,
    required this.isDark,
    this.scale = 1.0,
    this.maxContentWidth = 780.0,
    this.controlHeight = 40.0,
    this.controlRadius = 10.0,
    this.cardRadius = 14.0,
    this.dropdownMenuRadius = 12.0,
    this.rowFieldWidth = 340.0,
    this.animationDuration = const Duration(milliseconds: 160),
    this.contentAnimationDuration = const Duration(milliseconds: 180),
    this.animationCurve = Curves.easeOutCubic,
  });

  /// Default style derived purely from Material [ThemeData] for host apps
  /// that do not supply a bespoke desktop palette.
  factory SettingsKitStyle.fromTheme(
    ThemeData theme, {
    double scale = 1.0,
    Duration animationDuration = const Duration(milliseconds: 160),
    Duration contentAnimationDuration = const Duration(milliseconds: 180),
    Curve animationCurve = Curves.easeOutCubic,
  }) {
    final ColorScheme scheme = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;
    final Color success = dark
        ? const Color(0xFF52C48A)
        : const Color(0xFF2F7D57);
    final Color warning = dark
        ? const Color(0xFFF0B464)
        : const Color(0xFF9B5D24);
    final Color error = scheme.error;
    return SettingsKitStyle(
      cardColor: scheme.surface,
      softSurfaceColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      textColor: scheme.onSurface,
      secondaryTextColor: scheme.onSurfaceVariant,
      accentColor: scheme.primary,
      onAccentColor: scheme.onPrimary,
      actionForegroundColor: scheme.onSurface,
      borderColor: scheme.outlineVariant.withValues(alpha: 0.65),
      strongBorderColor: scheme.outline.withValues(alpha: 0.55),
      shadowColor: Colors.black.withValues(alpha: dark ? 0.28 : 0.05),
      selectedSurfaceColor: scheme.primaryContainer.withValues(alpha: 0.45),
      successColor: success,
      successSurfaceColor: success.withValues(alpha: dark ? 0.16 : 0.11),
      warningColor: warning,
      warningSurfaceColor: warning.withValues(alpha: dark ? 0.16 : 0.12),
      errorColor: error,
      errorSurfaceColor: error.withValues(alpha: dark ? 0.18 : 0.11),
      switchInactiveTrackColor: scheme.surfaceContainerHighest,
      isDark: dark,
      scale: scale,
      animationDuration: animationDuration,
      contentAnimationDuration: contentAnimationDuration,
      animationCurve: animationCurve,
    );
  }

  final Color cardColor;
  final Color softSurfaceColor;
  final Color textColor;
  final Color secondaryTextColor;
  final Color accentColor;
  final Color onAccentColor;
  final Color actionForegroundColor;
  final Color borderColor;
  final Color strongBorderColor;
  final Color shadowColor;
  final Color selectedSurfaceColor;
  final Color successColor;
  final Color successSurfaceColor;
  final Color warningColor;
  final Color warningSurfaceColor;
  final Color errorColor;
  final Color errorSurfaceColor;
  final Color switchInactiveTrackColor;
  final bool isDark;
  final double scale;
  final double maxContentWidth;
  final double controlHeight;
  final double controlRadius;
  final double cardRadius;
  final double dropdownMenuRadius;
  final double rowFieldWidth;
  final Duration animationDuration;
  final Duration contentAnimationDuration;
  final Curve animationCurve;

  double px(double value) => value * scale;

  double font(double value) => value * scale;

  Duration duration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : animationDuration;

  Duration contentDuration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : contentAnimationDuration;

  ButtonStyle outlinedButtonStyle(BuildContext context) =>
      OutlinedButton.styleFrom(
        minimumSize: Size(0, px(controlHeight)),
        maximumSize: Size(double.infinity, px(controlHeight)),
        foregroundColor: actionForegroundColor,
        backgroundColor: cardColor,
        side: BorderSide(color: strongBorderColor),
        padding: EdgeInsets.symmetric(horizontal: px(14)),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: font(13.5),
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(px(controlRadius)),
        ),
      );

  ButtonStyle primaryButtonStyle(BuildContext context) =>
      FilledButton.styleFrom(
        minimumSize: Size(0, px(controlHeight)),
        maximumSize: Size(double.infinity, px(controlHeight)),
        backgroundColor: accentColor,
        foregroundColor: onAccentColor,
        padding: EdgeInsets.symmetric(horizontal: px(16)),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: font(13.5),
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(px(controlRadius)),
        ),
      );

  ButtonStyle textButtonStyle(BuildContext context) => TextButton.styleFrom(
    minimumSize: Size(0, px(controlHeight)),
    foregroundColor: secondaryTextColor,
    padding: EdgeInsets.symmetric(horizontal: px(12)),
    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: font(13),
      fontWeight: FontWeight.w500,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(px(controlRadius)),
    ),
  );

  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(px(controlRadius)),
        borderSide: BorderSide(color: color, width: width),
      );

  InputDecoration inputDecoration({
    String? hintText,
    Widget? suffixIcon,
    EdgeInsetsGeometry? contentPadding,
  }) => InputDecoration(
    isDense: true,
    filled: true,
    fillColor: softSurfaceColor,
    hintText: hintText,
    hintStyle: TextStyle(fontSize: font(13.5), color: secondaryTextColor),
    contentPadding:
        contentPadding ??
        EdgeInsets.symmetric(horizontal: px(13), vertical: px(10)),
    suffixIcon: suffixIcon,
    suffixIconConstraints: suffixIcon == null
        ? null
        : BoxConstraints(
            minWidth: px(controlHeight),
            minHeight: px(controlHeight),
          ),
    border: inputBorder(strongBorderColor),
    enabledBorder: inputBorder(strongBorderColor),
    disabledBorder: inputBorder(borderColor),
    focusedBorder: inputBorder(accentColor, 1.4),
    errorBorder: inputBorder(errorColor),
    focusedErrorBorder: inputBorder(errorColor, 1.4),
  );
}

/// Provides [SettingsKitStyle] to descendants without coupling widgets to a
/// specific app theme system.
class SettingsKitScope extends InheritedWidget {
  const SettingsKitScope({
    super.key,
    required this.style,
    required super.child,
  });

  final SettingsKitStyle style;

  static SettingsKitStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsKitScope>()?.style ??
      SettingsKitStyle.fromTheme(Theme.of(context));

  @override
  bool updateShouldNotify(covariant SettingsKitScope oldWidget) =>
      oldWidget.style != style;
}

/// Declarative definition for one top-level tab in [SettingsPageScaffold].
class SettingsTabSpec {
  const SettingsTabSpec({
    required this.id,
    required this.label,
    required this.builder,
    this.tabKey,
    this.panelKey,
  });

  final String id;
  final String label;
  final WidgetBuilder builder;
  final Key? tabKey;
  final Key? panelKey;
}

/// Centered single-column tabbed settings page shell (Paradigm 1).
class SettingsPageScaffold extends StatefulWidget {
  const SettingsPageScaffold({
    super.key,
    required this.title,
    required this.tabs,
    required this.activeTabId,
    required this.onSelectTab,
    this.tabBarKey,
    this.headerTrailing,
    this.saving = false,
    this.errorMessage,
  });

  final String title;
  final List<SettingsTabSpec> tabs;
  final String activeTabId;
  final ValueChanged<String> onSelectTab;
  final Key? tabBarKey;
  final Widget? headerTrailing;
  final bool saving;
  final String? errorMessage;

  @override
  State<SettingsPageScaffold> createState() => _SettingsPageScaffoldState();
}

class _SettingsPageScaffoldState extends State<SettingsPageScaffold> {
  int _lastTabIndex = 0;
  double _slideDirection = 1.0;

  int _indexFor(String id, List<SettingsTabSpec> tabs) {
    final int index = tabs.indexWhere((SettingsTabSpec item) => item.id == id);
    return index >= 0 ? index : 0;
  }

  @override
  void initState() {
    super.initState();
    _lastTabIndex = _indexFor(widget.activeTabId, widget.tabs);
  }

  @override
  void didUpdateWidget(covariant SettingsPageScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    final int nextIndex = _indexFor(widget.activeTabId, widget.tabs);
    if (nextIndex != _lastTabIndex) {
      _slideDirection = nextIndex >= _lastTabIndex ? 1.0 : -1.0;
      _lastTabIndex = nextIndex;
    }
  }

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final SettingsTabSpec activeSpec = widget.tabs.firstWhere(
      (SettingsTabSpec item) => item.id == widget.activeTabId,
      orElse: () => widget.tabs.first,
    );
    final Key activePanelKey =
        activeSpec.panelKey ??
        ValueKey<String>('settings-panel-${activeSpec.id}');
    final Duration panelDuration = style.contentDuration(context);

    return Padding(
      padding: EdgeInsets.only(top: style.px(28), bottom: style.px(36)),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: style.px(style.maxContentWidth),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: AnimatedDefaultTextStyle(
                      duration: style.duration(context),
                      curve: style.animationCurve,
                      style:
                          Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontSize: style.font(30),
                            height: 1.15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: style.textColor,
                          ) ??
                          TextStyle(
                            fontSize: style.font(30),
                            height: 1.15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: style.textColor,
                          ),
                      child: Text(widget.title),
                    ),
                  ),
                  if (widget.saving) ...<Widget>[
                    SizedBox(
                      width: style.px(18),
                      height: style.px(18),
                      child: CircularProgressIndicator(
                        strokeWidth: style.px(2),
                        color: style.accentColor,
                      ),
                    ),
                    SizedBox(width: style.px(12)),
                  ],
                  ?widget.headerTrailing,
                ],
              ),
              SizedBox(height: style.px(24)),
              SettingsTabBar(
                key: widget.tabBarKey,
                tabs: widget.tabs,
                activeTabId: activeSpec.id,
                onSelect: widget.onSelectTab,
              ),
              SizedBox(height: style.px(24)),
              AnimatedSwitcher(
                duration: panelDuration,
                reverseDuration: style.duration(context),
                switchInCurve: style.animationCurve,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder:
                    (Widget? currentChild, List<Widget> previousChildren) {
                      return Stack(
                        alignment: Alignment.topCenter,
                        children: <Widget>[...previousChildren, ?currentChild],
                      );
                    },
                transitionBuilder: (Widget child, Animation<double> animation) {
                  final bool entering = child.key == activePanelKey;
                  final double travel =
                      style.px(entering ? 12 : 8) * _slideDirection;
                  final Widget animated = AnimatedBuilder(
                    animation: animation,
                    builder: (BuildContext context, Widget? inner) {
                      final double progress = animation.value.clamp(0.0, 1.0);
                      final double dx = entering
                          ? (1.0 - progress) * travel
                          : -(1.0 - progress) * travel;
                      return Opacity(
                        opacity: progress,
                        child: Transform.translate(
                          offset: Offset(dx, 0),
                          child: inner,
                        ),
                      );
                    },
                    child: child,
                  );
                  if (entering) return animated;
                  return IgnorePointer(
                    child: ExcludeSemantics(child: animated),
                  );
                },
                child: KeyedSubtree(
                  key: activePanelKey,
                  child: activeSpec.builder(context),
                ),
              ),
              if (widget.errorMessage != null) ...<Widget>[
                SizedBox(height: style.px(14)),
                Text(
                  widget.errorMessage!,
                  style: TextStyle(
                    fontSize: style.font(12.5),
                    color: style.errorColor,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Clean pure-text horizontal underline tab bar with a continuous sliding
/// underline indicator.
class SettingsTabBar extends StatefulWidget {
  const SettingsTabBar({
    super.key,
    required this.tabs,
    required this.activeTabId,
    required this.onSelect,
  });

  final List<SettingsTabSpec> tabs;
  final String activeTabId;
  final ValueChanged<String> onSelect;

  @override
  State<SettingsTabBar> createState() => _SettingsTabBarState();
}

class _SettingsTabBarState extends State<SettingsTabBar> {
  final GlobalKey _rowKey = GlobalKey();
  late List<GlobalKey> _tabKeys;
  double _indicatorLeft = 0;
  double _indicatorWidth = 0;
  bool _measured = false;
  bool _animateIndicator = false;
  String _lastSignature = '';
  double? _lastScale;

  String _signatureOf(List<SettingsTabSpec> tabs) =>
      tabs.map((SettingsTabSpec item) => '${item.id}:${item.label}').join('|');

  @override
  void initState() {
    super.initState();
    _tabKeys = List<GlobalKey>.generate(widget.tabs.length, (_) => GlobalKey());
    _lastSignature = _signatureOf(widget.tabs);
    _scheduleMeasure(animate: false);
  }

  @override
  void didUpdateWidget(covariant SettingsTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool countChanged = _tabKeys.length != widget.tabs.length;
    if (countChanged) {
      _tabKeys = List<GlobalKey>.generate(
        widget.tabs.length,
        (_) => GlobalKey(),
      );
      _measured = false;
    }
    final String nextSignature = _signatureOf(widget.tabs);
    final bool labelsChanged = nextSignature != _lastSignature;
    if (oldWidget.activeTabId != widget.activeTabId &&
        !countChanged &&
        !labelsChanged &&
        _measured) {
      _applySpanSync(animate: true);
    }
    if (oldWidget.activeTabId != widget.activeTabId || labelsChanged) {
      _lastSignature = nextSignature;
      _scheduleMeasure(animate: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final double scale = SettingsKitScope.of(context).scale;
    if (_lastScale != null && _lastScale != scale) {
      _scheduleMeasure(animate: false);
    }
    _lastScale = scale;
  }

  ({double left, double width})? _readActiveSpan() {
    final int activeIndex = widget.tabs.indexWhere(
      (SettingsTabSpec item) => item.id == widget.activeTabId,
    );
    final int resolvedIndex = activeIndex >= 0 ? activeIndex : 0;
    if (resolvedIndex >= _tabKeys.length) return null;
    final RenderBox? rowBox =
        _rowKey.currentContext?.findRenderObject() as RenderBox?;
    final RenderBox? tabBox =
        _tabKeys[resolvedIndex].currentContext?.findRenderObject()
            as RenderBox?;
    if (rowBox == null ||
        tabBox == null ||
        !rowBox.hasSize ||
        !tabBox.hasSize) {
      return null;
    }
    final Offset offset = tabBox.localToGlobal(Offset.zero, ancestor: rowBox);
    return (left: offset.dx, width: tabBox.size.width);
  }

  void _applySpanSync({required bool animate}) {
    final ({double left, double width})? span = _readActiveSpan();
    if (span == null) return;
    _indicatorLeft = span.left;
    _indicatorWidth = span.width;
    _animateIndicator = _measured && animate;
    _measured = true;
  }

  void _scheduleMeasure({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ({double left, double width})? span = _readActiveSpan();
      if (span == null) return;
      if (!_measured ||
          (_indicatorLeft - span.left).abs() > 0.5 ||
          (_indicatorWidth - span.width).abs() > 0.5) {
        setState(() {
          _indicatorLeft = span.left;
          _indicatorWidth = span.width;
          _animateIndicator = _measured && animate;
          _measured = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return AnimatedContainer(
      duration: style.duration(context),
      curve: style.animationCurve,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: style.borderColor)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Row(
              key: _rowKey,
              children: <Widget>[
                for (
                  int index = 0;
                  index < widget.tabs.length;
                  index++
                ) ...<Widget>[
                  if (index > 0) SizedBox(width: style.px(8)),
                  KeyedSubtree(
                    key: _tabKeys[index],
                    child: _SettingsTabButton(
                      key: widget.tabs[index].tabKey,
                      label: widget.tabs[index].label,
                      selected: widget.tabs[index].id == widget.activeTabId,
                      showFallbackIndicator:
                          !_measured &&
                          widget.tabs[index].id == widget.activeTabId,
                      onTap: () => widget.onSelect(widget.tabs[index].id),
                    ),
                  ),
                ],
              ],
            ),
            if (_measured)
              AnimatedPositioned(
                key: const ValueKey<String>('settings-tab-indicator'),
                duration: _animateIndicator
                    ? style.duration(context)
                    : Duration.zero,
                curve: style.animationCurve,
                left: _indicatorLeft,
                width: _indicatorWidth,
                bottom: 0,
                height: style.px(2.5),
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: style.duration(context),
                    curve: style.animationCurve,
                    decoration: BoxDecoration(
                      color: style.accentColor,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(style.px(2)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SettingsTabButton extends StatefulWidget {
  const _SettingsTabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.showFallbackIndicator,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool showFallbackIndicator;
  final VoidCallback onTap;

  @override
  State<_SettingsTabButton> createState() => _SettingsTabButtonState();
}

class _SettingsTabButtonState extends State<_SettingsTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color labelColor = widget.selected
        ? style.accentColor
        : _hovered
        ? style.textColor
        : style.secondaryTextColor;
    final TextStyle baseStyle =
        Theme.of(context).textTheme.titleMedium ?? const TextStyle();
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(style.px(8)),
          ),
          child: AnimatedContainer(
            duration: style.duration(context),
            curve: style.animationCurve,
            padding: EdgeInsets.fromLTRB(
              style.px(16),
              style.px(10),
              style.px(16),
              style.px(13),
            ),
            decoration: BoxDecoration(
              color: _hovered && !widget.selected
                  ? style.softSurfaceColor.withValues(alpha: 0.6)
                  : Colors.transparent,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(style.px(8)),
              ),
              border: Border(
                bottom: BorderSide(
                  color: widget.showFallbackIndicator
                      ? style.accentColor
                      : Colors.transparent,
                  width: style.px(2.5),
                ),
              ),
            ),
            child: AnimatedDefaultTextStyle(
              duration: style.duration(context),
              curve: style.animationCurve,
              style: baseStyle.copyWith(
                fontSize: style.font(15.5),
                height: 1.2,
                fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
                color: labelColor,
              ),
              child: Text(widget.label),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hairline divider used inside [SettingsGroupCard].
class SettingsGroupDivider extends StatelessWidget {
  const SettingsGroupDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return AnimatedContainer(
      duration: style.duration(context),
      curve: style.animationCurve,
      height: 1,
      color: style.borderColor,
    );
  }
}

/// Smoothly unfolds and collapses conditional settings rows inside
/// [SettingsGroupCard] without leaving dangling dividers or hidden tree nodes.
class SettingsAnimatedReveal extends StatefulWidget {
  const SettingsAnimatedReveal({
    super.key,
    required this.visible,
    required this.child,
    this.includeLeadingDivider = true,
  });

  final bool visible;
  final Widget? child;
  final bool includeLeadingDivider;

  @override
  State<SettingsAnimatedReveal> createState() => _SettingsAnimatedRevealState();
}

class _SettingsAnimatedRevealState extends State<SettingsAnimatedReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _sizeAnimation;
  late final CurvedAnimation _fadeAnimation;
  Widget? _cachedChild;
  Duration _duration = const Duration(milliseconds: 160);

  @override
  void initState() {
    super.initState();
    _cachedChild = widget.visible ? widget.child : null;
    _controller = AnimationController(
      vsync: this,
      value: widget.visible ? 1.0 : 0.0,
    )..addStatusListener(_handleStatus);
    _sizeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.visible && mounted) {
      setState(() => _cachedChild = null);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final SettingsKitStyle style = SettingsKitScope.of(context);
    _duration = style.duration(context);
    _sizeAnimation.curve = style.animationCurve;
  }

  @override
  void didUpdateWidget(covariant SettingsAnimatedReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _cachedChild = widget.child;
      if (!oldWidget.visible) {
        if (_duration == Duration.zero) {
          _controller.value = 1.0;
        } else {
          _controller.duration = _duration;
          _controller.forward();
        }
      }
    } else if (oldWidget.visible) {
      if (_duration == Duration.zero) {
        _controller.value = 0.0;
        _cachedChild = null;
      } else {
        _controller.reverseDuration = _duration;
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _sizeAnimation.dispose();
    _fadeAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible && _controller.isDismissed) {
      return const SizedBox.shrink();
    }
    final Widget? content = widget.visible ? widget.child : _cachedChild;
    if (content == null) {
      return const SizedBox.shrink();
    }
    return ClipRect(
      child: SizeTransition(
        sizeFactor: _sizeAnimation,
        axisAlignment: -1.0,
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: IgnorePointer(
            ignoring: !widget.visible,
            child: ExcludeSemantics(
              excluding: !widget.visible,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (widget.includeLeadingDivider)
                    const SettingsGroupDivider(),
                  content,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rounded surface card that automatically separates [children] with
/// [SettingsGroupDivider] and optionally renders a tinted [footer] bar.
class SettingsGroupCard extends StatelessWidget {
  const SettingsGroupCard({
    super.key,
    required this.children,
    this.footer,
    this.padding,
  });

  final List<Widget> children;
  final Widget? footer;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Widget body = padding != null
        ? Padding(
            padding: padding!,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: children,
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int index = 0; index < children.length; index++) ...<Widget>[
                if (index > 0 && children[index] is! SettingsAnimatedReveal)
                  const SettingsGroupDivider(),
                children[index],
              ],
              if (footer != null) ...<Widget>[
                if (children.isNotEmpty) const SettingsGroupDivider(),
                AnimatedContainer(
                  duration: style.duration(context),
                  curve: style.animationCurve,
                  color: style.softSurfaceColor.withValues(alpha: 0.6),
                  padding: EdgeInsets.symmetric(
                    horizontal: style.px(24),
                    vertical: style.px(15),
                  ),
                  child: footer,
                ),
              ],
            ],
          );

    return AnimatedContainer(
      duration: style.duration(context),
      curve: style.animationCurve,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: style.cardColor,
        borderRadius: BorderRadius.circular(style.px(style.cardRadius)),
        border: Border.all(color: style.borderColor),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: style.shadowColor,
            blurRadius: style.px(14),
            offset: Offset(0, style.px(3)),
          ),
        ],
      ),
      child: body,
    );
  }
}

/// Standard Fluent / macOS inset grouped settings row:
/// left title (+ optional inline badge) + subtitle, right control.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle = '',
    this.subtitleWidget,
    this.titleBadge,
    required this.trailing,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final Widget? subtitleWidget;
  final Widget? titleBadge;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Widget content = LayoutBuilder(
      builder: (context, constraints) {
        final bool stack =
            constraints.maxWidth < style.px(520) ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        final Widget titleWidget = titleBadge == null
            ? Text(
                title,
                style: TextStyle(
                  fontSize: style.font(15),
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: style.textColor,
                ),
              )
            : Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: style.px(10),
                runSpacing: style.px(6),
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: style.font(15),
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      color: style.textColor,
                    ),
                  ),
                  titleBadge!,
                ],
              );

        final Widget labelColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            titleWidget,
            if (subtitleWidget != null) ...<Widget>[
              SizedBox(height: style.px(4)),
              subtitleWidget!,
            ] else if (subtitle.isNotEmpty) ...<Widget>[
              SizedBox(height: style.px(4)),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: style.font(13),
                  height: 1.35,
                  color: style.secondaryTextColor,
                ),
              ),
            ],
          ],
        );

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: style.px(24),
            vertical: style.px(18),
          ),
          child: stack
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    labelColumn,
                    SizedBox(height: style.px(12)),
                    trailing,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(child: labelColumn),
                    SizedBox(width: style.px(24)),
                    trailing,
                  ],
                ),
        );
      },
    );

    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

/// Brand/app identity row used at the top of About & Updates screens.
class SettingsIdentityRow extends StatelessWidget {
  const SettingsIdentityRow({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool stack = constraints.maxWidth < 460;
        final Widget identity = Row(
          children: <Widget>[
            leading,
            SizedBox(width: style.px(14)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: style.font(16),
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: style.textColor,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...<Widget>[
                    SizedBox(height: style.px(3)),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: style.font(13),
                        height: 1.35,
                        color: style.secondaryTextColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: style.px(24),
            vertical: style.px(20),
          ),
          child: stack
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    identity,
                    SizedBox(height: style.px(12)),
                    trailing,
                  ],
                )
              : Row(
                  children: <Widget>[
                    Expanded(child: identity),
                    SizedBox(width: style.px(16)),
                    trailing,
                  ],
                ),
        );
      },
    );
  }
}

/// Boolean toggle row built on [SettingsRow] with crisp desktop switch sizing.
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final bool enabled = onChanged != null;
    final ThemeData switchTheme = Theme.of(context).copyWith(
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
          return selected ? style.accentColor : style.switchInactiveTrackColor;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return style.borderColor;
        }),
        trackOutlineWidth: const WidgetStatePropertyAll<double>(1),
      ),
    );
    return SettingsRow(
      title: title,
      subtitle: subtitle,
      trailing: Opacity(
        opacity: enabled ? 1.0 : 0.65,
        child: Theme(
          data: switchTheme,
          child: Transform.scale(
            scale: 0.84,
            alignment: Alignment.centerRight,
            child: Switch(value: value, onChanged: onChanged),
          ),
        ),
      ),
    );
  }
}

enum SettingsStatusTone { neutral, info, success, warning, error }

/// Tinted status pill with colored dot used in card footers and status rows.
/// Pulses subtly when [tone] is [SettingsStatusTone.info] and crossfades copy.
class SettingsStatusBadge extends StatefulWidget {
  const SettingsStatusBadge({
    super.key,
    required this.label,
    required this.tone,
    this.textKey,
    this.compact = false,
    this.liveRegion = false,
  });

  final String label;
  final SettingsStatusTone tone;
  final Key? textKey;
  final bool compact;
  final bool liveRegion;

  @override
  State<SettingsStatusBadge> createState() => _SettingsStatusBadgeState();
}

class _SettingsStatusBadgeState extends State<SettingsStatusBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _reducedMotion = false;

  void _syncPulse() {
    final bool shouldPulse =
        widget.tone == SettingsStatusTone.info && !_reducedMotion;
    if (shouldPulse) {
      if (!_pulse.isAnimating) {
        _pulse.repeat(reverse: true);
      }
    } else if (_pulse.isAnimating || _pulse.value != 0) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant SettingsStatusBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tone != widget.tone) {
      _syncPulse();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final (Color foreground, Color background) = switch (widget.tone) {
      SettingsStatusTone.success => (
        style.successColor,
        style.successSurfaceColor,
      ),
      SettingsStatusTone.warning => (
        style.warningColor,
        style.warningSurfaceColor,
      ),
      SettingsStatusTone.error => (style.errorColor, style.errorSurfaceColor),
      SettingsStatusTone.info => (
        style.actionForegroundColor,
        style.warningSurfaceColor,
      ),
      SettingsStatusTone.neutral => (
        style.secondaryTextColor,
        style.softSurfaceColor,
      ),
    };

    final double dotSize = style.px(widget.compact ? 6 : 7);
    final Key currentLabelKey = ValueKey<String>(widget.label);
    final Widget switchedText = AnimatedSwitcher(
      key: widget.textKey,
      duration: style.duration(context),
      switchInCurve: style.animationCurve,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
        return Stack(
          alignment: Alignment.centerLeft,
          children: <Widget>[...previousChildren, ?currentChild],
        );
      },
      transitionBuilder: (Widget child, Animation<double> animation) {
        final bool entering = child.key == currentLabelKey;
        final Widget faded = FadeTransition(opacity: animation, child: child);
        return entering ? faded : ExcludeSemantics(child: faded);
      },
      child: Text(
        widget.label,
        key: currentLabelKey,
        style: TextStyle(
          fontSize: style.font(widget.compact ? 12 : 13),
          height: 1.3,
          fontWeight: FontWeight.w500,
          color: foreground,
        ),
      ),
    );

    return AnimatedContainer(
      duration: style.duration(context),
      curve: style.animationCurve,
      padding: EdgeInsets.symmetric(
        horizontal: style.px(widget.compact ? 9 : 11),
        vertical: style.px(widget.compact ? 3 : 6),
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(style.px(widget.compact ? 6 : 8)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          AnimatedBuilder(
            animation: _pulse,
            builder: (BuildContext context, Widget? _) {
              final bool pulsing =
                  widget.tone == SettingsStatusTone.info && !_reducedMotion;
              final double t = pulsing
                  ? Curves.easeInOut.transform(_pulse.value)
                  : 0.0;
              return Transform.scale(
                scale: pulsing ? 0.92 + 0.16 * t : 1.0,
                child: AnimatedContainer(
                  key: const ValueKey<String>('settings-status-dot'),
                  duration: style.duration(context),
                  width: dotSize,
                  height: dotSize,
                  decoration: BoxDecoration(
                    color: foreground,
                    shape: BoxShape.circle,
                    boxShadow: pulsing
                        ? <BoxShadow>[
                            BoxShadow(
                              color: foreground.withValues(
                                alpha: 0.14 + 0.28 * t,
                              ),
                              blurRadius: style.px(2 + 4 * t),
                              spreadRadius: style.px(0.5 + 1.5 * t),
                            ),
                          ]
                        : null,
                  ),
                ),
              );
            },
          ),
          SizedBox(width: style.px(widget.compact ? 6 : 8)),
          Flexible(
            child: widget.liveRegion
                ? Semantics(liveRegion: true, child: switchedText)
                : switchedText,
          ),
        ],
      ),
    );
  }
}

/// Option item for [SettingsSegmentedControl].
class SettingsSegmentOption<T> {
  const SettingsSegmentOption({
    required this.value,
    required this.label,
    this.highlightAccent = false,
  });

  final T value;
  final String label;
  final bool highlightAccent;
}

/// Unified 40px-tall, 10px-radius desktop segmented control for 2–4 choices
/// with a physical sliding pill thumb.
class SettingsSegmentedControl<T> extends StatefulWidget {
  const SettingsSegmentedControl({
    super.key,
    required this.options,
    required this.selectedValue,
    required this.onChanged,
    this.enabled = true,
  });

  final List<SettingsSegmentOption<T>> options;
  final T? selectedValue;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  State<SettingsSegmentedControl<T>> createState() =>
      _SettingsSegmentedControlState<T>();
}

class _SettingsSegmentedControlState<T>
    extends State<SettingsSegmentedControl<T>> {
  final GlobalKey _rowKey = GlobalKey();
  late List<GlobalKey> _itemKeys;
  double _thumbLeft = 0;
  double _thumbWidth = 0;
  bool _measured = false;
  bool _hasSelection = false;
  bool _animateThumb = false;
  String _lastSignature = '';
  double? _lastScale;

  String _signatureOf(List<SettingsSegmentOption<T>> options) =>
      options.map((SettingsSegmentOption<T> item) => item.label).join('|');

  int get _selectedIndex => widget.options.indexWhere(
    (SettingsSegmentOption<T> option) => option.value == widget.selectedValue,
  );

  @override
  void initState() {
    super.initState();
    _itemKeys = List<GlobalKey>.generate(
      widget.options.length,
      (_) => GlobalKey(),
    );
    _lastSignature = _signatureOf(widget.options);
    _hasSelection = _selectedIndex >= 0;
    _scheduleMeasure(animate: false);
  }

  @override
  void didUpdateWidget(covariant SettingsSegmentedControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool countChanged = _itemKeys.length != widget.options.length;
    if (countChanged) {
      _itemKeys = List<GlobalKey>.generate(
        widget.options.length,
        (_) => GlobalKey(),
      );
      _measured = false;
    }
    final String nextSignature = _signatureOf(widget.options);
    final bool labelsChanged = nextSignature != _lastSignature;
    final bool selectionChanged =
        oldWidget.selectedValue != widget.selectedValue;
    if (selectionChanged || labelsChanged) {
      final bool hadSelection = _hasSelection;
      _hasSelection = _selectedIndex >= 0;
      _lastSignature = nextSignature;
      final bool animate = hadSelection && _hasSelection;
      if (selectionChanged && !countChanged && !labelsChanged && _measured) {
        _applySpanSync(animate: animate);
      }
      _scheduleMeasure(animate: animate);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final double scale = SettingsKitScope.of(context).scale;
    if (_lastScale != null && _lastScale != scale) {
      _scheduleMeasure(animate: false);
    }
    _lastScale = scale;
  }

  ({double left, double width})? _readActiveSpan() {
    final int index = _selectedIndex;
    if (index < 0 || index >= _itemKeys.length) return null;
    final RenderBox? rowBox =
        _rowKey.currentContext?.findRenderObject() as RenderBox?;
    final RenderBox? itemBox =
        _itemKeys[index].currentContext?.findRenderObject() as RenderBox?;
    if (rowBox == null ||
        itemBox == null ||
        !rowBox.hasSize ||
        !itemBox.hasSize) {
      return null;
    }
    final Offset offset = itemBox.localToGlobal(Offset.zero, ancestor: rowBox);
    return (left: offset.dx, width: itemBox.size.width);
  }

  void _applySpanSync({required bool animate}) {
    final ({double left, double width})? span = _readActiveSpan();
    if (span == null) return;
    _thumbLeft = span.left;
    _thumbWidth = span.width;
    _animateThumb = _measured && animate;
    _measured = true;
    _hasSelection = true;
  }

  void _scheduleMeasure({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ({double left, double width})? span = _readActiveSpan();
      if (span == null) {
        if (_hasSelection) {
          setState(() => _hasSelection = false);
        }
        return;
      }
      if (!_measured ||
          !_hasSelection ||
          (_thumbLeft - span.left).abs() > 0.5 ||
          (_thumbWidth - span.width).abs() > 0.5) {
        setState(() {
          _thumbLeft = span.left;
          _thumbWidth = span.width;
          _animateThumb = _measured && animate;
          _measured = true;
          _hasSelection = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final int selectedIndex = _selectedIndex;
    return AnimatedContainer(
      duration: style.duration(context),
      curve: style.animationCurve,
      height: style.px(style.controlHeight),
      padding: EdgeInsets.all(style.px(4)),
      decoration: BoxDecoration(
        color: style.softSurfaceColor,
        borderRadius: BorderRadius.circular(style.px(style.controlRadius)),
        border: Border.all(color: style.borderColor),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          if (_measured)
            AnimatedPositioned(
              key: const ValueKey<String>('settings-segment-thumb'),
              duration: _animateThumb ? style.duration(context) : Duration.zero,
              curve: style.animationCurve,
              left: _thumbLeft,
              width: _thumbWidth,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: style.duration(context),
                  opacity: selectedIndex >= 0 ? 1.0 : 0.0,
                  child: AnimatedContainer(
                    duration: style.duration(context),
                    curve: style.animationCurve,
                    decoration: BoxDecoration(
                      color: style.cardColor,
                      borderRadius: BorderRadius.circular(style.px(7)),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: style.shadowColor,
                          blurRadius: style.px(4),
                          offset: Offset(0, style.px(1)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Row(
            key: _rowKey,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int index = 0; index < widget.options.length; index++)
                KeyedSubtree(
                  key: _itemKeys[index],
                  child: _SettingsSegmentButton<T>(
                    option: widget.options[index],
                    selected: index == selectedIndex,
                    showFallbackPill: !_measured && index == selectedIndex,
                    enabled: widget.enabled,
                    onTap: () => widget.onChanged(widget.options[index].value),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsSegmentButton<T> extends StatefulWidget {
  const _SettingsSegmentButton({
    required this.option,
    required this.selected,
    required this.showFallbackPill,
    required this.enabled,
    required this.onTap,
  });

  final SettingsSegmentOption<T> option;
  final bool selected;
  final bool showFallbackPill;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_SettingsSegmentButton<T>> createState() =>
      _SettingsSegmentButtonState<T>();
}

class _SettingsSegmentButtonState<T> extends State<_SettingsSegmentButton<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color textColor = widget.selected
        ? (widget.option.highlightAccent ? style.accentColor : style.textColor)
        : _hovered && widget.enabled
        ? style.textColor
        : style.secondaryTextColor;
    final TextStyle baseStyle =
        Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    return Semantics(
      button: true,
      selected: widget.selected,
      enabled: widget.enabled,
      label: widget.option.label,
      child: MouseRegion(
        cursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.enabled ? widget.onTap : null,
          borderRadius: BorderRadius.circular(style.px(7)),
          child: AnimatedContainer(
            duration: style.duration(context),
            curve: style.animationCurve,
            height: double.infinity,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: style.px(14)),
            decoration: BoxDecoration(
              color: widget.showFallbackPill
                  ? style.cardColor
                  : _hovered && widget.enabled && !widget.selected
                  ? style.cardColor.withValues(alpha: style.isDark ? 0.25 : 0.4)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(style.px(7)),
              boxShadow: widget.showFallbackPill
                  ? <BoxShadow>[
                      BoxShadow(
                        color: style.shadowColor,
                        blurRadius: style.px(4),
                        offset: Offset(0, style.px(1)),
                      ),
                    ]
                  : null,
            ),
            child: AnimatedDefaultTextStyle(
              duration: style.duration(context),
              curve: style.animationCurve,
              style: baseStyle.copyWith(
                fontSize: style.font(13),
                height: 1.15,
                fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
                color: widget.enabled
                    ? textColor
                    : textColor.withValues(alpha: 0.5),
              ),
              child: Text(
                widget.option.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Unified 40px-tall, 10px-radius single-line text input matching
/// [SettingsDropdownField] and settings action buttons.
class SettingsTextField extends StatelessWidget {
  const SettingsTextField({
    super.key,
    this.fieldKey,
    required this.controller,
    this.enabled = true,
    this.obscureText = false,
    this.hintText,
    this.monospace = false,
    this.trailing,
    this.onChanged,
    this.width,
  });

  final Key? fieldKey;
  final TextEditingController controller;
  final bool enabled;
  final bool obscureText;
  final String? hintText;
  final bool monospace;
  final Widget? trailing;
  final ValueChanged<String>? onChanged;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Widget field = SizedBox(
      height: style.px(style.controlHeight),
      child: TextField(
        key: fieldKey,
        controller: controller,
        enabled: enabled,
        obscureText: obscureText,
        obscuringCharacter: '•',
        maxLines: 1,
        onChanged: onChanged,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontSize: style.font(monospace ? 13 : 13.5),
          color: enabled
              ? style.textColor
              : style.secondaryTextColor.withValues(alpha: 0.8),
          fontWeight: FontWeight.w500,
        ),
        decoration: style.inputDecoration(
          hintText: hintText,
          suffixIcon: trailing,
          contentPadding: EdgeInsets.symmetric(
            horizontal: style.px(13),
            vertical: style.px(10),
          ),
        ),
      ),
    );
    if (width == null) return field;
    return SizedBox(width: width, child: field);
  }
}

/// Unified 40px-tall, 10px-radius dropdown matching [SettingsTextField].
class SettingsDropdownField<T> extends StatelessWidget {
  const SettingsDropdownField({
    super.key,
    this.fieldKey,
    this.formFieldKey,
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
    this.enabled = true,
    this.hintText,
    this.loading = false,
    this.width,
  });

  final Key? fieldKey;
  final Key? formFieldKey;
  final T? value;
  final List<T> items;
  final String Function(T) labelOf;
  final ValueChanged<T?> onChanged;
  final bool enabled;
  final String? hintText;
  final bool loading;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final T? validValue = value != null && items.contains(value) ? value : null;
    final Widget dropdown = SizedBox(
      height: style.px(style.controlHeight),
      child: KeyedSubtree(
        key: fieldKey,
        child: Theme(
          data: Theme.of(context).copyWith(focusColor: Colors.transparent),
          child: DropdownButtonFormField<T>(
            key: formFieldKey,
            initialValue: validValue,
            isExpanded: true,
            isDense: true,
            borderRadius: BorderRadius.circular(
              style.px(style.dropdownMenuRadius),
            ),
            dropdownColor: style.cardColor,
            hint: hintText == null
                ? null
                : Text(
                    hintText!,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: style.font(13.5),
                      color: style.secondaryTextColor,
                    ),
                  ),
            icon: loading
                ? SizedBox.square(
                    dimension: style.px(15),
                    child: CircularProgressIndicator(
                      strokeWidth: style.px(1.6),
                      color: style.accentColor,
                    ),
                  )
                : Icon(
                    Icons.expand_more_rounded,
                    size: style.px(19),
                    color: style.secondaryTextColor,
                  ),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontSize: style.font(13.5),
              color: style.textColor,
              fontWeight: FontWeight.w500,
            ),
            decoration: style.inputDecoration(
              contentPadding: EdgeInsets.fromLTRB(
                style.px(13),
                style.px(9),
                style.px(10),
                style.px(9),
              ),
            ),
            items: items
                .map(
                  (T option) => DropdownMenuItem<T>(
                    value: option,
                    child: _SettingsDropdownOption(
                      label: labelOf(option),
                      selected: option == validValue,
                      style: style,
                    ),
                  ),
                )
                .toList(growable: false),
            selectedItemBuilder: (context) => <Widget>[
              for (final option in items)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    labelOf(option),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: enabled && items.isNotEmpty ? onChanged : null,
          ),
        ),
      ),
    );
    if (width == null) return dropdown;
    return SizedBox(width: width, child: dropdown);
  }
}

class _SettingsDropdownOption extends StatefulWidget {
  const _SettingsDropdownOption({
    required this.label,
    required this.selected,
    required this.style,
  });

  final String label;
  final bool selected;
  final SettingsKitStyle style;

  @override
  State<_SettingsDropdownOption> createState() =>
      _SettingsDropdownOptionState();
}

class _SettingsDropdownOptionState extends State<_SettingsDropdownOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bool focused = Focus.maybeOf(context)?.hasFocus ?? false;
    final SettingsKitStyle style = widget.style;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: style.duration(context),
        curve: style.animationCurve,
        height: style.px(40),
        alignment: Alignment.centerLeft,
        margin: EdgeInsets.symmetric(
          horizontal: style.px(4),
          vertical: style.px(3),
        ),
        padding: EdgeInsets.symmetric(horizontal: style.px(10)),
        decoration: BoxDecoration(
          color: widget.selected
              ? style.selectedSurfaceColor
              : focused || _hovered
              ? style.softSurfaceColor
              : Colors.transparent,
          borderRadius: BorderRadius.circular(style.px(8)),
        ),
        child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

/// Compact bordered header action button (e.g. Import / Export configuration).
class SettingsHeaderActionButton extends StatefulWidget {
  const SettingsHeaderActionButton({
    super.key,
    this.icon,
    required this.label,
    this.enabled = true,
  });

  final IconData? icon;
  final String label;
  final bool enabled;

  @override
  State<SettingsHeaderActionButton> createState() =>
      _SettingsHeaderActionButtonState();
}

class _SettingsHeaderActionButtonState
    extends State<SettingsHeaderActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color foreground = widget.enabled
        ? (_hovered ? style.textColor : style.secondaryTextColor)
        : style.secondaryTextColor.withValues(alpha: 0.5);
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: style.duration(context),
        curve: style.animationCurve,
        height: style.px(36),
        padding: EdgeInsets.symmetric(horizontal: style.px(13)),
        decoration: BoxDecoration(
          color: _hovered && widget.enabled
              ? style.softSurfaceColor
              : style.cardColor,
          borderRadius: BorderRadius.circular(style.px(style.controlRadius)),
          border: Border.all(color: style.strongBorderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (widget.icon != null) ...<Widget>[
              Icon(widget.icon, size: style.px(16), color: foreground),
              SizedBox(width: style.px(7)),
            ],
            Text(
              widget.label,
              style: TextStyle(
                fontSize: style.font(13),
                height: 1.15,
                fontWeight: FontWeight.w500,
                color: foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
