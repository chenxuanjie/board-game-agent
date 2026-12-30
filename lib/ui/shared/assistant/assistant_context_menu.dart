import 'package:app_ai_assistant/app_ai_assistant.dart' as shared;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/app_copy.dart';
import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/models/ai_answer_mode.dart';
import '../../../features/assistant/services/game_expansions.dart';
import '../../../features/assistant/state/ai_config_provider.dart';
import '../../../features/assistant/state/ai_run_provider.dart';
import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/games/models/game_info.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import 'assistant_theme.dart';

Future<void> showBoardAnswerSettings(
  BuildContext anchor, {
  required bool useGlobalMode,
  required TextEditingController draftController,
}) async {
  final container = ProviderScope.containerOf(anchor, listen: false);
  final copy = container.read(appSettingsProvider.notifier).copy;
  final history = container.read(conversationListProvider);
  final run = container.read(aiRunControllerProvider);
  final generalSearch =
      useGlobalMode &&
      container.read(aiConfigProvider.notifier).aiApiConfig.accountService;
  final available = history.assistantKnowledgeAvailable;
  final reason = available ? null : copy.assistantKnowledgeUnavailable;
  String mode() => container
      .read(conversationListProvider)
      .chatAnswerMode(useGlobalMode: useGlobalMode)
      .code;
  final game = useGlobalMode ? history.selectedGame : history.assistantGame;
  final bool hasExpansions =
      game.expansions.isNotEmpty &&
      history.hasRuleContext(useGlobalMode: useGlobalMode);
  final bool isRunning = run.isSendingForContext(useGlobalMode: useGlobalMode);

  bool openExpansionsAfterClose = false;
  if (!anchor.mounted) return;
  final palette = AppPalette.of(anchor);
  await shared.showAssistantContextMenu(
    anchor,
    copy: copy.assistantCopy,
    heading: copy.assistantContextTitle,
    appearance: palette.assistantAppearance,
    options: shared.AssistantPageOptions(
      answerModes: [
        shared.AssistantOption(
          'official_only',
          copy.officialOnlyLabel,
          icon: Icons.verified_outlined,
          enabled: available,
          disabledReason: reason,
          description: copy.localized(
            '只查官方规则书、勘误和 FAQ',
            'Use official rules, errata and FAQs',
          ),
        ),
        shared.AssistantOption(
          'library_all',
          copy.knowledgeOnlyLabel,
          key: const ValueKey('assistant-context-knowledge'),
          icon: Icons.menu_book_outlined,
          enabled: available,
          description:
              reason ??
              copy.localized(
                '也参考设计师裁定和社区解释',
                'Include designer and community rulings',
              ),
          disabledReason: reason,
        ),
        shared.AssistantOption(
          'smart_supplement',
          copy.smartSupplementLabel,
          key: const ValueKey('assistant-context-smart'),
          icon: Icons.auto_awesome_outlined,
          description: generalSearch
              ? copy.localized(
                  '按需联网搜索，选择桌游后仍可搜索其他话题',
                  'Search the web on any topic, even with a game selected',
                )
              : copy.localized(
                  '资料不足或有争议时联网核实',
                  'Check online for gaps and disputes',
                ),
        ),
      ],
      contextSwitch: useGlobalMode
          ? shared.AssistantOption(
              'current',
              copy.localized('当前桌游资料', 'Current game context'),
              key: const ValueKey('assistant-context-current-game'),
              description: copy.localized('参考所选桌游', 'Use the selected game'),
              enabled: available,
              disabledReason: reason,
            )
          : null,
    ),
    extraSections: [
      if (generalSearch && mode() == 'smart_supplement')
        Builder(
          builder: (menuContext) => ListTile(
            key: const ValueKey('assistant-context-web-search'),
            dense: true,
            leading: const Icon(Icons.language_rounded, size: 20),
            title: Text(copy.localized('本轮联网搜索', 'Search the web this turn')),
            enabled: !isRunning,
            onTap: () {
              final prefix = copy.localized(
                webSearchPrefixZh,
                webSearchPrefixEn,
              );
              final text = draftController.text;
              if (!text.startsWith(webSearchPrefixZh) &&
                  !text.startsWith(webSearchPrefixEn)) {
                final next = '$prefix$text';
                draftController.value = TextEditingValue(
                  text: next,
                  selection: TextSelection.collapsed(offset: next.length),
                );
              }
              Navigator.of(menuContext).pop();
            },
          ),
        ),
      if (hasExpansions)
        Builder(
          builder: (BuildContext menuContext) => ListTile(
            key: const ValueKey('assistant-context-expansions'),
            dense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 2,
            ),
            minVerticalPadding: 8,
            leading: Icon(
              Icons.extension_outlined,
              size: 20,
              color: isRunning
                  ? palette.disabledForeground
                  : palette.textPrimary,
            ),
            title: Text(
              copy.localized('当前对局扩展', 'Expansions in play'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: isRunning
                    ? palette.disabledForeground
                    : palette.textPrimary,
              ),
            ),
            subtitle: Text(
              isRunning
                  ? copy.localized(
                      '回答生成中，暂不可调整扩展',
                      'Finish generating before changing expansions',
                    )
                  : copy.localized(
                      '选择本局启用的 ${game.expansions.length} 个可选扩展',
                      'Choose from ${game.expansions.length} optional expansions',
                    ),
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: isRunning
                  ? palette.disabledForeground
                  : palette.textSecondary,
            ),
            enabled: !isRunning,
            onTap: () {
              openExpansionsAfterClose = true;
              Navigator.of(menuContext).pop();
            },
          ),
        ),
    ],
    selection: (
      model: null,
      mode: mode(),
      useContext: container
          .read(conversationListProvider)
          .globalUseCurrentGameKnowledge,
    ),
    readSelection: () => (
      model: null,
      mode: mode(),
      useContext: container
          .read(conversationListProvider)
          .globalUseCurrentGameKnowledge,
    ),
    isRunning: isRunning,
    onMode: (id) => container
        .read(conversationListProvider)
        .setAnswerMode(
          AiAnswerMode.values.firstWhere((value) => value.code == id),
          useGlobalMode: useGlobalMode,
        ),
    onContext: container
        .read(conversationListProvider)
        .setGlobalUseCurrentGameKnowledge,
  );

  if (!openExpansionsAfterClose || !anchor.mounted) return;
  await _openExpansionsDialog(
    anchor,
    container: container,
    game: game,
    useGlobalMode: useGlobalMode,
    copy: copy,
  );
}

