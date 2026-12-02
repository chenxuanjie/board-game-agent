import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../features/identity/services/account_service.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import 'tv_focus_button.dart';

class TvSignInPage extends StatefulWidget {
  const TvSignInPage({super.key, required this.account});
  final AccountService account;

  @override
  State<TvSignInPage> createState() => _TvSignInPageState();
}

class _TvSignInPageState extends State<TvSignInPage> {
  TvPairingTicket? _ticket;
  String? _notice;
  Timer? _timer;
  final _elapsed = Stopwatch();
  String? _confirmation;
  bool _showCode = false;
  bool _done = false;
  var _intent = 0;

  AccountService get _account => widget.account;

  @override
  void initState() {
    super.initState();
    _start();
  }

  bool _current(int intent) => mounted && intent == _intent;

  Future<void> _start() async {
    final intent = ++_intent;
    final previous = _ticket;
    _stopPolling();
    setState(() {
      _notice = null;
      _ticket = null;
      _confirmation = null;
      _showCode = false;
    });
    if (previous != null) unawaited(_cancel(previous));
    try {
      final next = await _account.startTvPairing();
      if (!_current(intent)) {
        unawaited(_cancel(next));
        return;
      }
      _elapsed
        ..reset()
        ..start();
      setState(() => _ticket = next);
      _schedule(next, intent);
    } catch (_) {
      if (_current(intent)) {
        setState(
          () => _notice = _account.controller.copy.localized(
            '暂时无法开启电视登录，请重试',
            'Could not start TV sign-in. Try again.',
          ),
        );
      }
    }
  }

  void _schedule(TvPairingTicket ticket, int intent, {int seconds = 3}) {
    final remaining = ticket.lifetime - _elapsed.elapsed;
    if (remaining <= Duration.zero) {
      _expire();
      return;
    }
    final wait = Duration(seconds: seconds);
    _timer = Timer(wait < remaining ? wait : remaining, () {
      if (_elapsed.elapsed >= ticket.lifetime) {
        _expire();
      } else {
        unawaited(_poll(ticket, intent));
      }
    });
  }

  Future<void> _poll(TvPairingTicket ticket, int intent) async {
    final route = ModalRoute.of(context);
    bool isCurrent() => _current(intent) && route?.isCurrent != false;
    try {
      final result = await _account.pollTvPairing(
        ticket,
        isCurrent: isCurrent,
        confirmationId: _confirmation,
      );
      if (!mounted || intent != _intent || route?.isCurrent == false) return;
      if (result.status == 'pending') {
        if (_notice != null) setState(() => _notice = null);
        _schedule(ticket, intent);
      } else if (result.request case final request?) {
        if (ticket.discoveryId == null || _confirmation != null) {
          _showFailure(intent);
          return;
        }
        if (_elapsed.elapsed >= ticket.lifetime) {
          _expire();
          return;
        }
        setState(() {
          _confirmation = request.id;
          _notice = null;
        });
        unawaited(_poll(ticket, intent));
      } else if (result.status == 'approved') {
        _done = true;
        final copy = _account.controller.copy;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(copy.localized('已连接', 'Connected'))),
        );
        Navigator.of(context).maybePop();
      } else {
        _expire();
      }
    } on AppClientFailure catch (error) {
      if (!isCurrent()) return;
      if (error.code == 'network' ||
          error.code == 'timeout' ||
          error.status == 429) {
        setState(
          () => _notice = _account.controller.copy.localized(
            '连接暂时中断，正在重试',
            'Connection interrupted. Retrying…',
          ),
        );
        _schedule(ticket, intent, seconds: error.status == 429 ? 12 : 5);
        return;
      }
      _showFailure(intent);
    } catch (_) {
      if (isCurrent()) _showFailure(intent);
    }
  }

  void _expire() {
    final ticket = _ticket;
    if (ticket != null && !_account.isSignedIn) unawaited(_cancel(ticket));
    setState(() {
      _ticket = null;
      _confirmation = null;
      _notice = _account.controller.copy.localized(
        '登录请求已过期，请重试',
        'The sign-in request expired. Try again.',
      );
    });
  }

  void _showFailure(int intent) {
    if (_current(intent)) {
      setState(() {
        _confirmation = null;
        _notice = _account.controller.copy.localized(
          '电视登录未完成，请重试',
          'TV sign-in could not finish. Try again.',
        );
      });
    }
  }

  Future<void> _cancel(TvPairingTicket ticket) async {
    try {
      await _account.cancelTvPairing(ticket);
    } catch (_) {
      // The server expires requests even when the TV cannot reach it.
    }
  }

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    ++_intent;
    _stopPolling();
    final ticket = _ticket;
    if (!_done && ticket != null && !_account.isSignedIn) {
      unawaited(_cancel(ticket));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = _account.controller.copy;
    final theme = Theme.of(context);
    final ticket = _ticket;
    final connecting = _confirmation != null;
    final discoveryId = ticket?.discoveryId;
    final showingCode = ticket != null && (_showCode || discoveryId == null);
    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.all(24),
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  copy.localized('用手机登录', 'Sign in with your phone'),
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 14),
                if (connecting) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      copy.localized('正在连接…', 'Connecting…'),
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const CircularProgressIndicator(),
                ] else if (showingCode) ...[
                  QrImageView(
                    data: ticket.qrData,
                    size: 176,
                    padding: const EdgeInsets.all(16),
                    backgroundColor: Colors.white,
                    semanticsLabel: copy.localized(
                      '电视登录二维码',
                      'TV pairing QR code',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ticket.displayCode,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      letterSpacing: 3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    copy.localized(
                      '在手机打开「设置 → 连接电视」，扫描此码或输入配对码。',
                      'On your phone, open Settings → Connect a TV and scan or enter this code.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ] else if (discoveryId != null) ...[
                  Text(
                    copy.localized(
                      '在手机打开「设置 → 连接电视」，选择编号 ${NearbyTv.label(discoveryId)}。',
                      'On your phone, open Settings → Connect a TV and select ${NearbyTv.label(discoveryId)}.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ] else if (_notice == null)
                  const CircularProgressIndicator(),
                if (_notice case final notice?) ...[
                  const SizedBox(height: 10),
                  Semantics(liveRegion: true, child: Text(notice)),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    TvFocusButton(
                      autofocus: true,
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(copy.back),
                      ),
                    ),
                    if (!connecting && discoveryId != null)
                      TvFocusButton(
                        onPressed: () => setState(() => _showCode = !_showCode),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            _showCode
                                ? copy.localized('附近连接', 'Nearby connection')
                                : copy.localized(
                                    '显示二维码和配对码',
                                    'Show QR and pairing code',
                                  ),
                          ),
                        ),
                      ),
                    if (!connecting && _notice != null)
                      TvFocusButton(
                        onPressed: _start,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(copy.localized('重试', 'Try again')),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
