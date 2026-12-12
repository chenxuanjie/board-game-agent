import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../../../app/state/app_controller.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_motion.dart';
import '../../../features/skins/models/skin_shop_models.dart';
import 'amalfi_composer_surface.dart';
import 'sky_scene.dart';
import 'fireside_composer_surface.dart';
import 'frost_snow_composer_surface.dart';
import 'model_selector.dart';
import 'assistant_context_menu.dart';
import 'assistant_toolbar_icon.dart';

export 'assistant_motion.dart';

class _AssistantDraftEditor extends StatefulWidget {
  const _AssistantDraftEditor({required this.initial, required this.copy});
  final TextEditingValue initial;
  final AppCopy copy;

  @override
  State<_AssistantDraftEditor> createState() => _AssistantDraftEditorState();
}

class _AssistantDraftEditorState extends State<_AssistantDraftEditor> {
  late final _draft = TextEditingController.fromValue(widget.initial);

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: widget.copy.localized('取消', 'Cancel'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(widget.copy.localized('编辑问题', 'Edit question')),
        actions: [
          TextButton(
            key: const ValueKey('assistant-draft-editor-done'),
            onPressed: () => Navigator.of(context).pop(_draft.value),
            child: Text(widget.copy.localized('完成', 'Done')),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: TextField(
          key: const ValueKey('assistant-draft-editor'),
          controller: _draft,
          autofocus: true,
          expands: true,
          minLines: null,
          maxLines: null,
          textAlignVertical: TextAlignVertical.top,
          decoration: const InputDecoration(border: InputBorder.none),
        ),
      ),
    ),
  );
}

class AssistantRuleSearchNotice extends StatelessWidget {
  const AssistantRuleSearchNotice({super.key, required this.copy});

  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    return Text(
      copy.localized(
        '当前使用新版 RAG，通过关键词检索规则资料。',
        'This assistant uses the new RAG system to find rules by keyword.',
      ),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: AppPalette.of(context).textSecondary,
      ),
    );
  }
}

class AssistantWelcome extends StatelessWidget {
  const AssistantWelcome({
    super.key,
    required this.copy,
    required this.onPrompt,
    this.gameTitle,
    this.compact = false,
  });

