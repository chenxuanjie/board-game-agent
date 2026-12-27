import '../../../features/settings/state/app_settings_provider.dart';
import '../library_update_review.dart';
import '../../../features/activities/state/activities_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/game_comments_service.dart';
import '../../../features/community/state/comment_inbox.dart';
import '../../../features/community/state/game_comments_provider.dart';
import '../../../features/games/state/catalog_provider.dart';
import '../community/community_media_grid.dart';
import '../game_comments.dart';
import 'comment_composer.dart';
import 'comment_mentions.dart';

/// Shares one inbox between the desktop popup and mobile sheet.
class InteractionPanel extends ConsumerStatefulWidget {
  const InteractionPanel({super.key, required this.system});
  const InteractionPanel.inbox({super.key}) : system = null;
  final Widget? system;
  @override
  ConsumerState<InteractionPanel> createState() => _PanelState();
}

class _PanelState extends ConsumerState<InteractionPanel> {
  late bool interactions = widget.system == null;
  bool busy = false;

  Future<void> read(GameCommentsService service, List<String> ids) async {
    setState(() => busy = true);
    try {
      await service.markRead(ids);
    } catch (_) {
      if (mounted && service.isActive()) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('未能标为已读，请稍后重试')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final system = widget.system;
    final count = system == null ? 0 : ref.watch(activitiesProvider).unread;
    final copy = ref.watch(appCopyProvider);
    final header = Row(
      children: [
        IconButton(
          tooltip: copy.localized('更新历史', 'Update history'),
          icon: const Icon(Icons.history_rounded),
          onPressed: () => showLibraryUpdateReview(context, history: true),
        ),
        const Spacer(),
        if (count > 0)
          TextButton(
            onPressed: () =>
                ref.read(activitiesProvider.notifier).markActivitiesRead(),
            child: Text(copy.localized('全部已读', 'Mark all read')),
          ),
      ],
    );
    final service = ref.watch(commentsControllerProvider);
    if (service == null || service.readOnly) {
      if (system == null) return const Text('请先登录');
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          header,
          Flexible(child: system),
        ],
      );
    }
    final notices = ref.watch(commentInboxProvider);
    final unread = [
      for (final n in notices.value ?? const <CommentNotice>[])
        if (n.unread) n.id,
    ];
    final titles = {
      if (interactions)
        for (final g in ref.watch(catalogSnapshotProvider)) g.slug: g.title,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.system != null)
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => setState(() => interactions = false),
                  child: Text(
                    count == 0 ? '系统动态' : '系统动态 ($count)',
                    style: TextStyle(
                      fontWeight: interactions
                          ? FontWeight.normal
                          : FontWeight.bold,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () => setState(() => interactions = true),
                  child: Text(
                    unread.isEmpty ? '互动提醒' : '互动提醒 (${unread.length})',
                    style: TextStyle(
                      fontWeight: interactions
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '桌友发现',
                icon: const Icon(Icons.person_search_outlined),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => _DirectorySettings(service),
                ),
              ),
            ],
          ),
        if (!interactions) header,
        if (!interactions)
          Flexible(child: widget.system!)
        else ...[
          if (unread.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: busy ? null : () => read(service, unread),
                child: const Text('全部已读'),
              ),
            ),
          Flexible(
            child: notices.when(
              loading: () => const LinearProgressIndicator(),
              error: (_, _) => const Text('暂时无法读取互动提醒'),
              data: (items) => items.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('暂无回复或提及', textAlign: TextAlign.center),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final n = items[i], title = titles[n.game] ?? n.game;
                        final time = MaterialLocalizations.of(
                          context,
                        ).formatShortDate(n.created.toLocal());
                        return ListTile(
                          leading: Icon(
                            n.reply ? Icons.reply : Icons.alternate_email,
                            color: n.unread
                                ? Theme.of(context).colorScheme.primary
                                : null,
                          ),
                          title: Text(
                            '${n.actor} ${n.reply ? '回复了你' : '提到了你'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: n.unread
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          subtitle: Text(
                            '$title · $time${n.excerpt.isEmpty ? '' : '\n${n.excerpt}'}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: n.unread ? const Badge() : null,
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => _CommentContext(
                                  service,
                                  (game: n.game, comment: n.comment),
                                  title,
                                  () {
                                    if (mounted && n.unread) {
                                      read(service, [n.id]);
                                    }
                                  },
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DirectorySettings extends StatefulWidget {
  const _DirectorySettings(this.service);
  final GameCommentsService service;
  @override
  State<_DirectorySettings> createState() => _DirectorySettingsState();
}

class _DirectorySettingsState extends State<_DirectorySettings> {
  final name = TextEditingController();
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await widget.service.players();
      if (mounted) name.text = result['nickname'] as String? ?? '';
    } catch (_) {
      error = '读取失败，请稍后重试';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> save(String alias) async {
    setState(() => loading = true);
    try {
      await widget.service.setPublicNickname(alias);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = '保存失败，请检查昵称或网络';
        });
      }
    }
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('桌友发现'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('默认关闭。开启后，同一服务器的桌友可以通过公开昵称 @ 你，新评论也会显示这个昵称。关闭后仍会收到直接回复。'),
          TextField(
            controller: name,
            enabled: !loading,
            maxLength: 40,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: '公开昵称', errorText: error),
          ),
          if (loading) const LinearProgressIndicator(),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: loading ? null : () => save(''),
        child: const Text('关闭发现'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed:
            loading || name.text.trim().isEmpty || name.text.contains('@')
            ? null
            : () => save(name.text.trim()),
        child: const Text('开启并保存'),
      ),
    ],
  );
}

Future<void> openAndroidInteractions(
  NavigatorState navigator,
  ProviderContainer container,
  Map<String, String> tap,
) async {
  final service = container.read(commentsControllerProvider);
  if (service == null || !service.isActive() || tap['scope'] != service.scope) {
    return;
  }
  final id = tap['id'] ?? '';
  final item = (game: tap['game'] ?? '', comment: tap['comment'] ?? '');
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) {
        if (id.isEmpty || item.comment.isEmpty || item.game.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: const Text('互动提醒')),
            body: const SafeArea(child: InteractionPanel.inbox()),
          );
        }
        final game = container
            .read(catalogSnapshotProvider)
            .where((g) => g.slug == item.game)
            .firstOrNull;
        return _CommentContext(service, item, game?.title ?? item.game, () {
          if (service.canWrite) {
            service.markRead([id]).catchError((Object _) {});
          }
        });
      },
    ),
  );
}

