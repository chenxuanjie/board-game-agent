import 'dart:async';
import 'dart:collection';

import 'package:app_client/app_client.dart';
import 'package:flutter/material.dart';

import '../../features/identity/services/account_service.dart';
import '../../features/identity/services/tv_pairing_client.dart';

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
  Timer? _timer;
  bool _connected = true;
  bool _ended = false;
  bool _checking = false;
  bool _sending = false;
  bool _disconnecting = false;
  String? _error;

  bool get _sameAccount => _scope == widget.account.currentAccountScope;
  bool get _canControl =>
      _connected && !_disconnecting && !_ended && _sameAccount;

  @override
  void initState() {
    super.initState();
    _scope = widget.account.currentAccountScope;
    widget.account.addListener(_accountChanged);
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == null || lifecycle == AppLifecycleState.resumed) {
        unawaited(_check());
      }
    });
  }

  void _accountChanged() {
    if (!_sameAccount) _end();
  }

  void _end() {
    _keys.clear();
    _timer?.cancel();
    if (mounted && !_ended) {
      setState(() {
        _connected = false;
        _ended = true;
        _error = null;
      });
    }
  }

  Future<void> _check() async {
    if (_checking || _disconnecting || _ended || !_sameAccount) return;
    _checking = true;
    try {
      final connected = await widget.account.tvRemoteStatus(
        widget.tvId,
        widget.remoteId,
      );
      if (mounted && !_ended && !_disconnecting && _sameAccount) {
        if (!connected) {
          _end();
        } else if (!_connected) {
          setState(() => _connected = true);
        }
      }
    } catch (error) {
      if (!mounted || _ended || _disconnecting || !_sameAccount) return;
      if (error is AppClientFailure &&
          (error.status == 404 || error.status == 401)) {
        _end();
      } else {
        _keys.clear();
        setState(() => _connected = false);
      }
    } finally {
      _checking = false;
    }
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
          _end();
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
      _end();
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
    _timer?.cancel();
    _keys.clear();
    widget.account.removeListener(_accountChanged);
    if (!_ended && !_disconnecting && _sameAccount) {
      unawaited(
        widget.account
            .disconnectTvRemote(widget.tvId, widget.remoteId)
            .catchError((Object _) {}),
      );
    }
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