  final AppCopy copy;
  final String? gameTitle;
  final bool compact;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final prompts = [
      (
        Icons.format_list_numbered_rounded,
        copy.localized('回合流程', 'Turn order'),
        copy.localized('帮我梳理一遍回合流程', 'Walk me through the turn order'),
      ),
      (
        Icons.menu_book_outlined,
        copy.localized('术语解释', 'Terms'),
        copy.quickPromptTerm,
      ),
      (
        Icons.forum_outlined,
        copy.localized('规则争议', 'Rulings'),
        copy.localized('我有一个规则争议，帮我看看', 'Help me resolve a rules question'),
      ),
    ];
    return Align(
      alignment: const Alignment(0, -.2),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Column(
          key: const ValueKey('assistant-welcome'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (!compact && gameTitle == null) ...[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: palette.primary.withValues(
                    alpha: Theme.of(context).brightness == Brightness.dark
                        ? 0.16
                        : 0.09,
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: AssistantVectorIcon(
                  glyph: AssistantVectorGlyph.spark,
                  size: 22,
                  color: palette.primary,
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (gameTitle != null) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.casino_outlined, color: palette.primary, size: 17),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      gameTitle!,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: palette.primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final style = Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    );
                var heading = copy.localized(
                  '有什么规则疑问？',
                  'What would you like to ask?',
                );
                if (copy.isChinese) {
                  final measure = TextPainter(
                    text: TextSpan(text: heading, style: style),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                  )..layout();
                  if (measure.width > constraints.maxWidth) {
                    heading = '有什么\n规则疑问？';
                  }
                  measure.dispose();
                }
                return Text(heading, textAlign: TextAlign.center, style: style);
              },
            ),
            if (!compact) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(
                  copy.localized(
                    '可以从回合流程、术语或具体情境开始。',
                    'Start with turn order, a term, or a situation at the table.',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              LayoutBuilder(
                builder: (context, constraints) {
                  return Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var index = 0; index < prompts.length; index++)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth,
                          ),
                          child: _PromptCard(
                            key: ValueKey('assistant-prompt-$index'),
                            icon: prompts[index].$1,
                            label: prompts[index].$2,
                            onPressed: () => onPrompt(prompts[index].$3),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PromptCard extends StatefulWidget {
  const _PromptCard({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  State<_PromptCard> createState() => _PromptCardState();
}

class _PromptCardState extends State<_PromptCard> {
  bool _highlighted = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final contents = [
      Icon(widget.icon, size: 19, color: palette.primary),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          widget.label,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: palette.textSecondary),
        ),
      ),
    ];
    return AnimatedContainer(
      duration: AppMotion.duration(context),
      curve: AppMotion.curve,
      transform: Matrix4.translationValues(
        0,
        _highlighted && !reduceMotion ? -2 : 0,
        0,
      ),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(999)),
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: BorderSide(
            color: _highlighted
                ? palette.primary.withValues(alpha: .35)
                : palette.textPrimary.withValues(
                    alpha: Theme.of(context).brightness == Brightness.dark
                        ? .14
                        : .09,
                  ),
          ),
        ),
        child: InkWell(
          onTap: widget.onPressed,
          onHover: (value) => setState(() => _highlighted = value),
          onFocusChange: (value) => setState(() => _highlighted = value),
          borderRadius: BorderRadius.circular(999),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: contents),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared across desktop, narrow Web and Android; draft/run ownership stays
/// with the existing page and controller.
class AssistantComposer extends StatefulWidget {
  const AssistantComposer({
    super.key,
    required this.controller,
    required this.textController,
    required this.useGlobalMode,
    required this.onSend,
    this.onMicTap,
    this.desktop = false,
    this.workbench = false,
    this.contextGameTitle,
    this.keyboardVisible,
    this.onConfigureAi,
  });
  final AppController controller;
  final TextEditingController textController;
  final bool useGlobalMode;
  final Future<void> Function() onSend;
  final Future<void> Function()? onMicTap;
  final bool desktop;
  final bool workbench;
  final String? contextGameTitle;
  final bool? keyboardVisible;
  final VoidCallback? onConfigureAi;

  @override
  State<AssistantComposer> createState() => AssistantComposerState();
}

class AssistantComposerState extends State<AssistantComposer>
    with WidgetsBindingObserver {
  late final FocusNode _focus;
  final GlobalKey _launchKey = GlobalKey();
  final GlobalKey _composerBodyKey = GlobalKey();
  final GlobalKey _fieldKey = GlobalKey();
  bool _focused = false;
  bool _pickerOpen = false;
  bool _pickerHeldExpanded = false;
  double _lastKeyboardInset = 0;
  bool _keyboardClosing = false;
  int _sendPulse = 0;
  int _typingPulse = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus = FocusNode(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.enter &&
            !HardwareKeyboard.instance.isShiftPressed &&
            widget.textController.value.composing.isCollapsed) {
          _send();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    )..addListener(_focusChanged);
  }

  void _focusChanged() {
    if (mounted) setState(() => _focused = _focus.hasFocus);
  }

  @override
  void didChangeMetrics() {
    if (mounted) setState(() {});
  }

  void focusDraft() => _focus.requestFocus();

  Future<void> _expandDraft() async {
    final owner = widget.controller.assistantSession;
    final version = owner.selectionVersion;
    await owner.stopDictation();
    if (!mounted ||
        owner != widget.controller.assistantSession ||
        !owner.isCurrent(version)) {
      return;
    }
    final initial = widget.textController.value;
    final edited = await showDialog<TextEditingValue>(
      context: context,
      builder: (_) =>
          _AssistantDraftEditor(initial: initial, copy: widget.controller.copy),
    );
    if (mounted &&
        edited != null &&
        owner == widget.controller.assistantSession &&
        owner.isCurrent(version) &&
        widget.textController.text == initial.text) {
      widget.textController.value = edited;
    }
  }

  void _send() {
    if (widget.textController.text.trim().isNotEmpty &&
        !widget.controller.isSendingForContext(
          useGlobalMode: widget.useGlobalMode,
        )) {
      if (mounted) {
        SkyScene.launch(context, _launchKey.currentContext);
        setState(() => _sendPulse++);
      }
      unawaited(widget.onSend());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final copy = widget.controller.copy;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.textController, widget.controller]),
      builder: (context, _) {
        final String equippedSkin = widget.controller.equippedSkinIdFor(
          SkinSlot.composer,
        );
        final bool fireside =
            equippedSkin == SkinShopCatalog.composerFiresideId;
        final bool frostSnow =
            equippedSkin == SkinShopCatalog.composerFrostSnowId;
        final bool amalfi = equippedSkin == SkinShopCatalog.composerAmalfiId;
        final sky = equippedSkin == SkinShopCatalog.composerSkyId;
        final glass = amalfi || sky;
        final bool decorated = fireside || frostSnow || glass;
        final sending = widget.controller.isSendingForContext(
          useGlobalMode: widget.useGlobalMode,
        );
        final canSend =
            widget.textController.text.trim().isNotEmpty && !sending;
        final listening =
            widget.controller.isListening && widget.onMicTap != null;
        final voiceAction =
            !widget.workbench && widget.onMicTap != null && !canSend;
        final actionIcon = sending || listening
            ? Icons.stop_rounded
            : voiceAction
            ? Icons.mic_none_rounded
            : Icons.arrow_upward_rounded;
        final actionLabel = sending
            ? copy.stopGenerating
            : listening
            ? copy.tapToStop
            : voiceAction
            ? copy.speechReady
            : copy.send;
        final enabled = sending || listening || canSend || voiceAction;
        // Scaffold removes viewInsets from its body's MediaQuery. The view
        // still exposes the IME animation, including its closing frames.
        final view = View.of(context);
        final keyboardInset = (view.viewInsets.bottom / view.devicePixelRatio)
            .clamp(MediaQuery.viewInsetsOf(context).bottom, double.infinity);
        final mobileKeyboard =
            !widget.desktop &&
            !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS) &&
            (widget.keyboardVisible ?? keyboardInset > 0);
        if (keyboardInset != _lastKeyboardInset) {
          _keyboardClosing =
              keyboardInset > 0 && keyboardInset < _lastKeyboardInset;
          _lastKeyboardInset = keyboardInset;
        }
        final showModel =
            glass ||
            widget.workbench ||
            _pickerOpen ||
            (widget.desktop ||
                    kIsWeb ||
                    (defaultTargetPlatform != TargetPlatform.android &&
                        defaultTargetPlatform != TargetPlatform.iOS)
                ? _focused
                : mobileKeyboard);
        return LayoutBuilder(
          builder: (context, constraints) {
            final workbench = widget.workbench;
            final highContrast = MediaQuery.highContrastOf(context);
            final toolSize = workbench ? 36.0 : 48.0;
            final toolColor = fireside
                ? FiresideComposerSurface.toolColor
                : frostSnow
                ? FrostSnowComposerSurface.toolColor
                : sky
                ? SkyComposerSurface.tool
                : glass
                ? AmalfiComposerSurface.toolColor
                : highContrast
                ? palette.textPrimary
                : palette.textSecondary;
            final Color? workbenchPillFill = frostSnow
                ? Colors.white.withValues(alpha: .09)
                : fireside
                ? FiresideComposerSurface.toolColor.withValues(alpha: .09)
                : glass
                ? AmalfiComposerSurface.pillFill
                : null;
            final Color? workbenchPillHover = frostSnow
                ? Colors.white.withValues(alpha: .16)
                : fireside
                ? FiresideComposerSurface.toolColor.withValues(alpha: .16)
                : glass
                ? Colors.white
                : null;
            final bool compactDecorated =
                decorated &&
                FiresideComposerSurface.isCompactViewport(
                  context,
                  availableWidth: constraints.maxWidth,
                );
            final bool wideDecorated = decorated && !compactDecorated;
            final double horizontalPad = wideDecorated
                ? 16
                : compactDecorated
                ? 10
                : 8;
            final double verticalPad = wideDecorated
                ? 12
                : compactDecorated
                ? 8
                : 5;
            final textWidth =
                (constraints.maxWidth -
                        (horizontalPad * 2 + 8) -
                        48 -
                        48 -
                        (showModel ? 48 : 0))
                    .clamp(32.0, double.infinity);
            final textStyle =
                (Theme.of(context).textTheme.bodyLarge ?? const TextStyle())
                    .copyWith(
                      fontSize: workbench
                          ? 15.5
                          : wideDecorated
                          ? 15
                          : 16,
                      height: workbench
                          ? 1.55
                          : wideDecorated
                          ? 1.6
                          : 1.45,
                      color: fireside
                          ? FiresideComposerSurface.textColor
                          : frostSnow
                          ? FrostSnowComposerSurface.textColor
                          : glass
                          ? (sky
                                ? SkyComposerSurface.ink
                                : AmalfiComposerSurface.textColor)
                          : null,
                    );
            final painter = TextPainter(
              text: TextSpan(
                text: widget.textController.text.isEmpty
                    ? ' '
                    : widget.textController.text,
                style: textStyle,
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout(maxWidth: textWidth);
            final expanded =
                glass ||
                wideDecorated ||
                (mobileKeyboard && !_keyboardClosing) ||
                (_pickerOpen && _pickerHeldExpanded) ||
                widget.textController.text.contains('\n') ||
                painter.didExceedMaxLines;
            painter.dispose();
            final fieldWidth = expanded
                ? constraints.maxWidth -
                      (wideDecorated
                          ? 48
                          : compactDecorated
                          ? 36
                          : 34)
                : textWidth;
            final lines = TextPainter(
              text: TextSpan(
                text: '${widget.textController.text} ',
                style: textStyle,
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 5,
            )..layout(maxWidth: fieldWidth.clamp(1.0, double.infinity));
            final measuredFieldHeight = lines.height + 16;
            final availableHeight =
                MediaQuery.sizeOf(context).height -
                keyboardInset -
                MediaQuery.viewPaddingOf(context).vertical;
            final lineHeight = lines.preferredLineHeight;
            final minFieldHeight = lineHeight + 16;
            final maxFieldHeight = math.max(
              minFieldHeight,
              math.min(224.0, availableHeight * .4) - 48 - verticalPad * 2 - 2,
            );
            final visibleLines = math.max(
              1,
              ((maxFieldHeight - 16) / lineHeight).floor(),
            );
            final fieldHeight = workbench
                ? measuredFieldHeight
                : math.min(measuredFieldHeight, visibleLines * lineHeight + 16);
            final canExpandDraft =
                !workbench &&
                (lines.didExceedMaxLines ||
                    measuredFieldHeight > fieldHeight + 1);
            lines.dispose();
            final contentHeight = expanded
                ? fieldHeight + 48
                : (fieldHeight > 48 ? fieldHeight : 48.0);
            final motion = AppMotion.duration(context, AppMotion.content);

            final field = KeyedSubtree(
              key: _fieldKey,
              child: TextField(
                key: const ValueKey('assistant-draft'),
                focusNode: _focus,
                controller: widget.textController,
                onChanged: (text) {
                  if (text.isNotEmpty) _typingPulse++;
                },
                style: textStyle,
                cursorColor: frostSnow
                    ? const Color(0xFFBAE6FD)
                    : fireside
                    ? FiresideComposerSurface.actionColor
                    : glass
                    ? (sky
                          ? SkyComposerSurface.cursor
                          : AmalfiComposerSurface.cursorColor)
                    : null,
                minLines: workbench ? (glass ? 1 : 2) : null,
                maxLines: workbench ? 5 : null,
                expands: !workbench,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  hintText: sky
                      ? copy.localized(
                          '写下今天的好心情或灵感…',
                          'Write down a thought or idea…',
                        )
                      : copy.localized(
                          '询问桌游助手',
                          'Ask the board game assistant',
                        ),
                  hintStyle: decorated
                      ? textStyle.copyWith(
                          color: fireside
                              ? FiresideComposerSurface.hintColor
                              : frostSnow
                              ? FrostSnowComposerSurface.hintColor
                              : (sky
                                    ? SkyComposerSurface.hint
                                    : AmalfiComposerSurface.hintColor),
                        )
                      : null,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                ),
              ),
            );
            Widget glassTool(Widget icon) =>
                glass && !highContrast ? AmalfiGlassTool(child: icon) : icon;
            final contextButton = Builder(
              builder: (buttonContext) => IconButton(
                key: const ValueKey('assistant-context-button'),
                style: IconButton.styleFrom(
                  minimumSize: Size.square(toolSize),
                  maximumSize: Size.square(toolSize),
                  tapTargetSize: workbench
                      ? MaterialTapTargetSize.shrinkWrap
                      : null,
                  padding: EdgeInsets.zero,
                ),
                color: toolColor,
                tooltip: copy.assistantContextTitle,
                onPressed: () => showAssistantContextMenu(
                  buttonContext,
                  widget.controller,
                  useGlobalMode: widget.useGlobalMode,
                ),
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    glassTool(Icon(Icons.add_rounded, size: glass ? 17 : 22)),
                    if (widget.controller.assistantKnowledgeAvailable &&
                        (!widget.useGlobalMode ||
                            widget.controller.globalUseCurrentGameKnowledge))
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: frostSnow
                                ? const Color(0xFFBAE6FD)
                                : glass
                                ? (sky
                                      ? SkyComposerSurface.cursor
                                      : AmalfiComposerSurface.cursorColor)
                                : palette.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
            final skyLabel =
                sky &&
                (workbench || (!canExpandDraft && constraints.maxWidth >= 272));
            final selector = AssistantModelSelector(
              controller: widget.controller,
              enabled: true,
              compact: true,
              iconOnly: !workbench && !skyLabel,
              leading: skyLabel
                  ? const Icon(
                      Icons.cloud_outlined,
                      size: 15,
                      color: SkyComposerSurface.cursor,
                    )
                  : null,
              workbench: workbench || skyLabel,
              workbenchBorder: glass && (workbench || skyLabel)
                  ? AmalfiComposerSurface.pillEdge
                  : null,
              workbenchFill: workbenchPillFill,
              workbenchHover: workbenchPillHover,
              iconColor: decorated || workbench ? toolColor : null,
              useGlobalMode: widget.useGlobalMode,
              onOpenChanged: (open) {
                if (mounted) {
                  setState(() {
                    _pickerHeldExpanded = open && expanded;
                    _pickerOpen = open;
                  });
                }
              },
              onConfigureAi:
                  widget.onConfigureAi ??
                  () => Navigator.of(context).pushNamed('/settings/ai'),
            );
            final model = skyLabel && !workbench
                ? SizedBox(
                    height: 48,
                    width: math.min(
                      160.0,
                      constraints.maxWidth - 2 * horizontalPad - 100,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: selector,
                    ),
                  )
                : selector;
            final insetAction = glass && !workbench;
            final actionDecoration = BoxDecoration(
              color: sky
                  ? (highContrast
                        ? SkyComposerSurface.ink
                        : SkyComposerSurface.cursor)
                  : fireside
                  ? (enabled
                        ? FiresideComposerSurface.actionColor
                        : const Color(0xFFEFDBCB))
                  : frostSnow
                  ? (enabled
                        ? FrostSnowComposerSurface.actionBackground
                        : FrostSnowComposerSurface.disabledActionBackground)
                  : glass
                  ? (enabled
                        ? AmalfiComposerSurface.actionBackground
                        : const Color(0xFFE1EBF2))
                  : (enabled
                        ? palette.textPrimary
                        : palette.disabledBackground),
              gradient: sky && !highContrast
                  ? SkyComposerSurface.action
                  : amalfi && enabled && !highContrast
                  ? AmalfiComposerSurface.actionGradient
                  : !workbench &&
                        fireside &&
                        enabled &&
                        !MediaQuery.highContrastOf(context)
                  ? FiresideComposerSurface.actionGradient
                  : null,
              boxShadow: sky && !highContrast
                  ? SkyComposerSurface.shadows
                  : amalfi && enabled && !highContrast
                  ? AmalfiComposerSurface.actionShadows
                  : !workbench &&
                        (fireside || frostSnow) &&
                        enabled &&
                        !MediaQuery.highContrastOf(context)
                  ? (fireside
                        ? const [
                            BoxShadow(
                              color: Color(0x55F05136),
                              blurRadius: 12,
                              offset: Offset(0, 4),
                            ),
                          ]
                        : FrostSnowComposerSurface.actionShadows)
                  : null,
              borderRadius: BorderRadius.circular(24),
            );
            final actionGlyph = sky && !sending && !listening
                ? SkyActionIcon(pulse: _sendPulse, voice: voiceAction)
                : AnimatedSwitcher(
                    duration: AppMotion.duration(context),
                    child: Icon(
                      actionIcon,
                      key: ValueKey(actionIcon),
                      size: glass ? 18 : 21,
                    ),
                  );
            final canDictate = canSend && widget.onMicTap != null && !listening;
            final action = TooltipTheme(
              key: _launchKey,
              data: TooltipTheme.of(
                context,
              ).copyWith(triggerMode: TooltipTriggerMode.manual),
              child: Semantics(
                onLongPressHint: canDictate
                    ? copy.localized('开始听写', 'Start dictation')
                    : null,
                child: AnimatedContainer(
                  duration: AppMotion.duration(context),
                  decoration: insetAction ? null : actionDecoration,
                  child: IconButton(
                    key: ValueKey(
                      widget.desktop
                          ? 'desktop-composer-send'
                          : 'assistant-composer-send',
                    ),
                    tooltip: actionLabel,
                    onLongPress: canDictate ? widget.onMicTap : null,
                    onPressed: sending
                        ? () => widget.controller.assistantSession.cancel(
                            useGlobalMode: widget.useGlobalMode,
                          )
                        : listening
                        ? widget.onMicTap
                        : canSend
                        ? _send
                        : voiceAction
                        ? widget.onMicTap
                        : null,
                    style: IconButton.styleFrom(
                      foregroundColor: fireside || sky
                          ? Colors.white
                          : frostSnow
                          ? FrostSnowComposerSurface.actionForeground
                          : glass
                          ? (highContrast
                                ? Colors.black
                                : AmalfiComposerSurface.actionForeground)
                          : palette.surface,
                      disabledForegroundColor: fireside
                          ? FiresideComposerSurface.toolColor
                          : frostSnow
                          ? FrostSnowComposerSurface.disabledActionForeground
                          : glass
                          ? (sky
                                ? SkyComposerSurface.hint
                                : AmalfiComposerSurface.hintColor)
                          : palette.disabledForeground,
                      minimumSize: Size.square(toolSize),
                      maximumSize: Size.square(toolSize),
                      tapTargetSize: workbench
                          ? MaterialTapTargetSize.shrinkWrap
                          : null,
                      padding: EdgeInsets.zero,
                    ),
                    icon: insetAction
                        ? AnimatedContainer(
                            duration: AppMotion.duration(context),
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: actionDecoration,
                            child: actionGlyph,
                          )
                        : actionGlyph,
                  ),
                ),
              ),
            );
            final toolbar = Row(
              children: [
                contextButton,
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (glass)
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: model,
                          ),
                        )
                      else
                        Flexible(child: model),
                      if (widget.onMicTap != null) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: listening
                              ? copy.tapToStop
                              : copy.speechReady,
                          onPressed: sending ? null : widget.onMicTap,
                          color: toolColor,
                          style: IconButton.styleFrom(
                            minimumSize: Size.square(toolSize),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                          ),
                          icon: glassTool(
                            Icon(
                              listening
                                  ? Icons.stop_rounded
                                  : Icons.mic_none_rounded,
                              size: glass ? 17 : 19,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      action,
                    ],
                  ),
                ),
              ],
            );
            // Keep the input and picker in the same slots during keyboard and
            // line-count transitions. Reparenting the EditableText between a
            // Row and Column tears down focus/input state and moves the popup.
            final composer = KeyedSubtree(
              key: _composerBodyKey,
              child: AnimatedContainer(
                key: ValueKey(
                  widget.desktop
                      ? 'desktop-composer-box'
                      : 'assistant-composer-box',
                ),
                duration: motion,
                curve: AppMotion.curve,
                height: workbench
                    ? null
                    : contentHeight +
                          (wideDecorated
                              ? 24
                              : compactDecorated
                              ? 16
                              : 12),
                padding: workbench
                    ? (decorated
                          ? (glass
                                ? const EdgeInsets.fromLTRB(18, 9, 20, 13)
                                : const EdgeInsets.fromLTRB(16, 11, 16, 11))
                          : const EdgeInsets.fromLTRB(12, 8, 12, 9))
                    : EdgeInsets.symmetric(
                        horizontal: horizontalPad,
                        vertical: verticalPad,
                      ),
                decoration: decorated
                    ? null
                    : BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(
                          workbench
                              ? 18
                              : expanded
                              ? 24
                              : 28,
                        ),
                        border: Border.all(
                          color: workbench
                              ? (_focused ? palette.focusRing : palette.outline)
                              : Theme.of(context).brightness == Brightness.dark
                              ? Colors.white.withValues(
                                  alpha: _focused ? .2 : .1,
                                )
                              : palette.textPrimary.withValues(
                                  alpha: _focused ? .16 : .085,
                                ),
                        ),
                        boxShadow: [
                          if (workbench && _focused)
                            BoxShadow(
                              color: palette.focusRing.withValues(alpha: .08),
                              spreadRadius: 2,
                            ),
                          BoxShadow(
                            color: palette.shadow.withValues(
                              alpha:
                                  Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? (_focused ? .4 : .3)
                                  : (_focused ? .09 : .06),
                            ),
                            blurRadius: workbench
                                ? 10
                                : _focused
                                ? 24
                                : 20,
                            offset: Offset(0, workbench ? 3 : 6),
                          ),
                        ],
                      ),
                child: workbench
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          field,
                          if (glass) SizedBox(height: sky ? 12 : 4),
                          toolbar,
                        ],
                      )
                    : Stack(
                        clipBehavior: decorated ? Clip.none : Clip.hardEdge,
                        children: [
                          AnimatedPositioned(
                            duration: motion,
                            curve: AppMotion.curve,
                            left: expanded ? 8 : 48,
                            right: expanded ? 8 : (showModel ? 96 : 48),
                            top: 0,
                            height: expanded ? fieldHeight : contentHeight,
                            child: Align(
                              alignment: expanded
                                  ? Alignment.topLeft
                                  : Alignment.centerLeft,
                              child: field,
                            ),
                          ),
                          AnimatedPositioned(
                            duration: motion,
                            curve: AppMotion.curve,
                            left: 0,
                            bottom: expanded ? 0 : (contentHeight - 48) / 2,
                            child: contextButton,
                          ),
                          if (canExpandDraft)
                            Positioned(
                              left: wideDecorated || glass ? 104 : 48,
                              bottom: 0,
                              child: IconButton(
                                key: const ValueKey('assistant-expand-draft'),
                                tooltip: copy.localized(
                                  '展开编辑',
                                  'Expand editor',
                                ),
                                onPressed: _expandDraft,
                                style: IconButton.styleFrom(
                                  minimumSize: const Size.square(48),
                                  padding: EdgeInsets.zero,
                                ),
                                color: toolColor,
                                icon: const Icon(
                                  Icons.open_in_full_rounded,
                                  size: 19,
                                ),
                              ),
                            ),
                          AnimatedPositioned(
                            duration: motion,
                            curve: AppMotion.curve,
                            left: wideDecorated || glass ? 48 : null,
                            right: wideDecorated || glass ? null : 48,
                            bottom: expanded ? 0 : (contentHeight - 48) / 2,
                            child: ExcludeFocus(
                              excluding: !showModel,
                              child: ExcludeSemantics(
                                excluding: !showModel,
                                child: IgnorePointer(
                                  ignoring: !showModel,
                                  child: AnimatedOpacity(
                                    opacity: showModel ? 1 : 0,
                                    duration: AppMotion.duration(
                                      context,
                                      AppMotion.feedback,
                                    ),
                                    child: Offstage(
                                      offstage: !showModel,
                                      child: model,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          AnimatedPositioned(
                            duration: motion,
                            curve: AppMotion.curve,
                            right: 0,
                            bottom: expanded ? 0 : (contentHeight - 48) / 2,
                            child: action,
                          ),
                        ],
                      ),
              ),
            );
            final bool keyboardOpen =
                mobileKeyboard || (widget.keyboardVisible ?? keyboardInset > 0);
            // Keep the same editable child mounted even when a browser resize
            // changes whether the equipped skin is available at this width.
            return TextFieldTapRegion(
              child: fireside
                  ? Padding(
                      padding: EdgeInsets.only(
                        bottom: compactDecorated ? 0 : 12,
                      ),
                      child: FiresideComposerSurface(
                        typingPulse: _typingPulse,
                        focused: _focused,
                        sendPulse: _sendPulse,
                        compact: compactDecorated,
                        capsule: compactDecorated && !expanded,
                        suppressAtmosphere: listening,
                        emberHeight: compactDecorated
                            ? (keyboardOpen ? 44.0 : 68.0)
                            : null,
                        child: composer,
                      ),
                    )
                  : frostSnow
                  ? Padding(
                      padding: EdgeInsets.only(
                        bottom: compactDecorated ? 0 : 4,
                      ),
                      child: FrostSnowComposerSurface(
                        focused: _focused,
                        sendPulse: _sendPulse,
                        compact: compactDecorated,
                        capsule: compactDecorated && !expanded,
                        suppressCurtain: listening,
                        curtainHeight: compactDecorated
                            ? (keyboardOpen ? 44.0 : 64.0)
                            : null,
                        child: composer,
                      ),
                    )
                  : sky
                  ? SkyComposerSurface(
                      typingPulse: _typingPulse,
                      focused: _focused,
                      sendPulse: _sendPulse,
                      recording: listening,
                      child: composer,
                    )
                  : amalfi
                  ? Padding(
                      padding: EdgeInsets.only(
                        bottom: compactDecorated ? 0 : 12,
                      ),
                      child: AmalfiComposerSurface(
                        typingPulse: _typingPulse,
                        focused: _focused,
                        sendPulse: _sendPulse,
                        compact: compactDecorated,
                        keyboardOpen: keyboardOpen || keyboardInset > 0,
                        child: composer,
                      ),
                    )
                  : composer,
            );
          },
        );
      },
    );
  }
}
