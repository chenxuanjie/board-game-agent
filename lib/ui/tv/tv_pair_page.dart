import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../features/television/tv_controller.dart';
import '../../features/television/tv_receiver_session.dart';
import '../../features/television/tv_lan_protocol.dart';
import 'tv_sign_in_page.dart';

class TvPairPage extends StatefulWidget {
  const TvPairPage({
    super.key,
    required this.session,
    required this.controller,
  });
  final TvReceiverSession? session;
  final TvController controller;
  @override
  State<TvPairPage> createState() => _TvPairPageState();
}

class _TvPairPageState extends State<TvPairPage> {
  Timer? _timer;
  TvLanPairing? _ticket;
  late final int? _paired;
  @override
  void initState() {
    super.initState();
    _paired = widget.session?.paired;
    widget.session?.addListener(_changed);
    _renew();
  }

  void _changed() {
    if (_paired != widget.session?.paired) {
      _timer?.cancel();
      if (ModalRoute.isCurrentOf(context) == true) Navigator.of(context).pop();
    } else if (!identical(_receiver, widget.session?.receiver) ||
        _ticket?.peer.host != widget.session?.receiver?.peer?.host) {
      _renew();
    }
  }

  Object? _receiver;
  void _renew() {
    _timer?.cancel();
    final receiver = widget.session?.receiver;
    _receiver = receiver;
    final peer = receiver?.peer;
    setState(
      () => _ticket = peer == null
          ? null
          : TvLanPairing(peer, receiver!.newCode()),
    );
    if (peer != null) _timer = Timer(const Duration(seconds: 115), _renew);
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.session?.removeListener(_changed);
    widget.session?.receiver?.cancelCode();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ticket = _ticket;
    final side = MediaQuery.sizeOf(context).shortestSide * .46;
    return Scaffold(
      appBar: AppBar(title: const Text('连接手机')),
      body: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ticket != null) ...[
                QrImageView(
                  data: ticket.link(),
                  size: side,
                  backgroundColor: Colors.white,
                ),
                SelectableText(
                  '${ticket.peer.address}　配对码 ${ticket.code}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text('手机和电视连接同一局域网，在桌游助手中选择「连接电视」扫码。'),
              ] else
                Text(
                  widget.session == null
                      ? '请在手机和大屏登录同一账号，从手机「连接电视」选择在线设备。'
                      : '正在寻找局域网，请检查电视网络。',
                ),
              Wrap(
                spacing: 12,
                children: [
                  FilledButton(
                    autofocus: true,
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('返回'),
                  ),
                  if (!widget.controller.isSignedIn)
                    OutlinedButton(
                      onPressed: () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) =>
                                TvSignInPage(account: widget.controller),
                          ),
                        );
                        if (mounted) setState(() {});
                      },
                      child: const Text('扫码登录账号'),
                    )
                  else
                    OutlinedButton(
                      onPressed: () async {
                        if (await showDialog<bool>(
                                  context: context,
                                  builder: (dialog) => AlertDialog(
                                    title: const Text('退出电视账号？'),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(dialog, false),
                                        child: const Text('取消'),
                                      ),
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(dialog, true),
                                        child: const Text('退出'),
                                      ),
                                    ],
                                  ),
                                ) ==
                                true &&
                            mounted) {
                          await widget.controller.signOut();
                        }
                      },
                      child: const Text('退出账号'),
                    ),
                  if (ticket != null)
                    OutlinedButton(
                      onPressed: () async {
                        try {
                          await widget.session?.receiver?.revokeAll();
                          if (mounted) _renew();
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('解除失败，请重试')),
                            );
                          }
                        }
                      },
                      child: const Text('解除所有局域网配对'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
