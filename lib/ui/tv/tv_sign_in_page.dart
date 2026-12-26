import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../features/television/tv_controller.dart';
import '../../features/identity/services/tv_pairing_client.dart';

class TvSignInPage extends StatefulWidget {
  const TvSignInPage({super.key, required this.account, this.onSkip});
  final VoidCallback? onSkip;
  final TvController account;

  @override
  State<TvSignInPage> createState() => _TvSignInPageState();
}

class _TvSignInPageState extends State<TvSignInPage> {
  TvPairingTicket? _ticket;
  String? _notice;
  Timer? _timer;
  final _elapsed = Stopwatch();
  String? _confirmation;

  bool _done = false;
  var _intent = 0;

  TvController get _account => widget.account;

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
          () => _notice = _account.copy.localized(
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
        final copy = _account.copy;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(copy.localized('已连接', 'Connected'))),
        );
        if (widget.onSkip == null) Navigator.of(context).maybePop();
      } else {
        _expire();
      }
    } on AppClientFailure catch (error) {
      if (!isCurrent()) return;
      if (error.code == 'network' ||
          error.code == 'timeout' ||
          error.status == 429) {
        setState(
          () => _notice = _account.copy.localized(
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
      _notice = _account.copy.localized(
        '登录请求已过期，请重试',
        'The sign-in request expired. Try again.',
      );
    });
  }

  void _showFailure(int intent) {
    if (_current(intent)) {
      final ticket = _ticket;
      if (ticket != null) unawaited(_cancel(ticket));
      setState(() {
        _ticket = null;
        _confirmation = null;
        _notice = _account.copy.localized(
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

  void _leave() {
    final skip = widget.onSkip;
    if (skip != null) {
      skip();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = _account.copy;
    final ticket = _ticket;
    final connecting = _confirmation != null;
    const gold = Color(0xfff6d28b);
    const ivory = Color(0xfffff5e7);
    const muted = Color(0xffcfbba5);
    Widget label(
      String text,
      double size, {
      Color color = ivory,
      double spacing = 0,
      FontWeight weight = FontWeight.w400,
    }) => Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: size,
        letterSpacing: spacing,
        fontWeight: weight,
        height: 1.3,
      ),
    );
    Widget action(
      String text,
      VoidCallback tap, {
      bool primary = false,
      bool autofocus = false,
    }) => TextButton(
      autofocus: autofocus,
      onPressed: tap,
      style: ButtonStyle(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        ),
        backgroundColor: WidgetStatePropertyAll(
          primary ? gold : const Color(0x12f6d28b),
        ),
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? const BorderSide(color: ivory, width: 3)
              : const BorderSide(color: Color(0x50f6d28b)),
        ),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
      ),
      child: label(
        text,
        16,
        color: primary ? const Color(0xff311807) : ivory,
        weight: FontWeight.w600,
      ),
    );
    Widget step(String number, String text) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 16,
          backgroundColor: const Color(0x26f6d28b),
          child: label(number, 16, color: gold),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: label(text, 19, color: muted),
          ),
        ),
      ],
    );
    final skip = widget.onSkip != null;
    return PopScope(
      canPop: !skip,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && skip) _leave();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _leave},
        child: Scaffold(
          backgroundColor: const Color(0xff0b0806),
          body: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(.49, -.08),
                radius: .63,
                colors: [
                  Color(0xff633313),
                  Color(0xff251307),
                  Color(0xff0b0806),
                ],
                stops: [0, .47, 1],
              ),
            ),
            child: SizedBox.expand(
              child: SafeArea(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: 1440,
                    height: 810,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(88, 46, 88, 36),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.casino_outlined,
                                color: gold,
                                size: 34,
                              ),
                              const SizedBox(width: 14),
                              label(
                                'EMBER TABLE',
                                21,
                                spacing: 3,
                                weight: FontWeight.w600,
                              ),
                              const SizedBox(width: 24),
                              label(
                                connecting ? '正在连接…' : '桌游助手  ·  等待手机连接',
                                15,
                                color: gold,
                              ),
                              const Spacer(),
                              action(
                                skip ? '跳过扫码，直接进入牌台   ↗' : copy.back,
                                _leave,
                              ),
                            ],
                          ),
                          Expanded(
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 605,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      label(
                                        'PHONE REMOTE PAIRING  ·  双屏联动',
                                        15,
                                        color: gold,
                                        spacing: 3,
                                      ),
                                      const SizedBox(height: 20),
                                      label('用手机扫码连接', 56),
                                      label('实时掌控今夜牌桌', 56, color: gold),
                                      const SizedBox(height: 38),
                                      step('1', '在手机上登录「桌游助手」，打开「连接电视」。'),
                                      const SizedBox(height: 18),
                                      step(
                                        '2',
                                        '扫描右侧二维码或输入配对码，确认登录后即可用手机遥控大屏、投送桌游和规则书。',
                                      ),
                                      const SizedBox(height: 42),
                                      Row(
                                        children: [
                                          action(
                                            skip
                                                ? '暂不连接，先用遥控器逛逛  →'
                                                : copy.back,
                                            _leave,
                                            primary: true,
                                            autofocus: true,
                                          ),
                                          const SizedBox(width: 20),
                                          if (!connecting &&
                                              (ticket != null ||
                                                  _notice != null))
                                            action(
                                              ticket == null ? '重试' : '刷新二维码',
                                              _start,
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                SizedBox(
                                  width: 530,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 380,
                                        height: 380,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            44,
                                          ),
                                          gradient: const LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [
                                              Color(0xff5b2e12),
                                              Color(0xff1d0d05),
                                            ],
                                          ),
                                          border: Border.all(
                                            color: gold,
                                            width: 2,
                                          ),
                                          boxShadow: const [
                                            BoxShadow(
                                              color: Color(0x70e88834),
                                              blurRadius: 74,
                                            ),
                                          ],
                                        ),
                                        child: connecting || ticket == null
                                            ? (_notice == null
                                                  ? const CircularProgressIndicator(
                                                      color: gold,
                                                    )
                                                  : const Icon(
                                                      Icons.qr_code_rounded,
                                                      size: 120,
                                                      color: gold,
                                                    ))
                                            : ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(24),
                                                child: QrImageView(
                                                  data: ticket.qrData,
                                                  size: 326,
                                                  padding: const EdgeInsets.all(
                                                    38,
                                                  ),
                                                  backgroundColor: ivory,
                                                  eyeStyle: const QrEyeStyle(
                                                    eyeShape: QrEyeShape.square,
                                                    color: Color(0xff321708),
                                                  ),
                                                  dataModuleStyle:
                                                      const QrDataModuleStyle(
                                                        dataModuleShape:
                                                            QrDataModuleShape
                                                                .circle,
                                                        color: Color(
                                                          0xff321708,
                                                        ),
                                                      ),
                                                  semanticsLabel: '电视登录二维码',
                                                ),
                                              ),
                                      ),
                                      const SizedBox(height: 30),
                                      Semantics(
                                        liveRegion: true,
                                        child: label(
                                          _notice ??
                                              (connecting
                                                  ? '正在确认连接…'
                                                  : ticket == null
                                                  ? '正在获取登录二维码…'
                                                  : '配对码   ${ticket.displayCode}'),
                                          24,
                                          color: gold,
                                          spacing: 2,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      label(
                                        ticket?.discoveryId == null
                                            ? '请使用桌游助手扫码'
                                            : '附近设备  ·  ${NearbyTv.label(ticket!.discoveryId!)}',
                                        16,
                                        color: muted,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 42),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: gold,
                            size: 28,
                          ),
                          label(
                            skip ? '按确认键跳过扫码  ·  使用遥控器直接进入首页' : '按返回键回到连接页面',
                            16,
                            color: muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
