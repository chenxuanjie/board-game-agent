import 'package:flutter/material.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/game_comments_service.dart';

TextSpan mentionSpan(CommentOperation op, Color color, {TextStyle? style}) {
  final chars = op.text.runes.toList();
  final spans = <TextSpan>[];
  var end = 0;
  for (final m in op.mentions) {
    if (m.start < end ||
        m.end > chars.length ||
        String.fromCharCodes(chars, m.start, m.end) != m.token) {
      continue;
    }
    spans.add(TextSpan(text: String.fromCharCodes(chars, end, m.start)));
    spans.add(
      TextSpan(
        text: m.token,
        style: TextStyle(color: color, fontWeight: FontWeight.w600),
      ),
    );
    end = m.end;
  }
  spans.add(TextSpan(text: String.fromCharCodes(chars, end)));
  return TextSpan(style: style, children: spans);
}

/// Only explicitly picked tokens carry identities. Preserve offsets across edits.
class MentionController extends TextEditingController {
  List<CommentMention> mentions = [];
  List<CommentMention> get trimmed {
    final leading = text.runes.length - text.trimLeft().runes.length;
    return [for (final m in mentions) m.shift(-leading)];
  }

  void restore(String body, List<CommentMention> saved) {
    text = body;
    mentions = saved;
  }

  @override
  set value(TextEditingValue next) {
    if (mentions.isNotEmpty && text != next.text) {
      final old = text.runes.toList(), updated = next.text.runes.toList();
      var left = 0, right = 0;
      while (left < old.length &&
          left < updated.length &&
          old[left] == updated[left]) {
        left++;
      }
      while (right < old.length - left &&
          right < updated.length - left &&
          old[old.length - right - 1] == updated[updated.length - right - 1]) {
        right++;
      }
      mentions = [
        for (final m in mentions)
          if (m.end <= left)
            m
          else if (m.start >= old.length - right)
            m.shift(updated.length - old.length),
      ];
    }
    super.value = next;
  }

  void insertPlayer(Map<String, dynamic> player) {
    final at = selection.extentOffset;
    final start = text.substring(0, at - 1).runes.length;
    final mention = CommentMention(
      player['author_id'] as String,
      player['nickname'] as String,
      start,
    );
    final addition = '${mention.nickname} ';
    value = value
        .replaced(TextRange.collapsed(at), addition)
        .copyWith(
          composing: TextRange.empty,
          selection: TextSelection.collapsed(offset: at + addition.length),
        );
    mentions = [...mentions, mention]
      ..sort((a, b) => a.start.compareTo(b.start));
  }

  Future<void> pick(
    BuildContext context,
    GameCommentsService service,
    String game,
    String? root,
    VoidCallback changed,
  ) async {
    final at = selection.extentOffset;
    if (!selection.isCollapsed ||
        at < 1 ||
        text[at - 1] != '@' ||
        (at > 1 && RegExp(r'[a-zA-Z0-9._]').hasMatch(text[at - 2])) ||
        !service.canWrite) {
      return;
    }
    final before = text;
    if (mentions.length >= 5) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('每条评论最多提及 5 次')));
      return;
    }
    final player = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _Players(service: service, game: game, root: root ?? ''),
    );
    if (!context.mounted ||
        player == null ||
        !service.canWrite ||
        text != before) {
      return;
    }
    selection = TextSelection.collapsed(offset: at);
    insertPlayer(player);
    changed();
  }
}

class _Players extends StatefulWidget {
  const _Players({
    required this.service,
    required this.game,
    required this.root,
  });
  final GameCommentsService service;
  final String game, root;
  @override
  State<_Players> createState() => _PlayersState();
}

class _PlayersState extends State<_Players> {
  late var result = widget.service.players(
    game: widget.game,
    root: widget.root,
  );
  void search(String q) {
    final next = widget.service.players(
      game: widget.game,
      root: widget.root,
      query: q.trim(),
    );
    setState(() {
      result = next;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('提及桌友'),
    content: SizedBox(
      width: 350,
      height: 320,
      child: Column(
        children: [
          TextField(
            textInputAction: TextInputAction.search,
            onSubmitted: search,
            maxLength: 40,
            decoration: const InputDecoration(
              hintText: '输入桌友昵称，回车搜索',
              counterText: '',
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: result,
              builder: (context, snapshot) {
                if (snapshot.hasError || !widget.service.isActive()) {
                  return const Center(child: Text('暂时无法加载桌友，可取消并继续输入'));
                }
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = (snapshot.data!['items'] as List)
                    .cast<Map<String, dynamic>>();
                if (items.isEmpty) {
                  return const Center(child: Text('暂无匹配的桌友'));
                }
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final p = items[i];
                    return ListTile(
                      title: Text(p['nickname'] as String),
                      trailing: Text(
                        '#${(p['author_id'] as String).substring(0, 6)}',
                      ),
                      onTap: () => Navigator.pop(context, p),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  );
}
