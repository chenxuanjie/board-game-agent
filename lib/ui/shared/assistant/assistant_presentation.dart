import 'dart:async';
import 'dart:math' as math;

import 'package:app_ai_assistant/app_ai_assistant.dart' as shared;
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/state/ai_run_provider.dart';
import '../../../features/assistant/state/assistant_session_provider.dart';
import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/assistant/state/voice_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import '../../../features/skins/models/skin_shop_models.dart';
import '../../../features/skins/state/skin_shop_provider.dart';
import 'amalfi_composer_surface.dart';
import 'assistant_context_menu.dart';
import 'assistant_theme.dart';
import 'fireside_composer_surface.dart';
import 'frost_snow_composer_surface.dart';
import 'model_selector.dart';
import 'sky_scene.dart';

export 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantChatLayout,
        AssistantChatFrame,
        AssistantChatBody,
        AssistantConversationTransition,
        AssistantMessageEntrance;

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
    return shared.AssistantWelcome(
      appearance: palette.assistantAppearance,
      copy: copy.assistantCopy,
      contextLabel: gameTitle,
      contextIcon: Icons.casino_outlined,
      narrowHeading: copy.isChinese ? '有什么\n规则疑问？' : null,
      compact: compact,
      onPrompt: onPrompt,
      promptConstraints: const BoxConstraints(minHeight: 48),
      options: shared.AssistantPageOptions(
        heading: copy.localized('有什么规则疑问？', 'What would you like to ask?'),
        subtitle: copy.localized(
          '可以从回合流程、术语或具体情境开始。',
          'Start with turn order, a term, or a situation at the table.',
        ),
        prompts: [
          shared.AssistantPrompt(
            Icons.format_list_numbered_rounded,
            copy.localized('回合流程', 'Turn order'),
            copy.localized('帮我梳理一遍回合流程', 'Walk me through the turn order'),
          ),
          shared.AssistantPrompt(
            Icons.menu_book_outlined,
            copy.localized('术语解释', 'Terms'),
            copy.quickPromptTerm,
          ),
          shared.AssistantPrompt(
            Icons.forum_outlined,
            copy.localized('规则争议', 'Rulings'),
            copy.localized('我有一个规则争议，帮我看看', 'Help me resolve a rules question'),
          ),
        ],
      ),
    );
  }
}

/// Shared across desktop, narrow Web and Android; draft/run ownership stays
/// with the existing page and controller.
class AssistantComposer extends StatefulWidget {
  const AssistantComposer({
    super.key,
    required this.textController,
    required this.useGlobalMode,
    required this.onSend,
    this.onMicTap,
    this.desktop = false,
    this.workbench = false,
    this.contextGameTitle,
    this.keyboardVisible,
    this.onConfigureAi,
    this.onArrowUpWhenEmpty,
  });

  final TextEditingController textController;
  final bool useGlobalMode;
  final Future<void> Function() onSend;
  final Future<void> Function()? onMicTap;
  final bool desktop;
  final bool workbench;
  final String? contextGameTitle;
  final bool? keyboardVisible;
  final VoidCallback? onConfigureAi;
  final VoidCallback? onArrowUpWhenEmpty;

  @override
  State<AssistantComposer> createState() => AssistantComposerState();
}

