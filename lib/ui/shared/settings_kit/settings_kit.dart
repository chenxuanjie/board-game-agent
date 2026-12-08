import 'package:app_core/settings_ui.dart';
import 'package:flutter/material.dart';

export 'package:app_core/settings_ui.dart';

/// Subtle uppercase/muted section header placed above mobile [SettingsGroupCard]s.
class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel(
    this.title, {
    super.key,
    this.topSpacing = 18,
    this.bottomSpacing = 8,
  });

  final String title;
  final double topSpacing;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        style.px(6),
        style.px(topSpacing),
        style.px(6),
        style.px(bottomSpacing),
      ),
      child: Text(
        title,
        style: TextStyle(
          fontSize: style.font(12.5),
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: style.secondaryTextColor,
        ),
      ),
    );
  }
}

/// Narrow-screen root settings scaffold (Paradigm C: clean AppBar + centered
/// scrollable column with optional top hero / quick visual strip + grouped cards).
class SettingsMobileScaffold extends StatelessWidget {
  const SettingsMobileScaffold({
    super.key,
    this.scaffoldKey,
    this.scrollKey,
    required this.title,
    required this.children,
    this.headerTrailing,
    this.backgroundColor,
    this.maxWidth = 640,
  });

  final Key? scaffoldKey;
  final Key? scrollKey;
  final String title;
  final List<Widget> children;
  final Widget? headerTrailing;
  final Color? backgroundColor;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color pageBg =
        backgroundColor ?? Theme.of(context).scaffoldBackgroundColor;
    return Scaffold(
      key: scaffoldKey,
      backgroundColor: pageBg,
      appBar: AppBar(
        title: Text(
          title,
          style: TextStyle(
            fontSize: style.font(21),
            fontWeight: FontWeight.w700,
            color: style.textColor,
          ),
        ),
        backgroundColor: pageBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: <Widget>[
          if (headerTrailing != null)
            Padding(
              padding: EdgeInsets.only(right: style.px(12)),
              child: Center(child: headerTrailing!),
            ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: SingleChildScrollView(
              key: scrollKey,
              padding: EdgeInsets.fromLTRB(
                style.px(16),
                style.px(6),
                style.px(16),
                MediaQuery.viewInsetsOf(context).bottom + style.px(32),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Narrow-screen secondary settings page shell with optional sticky bottom
/// footer bar (ideal for form sub-pages like AI Service).
class SettingsSubPageScaffold extends StatelessWidget {
  const SettingsSubPageScaffold({
    super.key,
    this.scaffoldKey,
    this.scrollKey,
    required this.title,
    required this.children,
    this.actions,
    this.stickyFooter,
    this.backgroundColor,
    this.maxWidth = 640,
  });

  final Key? scaffoldKey;
  final Key? scrollKey;
  final String title;
  final List<Widget> children;
  final List<Widget>? actions;
  final Widget? stickyFooter;
  final Color? backgroundColor;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color pageBg =
        backgroundColor ?? Theme.of(context).scaffoldBackgroundColor;
    return Scaffold(
      key: scaffoldKey,
      backgroundColor: pageBg,
      appBar: AppBar(
        title: Text(
          title,
          style: TextStyle(
            fontSize: style.font(18),
            fontWeight: FontWeight.w700,
            color: style.textColor,
          ),
        ),
        backgroundColor: pageBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: actions,
      ),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: SingleChildScrollView(
                    key: scrollKey,
                    padding: EdgeInsets.fromLTRB(
                      style.px(16),
                      style.px(6),
                      style.px(16),
                      style.px(24),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
              ),
            ),
            if (stickyFooter != null)
              AnimatedContainer(
                duration: style.duration(context),
                curve: style.animationCurve,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: style.cardColor,
                  border: Border(top: BorderSide(color: style.borderColor)),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: style.shadowColor,
                      blurRadius: style.px(12),
                      offset: Offset(0, -style.px(2)),
                    ),
                  ],
                ),
                child: Align(
                  alignment: Alignment.center,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        style.px(16),
                        style.px(12),
                        style.px(16),
                        style.px(14),
                      ),
                      child: stickyFooter,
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

/// Top-of-page account / identity hero card supporting both signed-in and
/// signed-out states without coupling to app auth services.
class SettingsAccountHeroCard extends StatelessWidget {
  const SettingsAccountHeroCard({
    super.key,
    required this.signedIn,
    required this.leading,
    required this.title,
    this.subtitle,
    this.statusLabel,
    this.statusTone = SettingsStatusTone.success,
    this.actionLabel,
    this.onTap,
  });

  final bool signedIn;
  final Widget leading;
  final String title;
  final String? subtitle;
  final String? statusLabel;
  final SettingsStatusTone statusTone;
  final String? actionLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color tintStart = Color.lerp(
      style.cardColor,
      style.accentColor,
      style.isDark ? 0.14 : 0.08,
    )!;
    final Color borderColor = signedIn
        ? Color.lerp(style.borderColor, style.accentColor, 0.28)!
        : style.strongBorderColor;

    final Widget trailingWidget;
    if (!signedIn && actionLabel != null) {
      trailingWidget = Container(
        height: style.px(32),
        padding: EdgeInsets.symmetric(horizontal: style.px(12)),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: style.accentColor,
          borderRadius: BorderRadius.circular(style.px(9)),
        ),
        child: Text(
          actionLabel!,
          style: TextStyle(
            fontSize: style.font(12.5),
            fontWeight: FontWeight.w600,
            color: style.onAccentColor,
          ),
        ),
      );
    } else if (actionLabel != null) {
      trailingWidget = Container(
        height: style.px(30),
        padding: EdgeInsets.symmetric(horizontal: style.px(10)),
        decoration: BoxDecoration(
          color: style.cardColor,
          borderRadius: BorderRadius.circular(style.px(9)),
          border: Border.all(color: style.strongBorderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              actionLabel!,
              style: TextStyle(
                fontSize: style.font(12),
                fontWeight: FontWeight.w600,
                color: style.secondaryTextColor,
              ),
            ),
            SizedBox(width: style.px(2)),
            Icon(
              Icons.chevron_right_rounded,
              size: style.px(16),
              color: style.secondaryTextColor,
            ),
          ],
        ),
      );
    } else {
      trailingWidget = Icon(
        Icons.chevron_right_rounded,
        size: style.px(20),
        color: style.secondaryTextColor,
      );
    }

    return AnimatedContainer(
      duration: style.duration(context),
      curve: style.animationCurve,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: signedIn ? null : style.cardColor,
        gradient: signedIn
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[tintStart, style.cardColor],
                stops: const <double>[0.0, 0.72],
              )
            : null,
        borderRadius: BorderRadius.circular(style.px(16)),
        border: Border.all(color: borderColor),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: style.shadowColor,
            blurRadius: style.px(14),
            offset: Offset(0, style.px(3)),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: style.px(15),
              vertical: style.px(14),
            ),
            child: Row(
              children: <Widget>[
                leading,
                SizedBox(width: style.px(12)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: style.px(7),
                        runSpacing: style.px(4),
                        children: <Widget>[
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: style.font(15.5),
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: style.textColor,
                            ),
                          ),
                          if (statusLabel != null && statusLabel!.isNotEmpty)
                            SettingsStatusBadge(
                              label: statusLabel!,
                              tone: statusTone,
                              compact: true,
                            ),
                        ],
                      ),
                      if (subtitle != null &&
                          subtitle!.trim().isNotEmpty) ...<Widget>[
                        SizedBox(height: style.px(3)),
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: style.font(12.5),
                            height: 1.3,
                            color: style.secondaryTextColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: style.px(10)),
                trailingWidget,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Clean mobile navigation row inside [SettingsGroupCard] with optional
/// dynamic summary subtitle, right value/status pill, and chevron.
class SettingsNavRow extends StatelessWidget {
  const SettingsNavRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.valueText,
    this.trailingBadge,
    this.trailing,
    this.showChevron = true,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final String? valueText;
  final Widget? trailingBadge;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Widget body = ConstrainedBox(
      constraints: BoxConstraints(minHeight: style.px(52)),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: style.px(16),
          vertical: style.px(13),
        ),
        child: Row(
          children: <Widget>[
            if (leading != null) ...<Widget>[
              leading!,
              SizedBox(width: style.px(12)),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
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
                  if (subtitle != null &&
                      subtitle!.trim().isNotEmpty) ...<Widget>[
                    SizedBox(height: style.px(2)),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: style.font(12.5),
                        height: 1.3,
                        color: style.secondaryTextColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(width: style.px(12)),
            if (trailing != null)
              trailing!
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (trailingBadge != null) ...<Widget>[
                    trailingBadge!,
                    if (showChevron) SizedBox(width: style.px(4)),
                  ] else if (valueText != null &&
                      valueText!.isNotEmpty) ...<Widget>[
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: style.px(136)),
                      child: Text(
                        valueText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: style.font(13.5),
                          color: style.secondaryTextColor,
                        ),
                      ),
                    ),
                    if (showChevron) SizedBox(width: style.px(4)),
                  ],
                  if (showChevron)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: style.px(20),
                      color: style.secondaryTextColor.withValues(alpha: 0.72),
                    ),
                ],
              ),
          ],
        ),
      ),
    );

    if (onTap == null) return body;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: body),
    );
  }
}

