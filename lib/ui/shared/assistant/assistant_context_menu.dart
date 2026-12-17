import '../../../features/assistant/services/game_expansions.dart';
import '../../../features/assistant/models/ai_answer_mode.dart';
import 'package:app_ai_assistant/app_ai_assistant.dart' as shared;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../features/assistant/state/ai_run_provider.dart';
import '../../../features/assistant/state/conversations_provider.dart';
import '../../../features/settings/state/app_settings_provider.dart';
import 'assistant_theme.dart';

Future<void> showBoardAnswerSettings(
  BuildContext anchor, {
  required bool useGlobalMode,
}) async {
  final container = ProviderScope.containerOf(anchor, listen: false);
  final copy = container.read(appSettingsProvider.notifier).copy;
  final available = container
      .read(conversationListProvider)
      .assistantKnowledgeAvailable;
  final reason = available ? null : copy.assistantKnowledgeUnavailable;
  String mode() => container
      .read(conversationListProvider)
      .chatAnswerMode(useGlobalMode: useGlobalMode)
      .code;
  final history = container.read(conversationListProvider);
  final game = useGlobalMode ? history.selectedGame : history.assistantGame;
  if (game.expansions.isNotEmpty &&
      history.hasRuleContext(useGlobalMode: useGlobalMode)) {
    final run = container.read(aiRunControllerProvider);
    String conversation() => history.providerConversationId(
      history.conversationIdForContext(useGlobalMode: useGlobalMode),
    );
    final id = conversation();
    final config = GameExpansions(game, id);
    bool current() =>
        anchor.mounted &&
        conversation() == id &&
        (useGlobalMode ? history.selectedGame : history.assistantGame).id ==
            game.id &&
        !run.isSendingForContext(useGlobalMode: useGlobalMode);
    final edit = await showModalBottomSheet<bool>(
      context: anchor,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.tune),
              title: Text(copy.assistantContextTitle),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              leading: const Icon(Icons.extension_outlined),
              title: Text(copy.localized('当前对局扩展', 'Expansions in play')),
              enabled: current(),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (!anchor.mounted || edit == null) return;
    if (edit) {
      try {
        final snapshot = await config.load();
        if (!current() || !anchor.mounted) return;
        final picked = snapshot.ids.toSet();
        final zh = copy.isChinese;
        final titles = {for (final e in game.expansions) e.id: e.title(zh)};
        String labels(Iterable<String> ids) =>
            ids.map((i) => titles[i] ?? i).join('、');
        final selection = await showDialog<List<String>>(
          context: anchor,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, refresh) {
              List<String>? resolved;
              String? problem;
              try {
                resolved = config.resolve(picked);
              } on FormatException catch (e) {
                problem = e.source is List
                    ? "${copy.localized('互斥，无法同时启用', 'Incompatible')} · ${labels(List<String>.from(e.source as List))}"
                    : copy.localized('扩展不可用', 'Unavailable expansion');
              }
              final added = resolved?.where((id) => !picked.contains(id));
              return AlertDialog(
                scrollable: true,
                title: Text(copy.localized('当前对局扩展', 'Expansions in play')),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in game.expansions)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.title(zh)),
                        value: picked.contains(item.id),
                        subtitle: Text(
                          [
                            if (item.requires.isNotEmpty)
                              copy.localized('依赖 ', 'Requires ') +
                                  labels(item.requires),
                            if (item.incompatible.isNotEmpty)
                              copy.localized('互斥 ', 'Incompatible with ') +
                                  labels(item.incompatible),
                            for (final list in item.references.values)
                              for (final row in list as List)
                                if (row['evidence'] case final Map evidence)
                                  [
                                    row['scope'],
                                    evidence['source_id'],
                                    evidence['page_start'],
                                    evidence['title'],
                                    evidence['permalink'],
                                  ].whereType<Object>().join(' · '),
                          ].join('\n'),
                        ),
                        onChanged: (value) => refresh(() {
                          if (value == true) {
                            picked.add(item.id);
                          } else {
                            picked.remove(item.id);
                          }
                        }),
                      ),
                    if (added != null && added.isNotEmpty)
                      Text(
                        copy.localized('自动加入依赖 ', 'Also enabled ') +
                            labels(added),
                      ),
                    if (problem != null) Text(problem),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(copy.localized('取消', 'Cancel')),
                  ),
                  FilledButton(
                    onPressed: resolved == null
                        ? null
                        : () => Navigator.pop(ctx, resolved),
                    child: Text(copy.localized('保存', 'Save')),
                  ),
                ],
              );
            },
          ),
        );
        if (selection == null || !current()) return;
        final receipt = await config.save({
          'edition_id': game.id,
          'session_id': config.session,
          'configuration_version': snapshot.version,
          'enabled_expansion_ids': selection,
        }, current: current);
        if (receipt['status'] != 'succeeded') throw StateError('save_failed');
      } catch (_) {
        if (anchor.mounted) {
          ScaffoldMessenger.of(anchor).showSnackBar(
            SnackBar(
              content: Text(
                copy.localized(
                  '未保存，请重新检查本局配置',
                  'Not saved. Check this game’s settings.',
                ),
              ),
            ),
          );
        }
      }
      return;
    }
  }
  if (!anchor.mounted) return;
  return shared.showAssistantContextMenu(
    anchor,
    copy: copy.assistantCopy,
    heading: copy.assistantContextTitle,
    appearance: AppPalette.of(anchor).assistantAppearance,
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
          description: copy.localized(
            '资料不足或有争议时联网核实',
            'Check online for gaps and disputes',
          ),
          copy.smartSupplementLabel,
          key: const ValueKey('assistant-context-smart'),
          icon: Icons.auto_awesome_outlined,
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
    isRunning: container
        .read(aiRunControllerProvider)
        .isSendingForContext(useGlobalMode: useGlobalMode),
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
}