Future<void> _openExpansionsDialog(
  BuildContext anchor, {
  required ProviderContainer container,
  required GameInfo game,
  required bool useGlobalMode,
  required AppCopy copy,
}) async {
  final history = container.read(conversationListProvider);
  final run = container.read(aiRunControllerProvider);
  String conversation() => history.providerConversationId(
    history.conversationIdForContext(useGlobalMode: useGlobalMode),
  );
  final String id = conversation();
  final GameExpansions config = GameExpansions(game, id);
  bool current() =>
      anchor.mounted &&
      conversation() == id &&
      (useGlobalMode ? history.selectedGame : history.assistantGame).id ==
          game.id &&
      !run.isSendingForContext(useGlobalMode: useGlobalMode);

  final bool? saved = await showDialog<bool>(
    context: anchor,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) => _ExpansionsDialog(
      game: game,
      config: config,
      copy: copy,
      isCurrent: current,
    ),
  );
  if (saved == true && anchor.mounted) {
    ScaffoldMessenger.of(anchor)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            copy.localized('已保存当前对局扩展', 'Saved expansions for this chat'),
          ),
        ),
      );
  }
}

class _ExpansionsDialog extends StatefulWidget {
  const _ExpansionsDialog({
    required this.game,
    required this.config,
    required this.copy,
    required this.isCurrent,
  });

  final GameInfo game;
  final GameExpansions config;
  final AppCopy copy;
  final bool Function() isCurrent;

  @override
  State<_ExpansionsDialog> createState() => _ExpansionsDialogState();
}