/// Compact mobile boolean switch row matching [SettingsNavRow] geometry.
/// Omit [subtitle] unless conveying unavailability or warning context.
class SettingsCompactSwitchRow extends StatelessWidget {
  const SettingsCompactSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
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
    return SettingsNavRow(
      title: title,
      subtitle: subtitle,
      showChevron: false,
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

/// Stacked vertical form field row for mobile sub-pages inside
/// [SettingsGroupCard], pairing a crisp label with a 40px/10px control.
class SettingsFormFieldRow extends StatelessWidget {
  const SettingsFormFieldRow({
    super.key,
    required this.label,
    required this.child,
    this.labelTrailing,
    this.helperText,
    this.helperTone = SettingsStatusTone.neutral,
    this.helperWidget,
  });

  final String label;
  final Widget child;
  final Widget? labelTrailing;
  final String? helperText;
  final SettingsStatusTone helperTone;
  final Widget? helperWidget;

  @override
  Widget build(BuildContext context) {
    final SettingsKitStyle style = SettingsKitScope.of(context);
    final Color helperColor = switch (helperTone) {
      SettingsStatusTone.warning => style.warningColor,
      SettingsStatusTone.error => style.errorColor,
      SettingsStatusTone.success => style.successColor,
      _ => style.secondaryTextColor,
    };
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: style.px(16),
        vertical: style.px(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: style.font(13.5),
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: style.textColor,
                  ),
                ),
              ),
              ?labelTrailing,
            ],
          ),
          SizedBox(height: style.px(8)),
          child,
          if (helperWidget != null) ...<Widget>[
            SizedBox(height: style.px(7)),
            helperWidget!,
          ] else if (helperText != null &&
              helperText!.trim().isNotEmpty) ...<Widget>[
            SizedBox(height: style.px(7)),
            Text(
              helperText!,
              style: TextStyle(
                fontSize: style.font(12),
                height: 1.35,
                color: helperColor,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Single option entry for [showSettingsPickerSheet].
class SettingsPickerOption<T> {
  const SettingsPickerOption({
    required this.value,
    required this.label,
    this.subtitle,
  });

  final T value;
  final String label;
  final String? subtitle;
}

/// Presents a themed rounded bottom sheet for compact single-value picks
/// (e.g. interface language), honoring [SettingsKitStyle] and reduced motion.
Future<T?> showSettingsPickerSheet<T>({
  required BuildContext context,
  required String title,
  required List<SettingsPickerOption<T>> options,
  required T selectedValue,
}) {
  final SettingsKitStyle style = SettingsKitScope.of(context);
  final bool reduced = MediaQuery.disableAnimationsOf(context);
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    sheetAnimationStyle: AnimationStyle(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
      reverseDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: style.animationCurve,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: (BuildContext sheetContext) {
      return SettingsKitScope(
        style: style,
        child: Container(
          decoration: BoxDecoration(
            color: style.cardColor,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(style.px(22)),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                style.px(16),
                style.px(10),
                style.px(16),
                style.px(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: style.px(36),
                      height: style.px(4),
                      decoration: BoxDecoration(
                        color: style.strongBorderColor,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  SizedBox(height: style.px(14)),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: style.px(4)),
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: style.font(16.5),
                        fontWeight: FontWeight.w700,
                        color: style.textColor,
                      ),
                    ),
                  ),
                  SizedBox(height: style.px(14)),
                  SettingsGroupCard(
                    children: <Widget>[
                      for (final SettingsPickerOption<T> option in options)
                        SettingsNavRow(
                          title: option.label,
                          subtitle: option.subtitle,
                          showChevron: false,
                          trailing: AnimatedOpacity(
                            duration: style.duration(sheetContext),
                            opacity: option.value == selectedValue ? 1.0 : 0.0,
                            child: Icon(
                              Icons.check_rounded,
                              size: style.px(20),
                              color: style.accentColor,
                            ),
                          ),
                          onTap: () =>
                              Navigator.of(sheetContext).pop(option.value),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