class _CommentContext extends ConsumerStatefulWidget {
  const _CommentContext(this.service, this.notice, this.title, this.onLocated);
  final GameCommentsService service;
  final ({String game, String comment}) notice;
  final String title;
  final VoidCallback onLocated;
  @override
  ConsumerState<_CommentContext> createState() => _ContextState();
}

class _ContextState extends ConsumerState<_CommentContext> {
  final focusKey = GlobalKey();
  final revealed = <String>{};
  late final Future<List<CommentOperation>> result = load();
  Future<List<CommentOperation>> load() async {
    final n = widget.notice;
    final rows = await widget.service.locate(n.game, n.comment);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.service.isActive()) return;
      widget.onLocated();
      final target = focusKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: 0.15);
    });
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notice;
    final active = identical(
      ref.watch(commentsControllerProvider),
      widget.service,
    );
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (active)
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => GameCommentsPage(
                    gameSlug: n.game,
                    gameTitle: widget.title,
                  ),
                ),
              ),
              child: const Text('全部评论'),
            ),
        ],
      ),
      body: !active
          ? const Center(child: Text('账号已切换'))
          : FutureBuilder(
              future: result,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('评论已失效或暂时无法加载'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final target = snapshot.data!.firstWhere(
                  (op) => op.id == n.comment,
                );
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final op in snapshot.data!)
                            Card(
                              key: op.id == n.comment ? focusKey : null,
                              color: op.id == n.comment
                                  ? colors.secondaryContainer
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      op.author,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    if (op.isSpoiler &&
                                        !revealed.contains(op.id))
                                      TextButton(
                                        onPressed: () =>
                                            setState(() => revealed.add(op.id)),
                                        child: const Text('包含剧透，点击查看'),
                                      )
                                    else ...[
                                      SelectableText.rich(
                                        mentionSpan(op, colors.primary),
                                      ),
                                      if (op.media.isNotEmpty)
                                        CommunityMediaGrid(
                                          media: op.media,
                                          mediaService: widget.service.media,
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          CommentComposer(
                            service: widget.service,
                            game: n.game,
                            gameTitle: widget.title,
                            reply: GameComment(
                              operation: target,
                              deleted: false,
                              likes: 0,
                              likedByMe: false,
                              pending: false,
                            ),
                            onSent: (_) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('回复已发送')),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