class _ExpansionsDialogState extends State<_ExpansionsDialog> {
  bool _loading = true;
  bool _saving = false;
  String? _loadError;
  String? _saveError;
  int _version = 0;
  final Set<String> _picked = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final snapshot = await widget.config.load();
      if (!mounted) return;
      if (!widget.isCurrent()) {
        Navigator.of(context).pop(false);
        return;
      }
      setState(() {
        _version = snapshot.version;
        _picked
          ..clear()
          ..addAll(snapshot.ids);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = widget.copy.localized(
          '加载扩展配置失败，请重试。',
          'Could not load expansion settings. Try again.',
        );
      });
    }
  }

  String _formatReceiptError(Object? code) {
    final String raw = (code ?? '').toString().trim();
    if (raw.isEmpty) {
      return widget.copy.localized(
        '保存失败，请重新检查本局配置。',
        'Could not save. Check this game’s settings.',
      );
    }
    return widget.copy.localized(
      '保存失败（$raw），请重试。',
      'Could not save ($raw). Try again.',
    );
  }

  Future<void> _save(List<String> resolved) async {
    if (_saving) return;
    if (!widget.isCurrent()) {
      setState(() {
        _saveError = widget.copy.localized(
          '当前会话已变更或正在生成回答，暂不可保存。',
          'The chat changed or is generating; cannot save right now.',
        );
      });
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final receipt = await widget.config.save({
        'edition_id': widget.game.id,
        'session_id': widget.config.session,
        'configuration_version': _version,
        'enabled_expansion_ids': resolved,
      }, current: widget.isCurrent);
      if (!mounted) return;
      if (receipt['status'] != 'succeeded') {
        setState(() {
          _saving = false;
          _saveError = _formatReceiptError(receipt['code']);
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = _formatReceiptError(null);
      });
    }
  }

  String _subtitleFor(GameExpansion item, Map<String, String> titles, bool zh) {
    String labels(Iterable<String> ids) =>
        ids.map((String i) => titles[i] ?? i).join(zh ? '、' : ', ');
    final List<String> lines = <String>[
      if (item.requires.isNotEmpty)
        widget.copy.localized('依赖：', 'Requires: ') + labels(item.requires),
      if (item.incompatible.isNotEmpty)
        widget.copy.localized('互斥：', 'Incompatible with: ') +
            labels(item.incompatible),
    ];
    final Set<String> seenRefs = <String>{};
    for (final Object? list in item.references.values) {
      if (list is! List) continue;
      for (final Object? row in list) {
        if (row is! Map) continue;
        final Object? evidence = row['evidence'];
        if (evidence is! Map) continue;
        final String? title = (evidence['title'] as String?)?.trim();
        final Object? page = evidence['page_start'];
        final List<String> parts = <String>[
          if (title != null && title.isNotEmpty) title,
          if (page is int && page > 0)
            widget.copy.localized('第 $page 页', 'p. $page'),
        ];
        final String summary = parts.join(' · ');
        if (summary.isNotEmpty && seenRefs.add(summary)) {
          lines.add(summary);
        }
      }
    }
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final AppCopy copy = widget.copy;
    final AppPalette palette = AppPalette.of(context);
    final bool zh = copy.isChinese;
    final Map<String, String> titles = <String, String>{
      for (final e in widget.game.expansions) e.id: e.title(zh),
    };
    String labels(Iterable<String> ids) =>
        ids.map((String i) => titles[i] ?? i).join(zh ? '、' : ', ');

    List<String>? resolved;
    String? problem;
    if (!_loading && _loadError == null) {
      try {
        resolved = widget.config.resolve(_picked);
      } on FormatException catch (e) {
        problem = e.source is List
            ? '${copy.localized('互斥，无法同时启用', 'Incompatible')} · ${labels(List<String>.from(e.source as List))}'
            : copy.localized('扩展不可用', 'Unavailable expansion');
      }
    }
    final Iterable<String>? added = resolved?.where(
      (String id) => !_picked.contains(id),
    );

    return AlertDialog(
      scrollable: true,
      title: Text(copy.localized('当前对局扩展', 'Expansions in play')),
      content: _loading
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Text(copy.localized('正在加载扩展…', 'Loading expansions…')),
                ],
              ),
            )
          : _loadError != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(_loadError!, style: TextStyle(color: palette.error)),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final item in widget.game.expansions)
                  Builder(
                    builder: (BuildContext _) {
                      final String subtitle = _subtitleFor(item, titles, zh);
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.title(zh)),
                        value: _picked.contains(item.id),
                        subtitle: subtitle.isEmpty ? null : Text(subtitle),
                        onChanged: _saving
                            ? null
                            : (bool? value) => setState(() {
                                _saveError = null;
                                if (value == true) {
                                  _picked.add(item.id);
                                } else {
                                  _picked.remove(item.id);
                                }
                              }),
                      );
                    },
                  ),
                if (added != null && added.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      copy.localized('将自动加入依赖：', 'Will also enable: ') +
                          labels(added),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                if (problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      problem,
                      style: TextStyle(fontSize: 12.5, color: palette.error),
                    ),
                  ),
                if (_saveError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _saveError!,
                      style: TextStyle(fontSize: 12.5, color: palette.error),
                    ),
                  ),
              ],
            ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(copy.localized('取消', 'Cancel')),
        ),
        if (_loadError != null)
          FilledButton(onPressed: _load, child: Text(copy.retry))
        else
          FilledButton(
            onPressed: _loading || _saving || resolved == null
                ? null
                : () => _save(resolved!),
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(copy.localized('保存', 'Save')),
          ),
      ],
    );
  }
}
