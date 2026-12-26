import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import '../../features/games/models/game_info.dart';
import '../../features/television/tv_controller.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../mobile/connect_tv_screen.dart';

/// The same projection action is available in narrow and wide game details.
class TvCastButton extends StatefulWidget {
  const TvCastButton({super.key, required this.game});

  final GameInfo game;

  @override
  State<TvCastButton> createState() => _TvCastButtonState();
}

class _TvCastButtonState extends State<TvCastButton> {
  bool _sendingToTv = false;

  @override
  Widget build(BuildContext context) {
    final account = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(tvControllerProvider);

    return IconButton(
      icon: const Icon(Icons.cast),
      tooltip: account.copy.localized('在电视上打开', 'Open on TV'),
      onPressed: _sendingToTv ? null : () => _openOnTv(account, widget.game),
    );
  }

  Future<void> _openOnTv(TvController account, GameInfo game) async {
    if (_sendingToTv) return;
    setState(() => _sendingToTv = true);
    try {
      await _chooseTvTarget(account, game);
    } finally {
      if (mounted) setState(() => _sendingToTv = false);
    }
  }

  Future<void> _chooseTvTarget(TvController account, GameInfo game) async {
    final copy = account.copy;
    final scope = account.currentAccountScope;
    Widget menu(BuildContext context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: Text(copy.localized('在电视上打开', 'Open on TV')),
          subtitle: Text(game.title),
        ),
        ListTile(
          leading: const Icon(Icons.tv),
          title: Text(copy.localized('打开桌游详情', 'Open game details')),
          onTap: () => Navigator.of(context).pop(TvLaunchTarget.detail),
        ),
        ListTile(
          leading: const Icon(Icons.menu_book_outlined),
          title: Text(copy.localized('打开规则书', 'Open rulebook')),
          onTap: () => Navigator.of(context).pop(TvLaunchTarget.rulebook),
        ),
      ],
    );
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final selection = wide
        ? showDialog<TvLaunchTarget>(
            context: context,
            builder: (dialog) => Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SingleChildScrollView(child: menu(dialog)),
              ),
            ),
          )
        : showModalBottomSheet<TvLaunchTarget>(
            context: context,
            builder: (sheet) => SafeArea(child: menu(sheet)),
          );
    final target = await selection;
    if (!mounted || target == null || scope != account.currentAccountScope) {
      return;
    }
    final connection = account.tvRemote.connection;
    if (connection != null) {
      try {
        await account.sendTvLaunch(
          connection.tvId,
          connection.remoteId,
          TvLaunchRequest(game.id, target),
        );
        if (!mounted || scope != account.currentAccountScope) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(copy.localized('已发送到电视', 'Sent to TV'))),
        );
      } catch (_) {
        if (!mounted || scope != account.currentAccountScope) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              copy.localized('发送失败，请重试', 'Could not send. Try again.'),
            ),
          ),
        );
      }
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ConnectTvScreen(
          account: account,
          launch: TvLaunchRequest(game.id, target),
        ),
      ),
    );
  }
}