class AssistantComposerState
    extends shared.AssistantInputState<AssistantComposer> {
  ProviderContainer get providers =>
      ProviderScope.containerOf(context, listen: false);
  @override
  TextEditingController get draftController => widget.textController;
  @override
  VoidCallback? get onArrowUpWhenEmpty => widget.onArrowUpWhenEmpty;
  final GlobalKey _launchKey = GlobalKey();
  final GlobalKey _composerBodyKey = GlobalKey();
  bool _pickerOpen = false;
  bool _pickerHeldExpanded = false;
  int _sendPulse = 0;
  int _typingPulse = 0;

  Future<void> _expandDraft() async {
    final owner = providers.read(assistantSessionProvider);
    final version = owner.selectionVersion;
    await owner.stopDictation();
    if (!mounted ||
        owner != providers.read(assistantSessionProvider) ||
        !owner.isCurrent(version)) {
      return;
    }
    final copy = providers.read(appSettingsProvider.notifier).copy;
    await expandEditor(
      stillCurrent: () =>
          owner == providers.read(assistantSessionProvider) &&
          owner.isCurrent(version),
      cancel: copy.localized('取消', 'Cancel'),
      title: copy.localized('编辑问题', 'Edit question'),
      done: copy.localized('完成', 'Done'),
      send: copy.send,
      copy: copy.assistantCopy,
      onSendExpanded: (_) => submitDraft(),
    );
  }

  @override
  void submitDraft() {
    if (!providers.read(voiceControllerProvider).isListening &&
        widget.textController.text.trim().isNotEmpty &&
        !providers
            .read(aiRunControllerProvider)
            .isSendingForContext(useGlobalMode: widget.useGlobalMode)) {
      if (mounted) {
        SkyScene.launch(context, _launchKey.currentContext);
        setState(() => _sendPulse++);
      }
      unawaited(widget.onSend());
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final copy = providers.read(appSettingsProvider.notifier).copy;
    return ListenableBuilder(
      listenable: widget.textController,
      builder: (context, _) => Consumer(
        builder: (context, ref, _) {
          ref.watch(voiceControllerProvider);
          ref.watch(aiRunControllerProvider);
          ref.watch(conversationListProvider);
          final equippedSkin = ref.watch(
            skinShopProvider.select((s) => s.equippedIdFor(SkinSlot.composer)),
          );
          final bool fireside =
              equippedSkin == SkinShopCatalog.composerFiresideId;
          final bool frostSnow =
              equippedSkin == SkinShopCatalog.composerFrostSnowId;
          final bool amalfi = equippedSkin == SkinShopCatalog.composerAmalfiId;
          final sky = equippedSkin == SkinShopCatalog.composerSkyId;
          final glass = amalfi || sky;
          final bool decorated = fireside || frostSnow || glass;
          final sending = providers
              .read(aiRunControllerProvider)
              .isSendingForContext(useGlobalMode: widget.useGlobalMode);
          final stopping = providers
              .read(aiRunControllerProvider)
              .isStoppingForContext(useGlobalMode: widget.useGlobalMode);
          final listening =
              providers.read(voiceControllerProvider).isListening &&
              widget.onMicTap != null;
          final spec = shared.AssistantComposerActionSpec(
            desktop: widget.desktop,
            hasMic: widget.onMicTap != null,
            hasText: widget.textController.text.trim().isNotEmpty,
            sending: sending,
            listening: listening,
          );
          final canSend = spec.canSend;
          final voiceAction = spec.voiceAction;
          final actionIcon = spec.actionIcon;
          final actionLabel = sending
              ? (stopping
                    ? copy.localized('正在停止', 'Stopping')
                    : copy.stopGenerating)
              : spec.stopRecording
              ? copy.tapToStop
              : voiceAction
              ? copy.speechReady
              : copy.send;
          final enabled = spec.actionEnabled && !(sending && stopping);
          // Scaffold removes viewInsets from its body's MediaQuery. The view
          // still exposes the IME animation, including its closing frames.
          final keyboardInset = keyboardHeight(context);
          final mobileKeyboard =
              !widget.desktop &&
              !kIsWeb &&
              (defaultTargetPlatform == TargetPlatform.android ||
                  defaultTargetPlatform == TargetPlatform.iOS) &&
              (widget.keyboardVisible ?? keyboardInset > 0);
          final showModel =
              glass ||
              widget.workbench ||
              _pickerOpen ||
              (widget.desktop ||
                      kIsWeb ||
                      (defaultTargetPlatform != TargetPlatform.android &&
                          defaultTargetPlatform != TargetPlatform.iOS)
                  ? focused
                  : true);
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
              // Focus may reveal a picker, but must not reflow a compact draft.
              final reserveModel =
                  showModel ||
                  (!workbench &&
                      (widget.desktop ||
                          kIsWeb ||
                          (defaultTargetPlatform != TargetPlatform.android &&
                              defaultTargetPlatform != TargetPlatform.iOS)));
              final textWidth =
                  (constraints.maxWidth -
                          (horizontalPad * 2 + 8) -
                          48 -
                          48 -
                          (reserveModel ? 48 : 0))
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
              final layout = measureDraft(
                textStyle: textStyle,
                textWidth: textWidth,
                keyboardInset: keyboardInset,
                forceExpanded:
                    glass ||
                    wideDecorated ||
                    (mobileKeyboard && !keyboardClosing) ||
                    (_pickerOpen && _pickerHeldExpanded),
                expandedWidth:
                    constraints.maxWidth -
                    (wideDecorated
                        ? 48
                        : compactDecorated
                        ? 36
                        : 34),
                desktop: workbench,
                verticalPadding: verticalPad,
              );
              final expanded = layout.expanded;
              final fieldHeight = layout.fieldHeight;
              final contentHeight = layout.contentHeight;
              final canExpandDraft = !listening && layout.canExpandDraft;
              final motion = AppMotion.duration(context, AppMotion.content);

              final field = buildDraftField(
                desktop: workbench,
                minLines: glass ? 1 : 2,
                onChanged: (text) {
                  if (text.isNotEmpty) _typingPulse++;
                },
                textStyle: textStyle,
                cursorColor: frostSnow
                    ? const Color(0xFFBAE6FD)
                    : fireside
                    ? FiresideComposerSurface.actionColor
                    : glass
                    ? (sky
                          ? SkyComposerSurface.cursor
                          : AmalfiComposerSurface.cursorColor)
                    : null,
                hintText: (widget.contextGameTitle?.trim().isNotEmpty ?? false)
                    ? copy.localized(
                        '询问《${widget.contextGameTitle!.trim()}》规则…',
                        'Ask about ${widget.contextGameTitle!.trim()} rules…',
                      )
                    : copy.localized('询问桌游助手', 'Ask the board game assistant'),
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
              );
              Widget glassTool(Widget icon) =>
                  glass && !highContrast ? AmalfiGlassTool(child: icon) : icon;
              final knowledgeOnly = !providers
                  .read(conversationListProvider)
                  .allowSmartSupplement(useGlobalMode: widget.useGlobalMode);
              final showKnowledgeLabel =
                  knowledgeOnly && workbench && constraints.maxWidth >= 360;
              final knowledgeLabel = Builder(
                builder: (anchor) => TextButton.icon(
                  key: const ValueKey('assistant-knowledge-mode'),
                  onPressed: () => showBoardAnswerSettings(
                    anchor,
                    draftController: draftController,
                    useGlobalMode: widget.useGlobalMode,
                  ),
                  icon: Icon(
                    Icons.menu_book_outlined,
                    size: 14,
                    color: toolColor,
                  ),
                  label: Text(
                    copy.modeLabel(
                      providers
                          .read(conversationListProvider)
                          .chatAnswerMode(useGlobalMode: widget.useGlobalMode)
                          .code,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: toolColor,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size(0, toolSize),
                  ),
                ),
              );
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
                  tooltip: knowledgeOnly
                      ? copy.modeLabel(
                          providers
                              .read(conversationListProvider)
                              .chatAnswerMode(
                                useGlobalMode: widget.useGlobalMode,
                              )
                              .code,
                        )
                      : copy.assistantContextTitle,
                  onPressed: () => showBoardAnswerSettings(
                    buttonContext,
                    draftController: draftController,
                    useGlobalMode: widget.useGlobalMode,
                  ),
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      glassTool(
                        Icon(
                          knowledgeOnly && !showKnowledgeLabel
                              ? Icons.menu_book_outlined
                              : Icons.add_rounded,
                          size: glass ? 17 : 22,
                        ),
                      ),
                      if (providers
                              .read(conversationListProvider)
                              .assistantKnowledgeAvailable &&
                          (!widget.useGlobalMode ||
                              providers
                                  .read(conversationListProvider)
                                  .globalUseCurrentGameKnowledge))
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
                  (workbench ||
                      (!canExpandDraft && constraints.maxWidth >= 272));
              final showMobileModelLabel =
                  !workbench &&
                  !skyLabel &&
                  expanded &&
                  !canExpandDraft &&
                  constraints.maxWidth >= 280;
              final selector = AssistantModelSelector(
                enabled: true,
                compact: true,
                iconOnly: !workbench && !skyLabel && !showMobileModelLabel,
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
              final model = (skyLabel || showMobileModelLabel) && !workbench
                  ? SizedBox(
                      height: 48,
                      width: math.min(
                        160.0,
                        math.max(
                          48.0,
                          constraints.maxWidth - 2 * horizontalPad - 104,
                        ),
                      ),
                      child: Align(
                        alignment: wideDecorated || glass
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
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
              final canDictate = spec.canLongPressDictate;
              final Color actionForeground = fireside || sky
                  ? Colors.white
                  : frostSnow
                  ? FrostSnowComposerSurface.actionForeground
                  : glass
                  ? (highContrast
                        ? Colors.black
                        : AmalfiComposerSurface.actionForeground)
                  : palette.surface;
              final Widget baseActionGlyph = sending && stopping
                  ? SizedBox(
                      key: const ValueKey('assistant-stopping-spinner'),
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          actionForeground.withValues(alpha: 0.78),
                        ),
                      ),
                    )
                  : sky && !sending && !listening
                  ? SkyActionIcon(pulse: _sendPulse, voice: voiceAction)
                  : AnimatedSwitcher(
                      duration: AppMotion.duration(context),
                      child: Icon(
                        actionIcon,
                        key: ValueKey(actionIcon),
                        size: glass ? 18 : 21,
                      ),
                    );
              final Widget actionGlyph = canDictate && !sending && !listening
                  ? Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.center,
                      children: [
                        baseActionGlyph,
                        Positioned(
                          right: -5,
                          bottom: -4,
                          child: Icon(
                            Icons.mic_none_rounded,
                            size: 10,
                            color: actionForeground.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    )
                  : baseActionGlyph;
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
                          ? (stopping
                                ? null
                                : () => providers
                                      .read(assistantSessionProvider)
                                      .cancel(
                                        useGlobalMode: widget.useGlobalMode,
                                      ))
                          : spec.stopRecording
                          ? widget.onMicTap
                          : canSend
                          ? submitDraft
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
                  if (showKnowledgeLabel) knowledgeLabel,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (canExpandDraft)
                          IconButton(
                            key: const ValueKey('assistant-expand-draft'),
                            tooltip: copy.localized('展开编辑', 'Expand editor'),
                            onPressed: _expandDraft,
                            icon: Icon(
                              Icons.open_in_full_rounded,
                              size: 19,
                              color: toolColor,
                            ),
                          ),
                        Flexible(child: model),
                        if (spec.separateMic) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            key: const ValueKey('assistant-desktop-microphone'),
                            tooltip: listening
                                ? copy.tapToStop
                                : copy.speechReady,
                            onPressed: sending ? null : widget.onMicTap,
                            color: listening && !sending
                                ? palette.primary
                                : toolColor,
                            style: IconButton.styleFrom(
                              minimumSize: Size.square(toolSize),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.zero,
                            ),
                            icon: glassTool(
                              Icon(
                                listening && !sending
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
                            (knowledgeOnly ? toolSize : 0) +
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
                                ? (focused
                                      ? palette.focusRing
                                      : palette.outline)
                                : Theme.of(context).brightness ==
                                      Brightness.dark
                                ? Colors.white.withValues(
                                    alpha: focused ? .2 : .1,
                                  )
                                : palette.textPrimary.withValues(
                                    alpha: focused ? .16 : .085,
                                  ),
                          ),
                          boxShadow: [
                            if (workbench && focused)
                              BoxShadow(
                                color: palette.focusRing.withValues(alpha: .08),
                                spreadRadius: 2,
                              ),
                            BoxShadow(
                              color: palette.shadow.withValues(
                                alpha:
                                    Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? (focused ? .4 : .3)
                                    : (focused ? .09 : .06),
                              ),
                              blurRadius: workbench
                                  ? 10
                                  : focused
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
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (knowledgeOnly) knowledgeLabel,
                            Expanded(
                              child: Stack(
                                clipBehavior: decorated
                                    ? Clip.none
                                    : Clip.hardEdge,
                                children: [
                                  AnimatedPositioned(
                                    duration: motion,
                                    curve: AppMotion.curve,
                                    left: expanded ? 8 : 48,
                                    right: expanded
                                        ? 8
                                        : (reserveModel ? 96 : 48),
                                    top: 0,
                                    height: expanded
                                        ? fieldHeight
                                        : contentHeight,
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
                                    bottom: expanded
                                        ? 0
                                        : (contentHeight - 48) / 2,
                                    child: contextButton,
                                  ),
                                  if (canExpandDraft)
                                    Positioned(
                                      left: wideDecorated || glass ? 104 : 48,
                                      bottom: 0,
                                      child: IconButton(
                                        key: const ValueKey(
                                          'assistant-expand-draft',
                                        ),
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
                                    bottom: expanded
                                        ? 0
                                        : (contentHeight - 48) / 2,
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
                                    bottom: expanded
                                        ? 0
                                        : (contentHeight - 48) / 2,
                                    child: action,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
              );
              final bool keyboardOpen =
                  mobileKeyboard ||
                  (widget.keyboardVisible ?? keyboardInset > 0);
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
                          focused: focused,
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
                          focused: focused,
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
                        focused: focused,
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
                          focused: focused,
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
      ),
    );
  }
}
