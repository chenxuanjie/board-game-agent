import 'dart:collection';

import 'package:app_client/app_client.dart';
import 'package:flutter/material.dart';

import '../../features/identity/services/account_service.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/identity/services/tv_remote_session.dart';

class TvRemoteScreen extends StatefulWidget {
  const TvRemoteScreen({
    super.key,
    required this.account,
    required this.tvId,
    required this.remoteId,
    required this.deviceLabel,
  });

  final AccountService account;
  final String tvId;
  final String remoteId;
  final String deviceLabel;

  @override
  State<TvRemoteScreen> createState() => _TvRemoteScreenState();
}

class _TvRemoteScreenState extends State<TvRemoteScreen> {
  final _keys = Queue<({TvRemoteKey key, Duration queuedAt})>();
  final _elapsed = Stopwatch()..start();
  late final String? _scope;
  bool _sending = false;
  bool _disconnecting = false;
  String? _error;

  bool get _sameAccount =>
      widget.account.tvRemote.transport == TvRemoteTransport.lan ||
      _scope == widget.account.currentAccountScope;
  bool get _ended =>
      !_sameAccount ||
      !widget.account.tvRemote.matches(widget.tvId, widget.remoteId);
  bool get _connected => !_ended && widget.account.tvRemote.isConnected;
  bool get _canControl =>
      _connected && !_disconnecting && !_ended && _sameAccount;

  @override
  void initState() {
    super.initState();
    _scope = widget.account.currentAccountScope;
    widget.account.addListener(_accountChanged);
    widget.account.tvRemote.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (!mounted) return;
    setState(() {
      if (!_canControl) _keys.clear();
    });
  }

  Future<void> _send(TvRemoteKey key) async {
    if (!_canControl || _keys.length >= 6) return;
    _keys.addLast((key: key, queuedAt: _elapsed.elapsed));
    if (_sending) return;
    _sending = true;
    try {
      while (mounted && _canControl && _keys.isNotEmpty) {
        final entry = _keys.removeFirst();
        if (_elapsed.elapsed - entry.queuedAt >= const Duration(seconds: 2)) {
          continue;
        }
        await widget.account.sendTvRemoteKey(
          widget.tvId,
          widget.remoteId,
          entry.key,
        );
        if (mounted && _canControl && _error != null) {
          setState(() => _error = null);
        }
      }
    } catch (error) {
      _keys.clear();
      if (mounted && _canControl) {
        if (error is AppClientFailure && error.status == 404) {
          await widget.account.tvRemote.check();
        } else {
          final copy = widget.account.controller.copy;
          setState(
            () => _error = copy.localized(
              '按键发送失败，请重试。',
              'Could not send the button press. Try again.',
            ),
          );
        }
      }
    } finally {
      _sending = false;
    }
  }

  Future<void> _disconnect() async {
    if (_disconnecting) return;
    if (_ended || !_sameAccount) {
      Navigator.of(context).pop();
      return;
    }
    _keys.clear();
    setState(() => _disconnecting = true);
    try {
      await widget.account.disconnectTvRemote(widget.tvId, widget.remoteId);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      final copy = widget.account.controller.copy;
      setState(() {
        _disconnecting = false;
        _error = copy.localized(
          '暂时无法断开，请重试。',
          'Could not disconnect. Try again.',
        );
      });
    }
  }

  @override
  void dispose() {
    _keys.clear();
    widget.account.removeListener(_accountChanged);
    widget.account.tvRemote.removeListener(_accountChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.account.controller.copy;
    return Scaffold(
      appBar: AppBar(title: Text(copy.localized('电视遥控器', 'TV remote'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.deviceLabel,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _ended
                            ? copy.localized('连接已断开', 'Disconnected')
                            : _connected
                            ? copy.localized('已连接', 'Connected')
                            : copy.localized('正在恢复连接…', 'Reconnecting…'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    if (_connected) ...[
                      Text(
                        widget.account.tvRemote.transport ==
                                TvRemoteTransport.lan
                            ? copy.localized('局域网直连', 'Local connection')
                            : copy.localized(
                                '通过 NAS 连接',
                                'Connected through NAS',
                              ),
                        textAlign: TextAlign.center,
                      ),
                      if (widget.account.tvRemote.tvState?.page
                          case final page?)
                        Text(
                          copy.localized('电视第 $page 页', 'TV page $page'),
                          textAlign: TextAlign.center,
                        ),
                    ],
                    const SizedBox(height: 32),
                    _directionRow([
                      _button(
                        TvRemoteKey.up,
                        Icons.keyboard_arrow_up,
                        copy.localized('向上', 'Up'),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    _directionRow([
                      _button(
                        TvRemoteKey.left,
                        Icons.keyboard_arrow_left,
                        copy.localized('向左', 'Left'),
                      ),
                      _button(
                        TvRemoteKey.select,
                        Icons.check,
                        copy.localized('确认', 'Select'),
                      ),
                      _button(
                        TvRemoteKey.right,
                        Icons.keyboard_arrow_right,
                        copy.localized('向右', 'Right'),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    _directionRow([
                      _button(
                        TvRemoteKey.down,
                        Icons.keyboard_arrow_down,
                        copy.localized('向下', 'Down'),
                      ),
                    ]),
                    const SizedBox(height: 20),
                    _directionRow([
                      _shortcut(
                        TvRemoteKey.back,
                        Icons.arrow_back_rounded,
                        copy.localized('电视返回', 'TV back'),
                      ),
                      _shortcut(
                        TvRemoteKey.home,
                        Icons.home_outlined,
                        copy.localized('返回发现', 'Go to Discover'),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    _directionRow([
                      _shortcut(
                        TvRemoteKey.previousPage,
                        Icons.chevron_left,
                        copy.localized('上一页', 'Previous page'),
                      ),
                      _shortcut(
                        TvRemoteKey.nextPage,
                        Icons.chevron_right,
                        copy.localized('下一页', 'Next page'),
                      ),
                    ]),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(liveRegion: true, child: Text(error)),
                      ),
                    const SizedBox(height: 24),
                    TextButton(
                      onPressed: _disconnecting ? null : _disconnect,
                      child: Text(
                        _ended
                            ? copy.back
                            : copy.localized('退出连接', 'Disconnect'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _directionRow(List<Widget> buttons) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 8,
    runSpacing: 8,
    children: buttons,
  );

  Widget _shortcut(TvRemoteKey key, IconData icon, String label) =>
      OutlinedButton.icon(
        onPressed: _canControl ? () => _send(key) : null,
        icon: Icon(icon),
        label: Text(label),
      );

  Widget _button(TvRemoteKey key, IconData icon, String label) =>
      IconButton.filledTonal(
        tooltip: label,
        onPressed: _canControl ? () => _send(key) : null,
        style: IconButton.styleFrom(fixedSize: const Size.square(60)),
        icon: Icon(icon),
      );
}
