import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../features/identity/services/account_service.dart';
import '../../features/identity/services/tv_pairing_client.dart';

/// Keeps this TV view discoverable while it is visible and signed in.
class TvOnlineStatus extends StatefulWidget {
  const TvOnlineStatus({super.key, required this.account});

  final AccountService account;

  @override
  State<TvOnlineStatus> createState() => _TvOnlineStatusState();
}

class _TvOnlineStatusState extends State<TvOnlineStatus>
    with WidgetsBindingObserver {
  final _id = const Uuid().v4();
  late final AccountService _account;
  late final String? _scope;
  Future<void> _work = Future.value();
  Timer? _next;
  int _generation = 0;
  bool _visible = false;
  bool? _connected;

  @override
  void initState() {
    super.initState();
    _account = widget.account;
    _scope = _account.currentAccountScope;
    WidgetsBinding.instance.addObserver(this);
    _setVisibility(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _setVisibility(state);

  void _setVisibility(AppLifecycleState? state) {
    final visible =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (_visible == visible) return;
    _visible = visible;
    final generation = ++_generation;
    _next?.cancel();
    if (visible) {
      _scheduleHeartbeat(generation);
    } else {
      setState(() => _connected = null);
      _work = _work.then((_) => _stop());
    }
  }

  bool _current(int generation) =>
      mounted &&
      generation == _generation &&
      _scope == _account.currentAccountScope;

  void _scheduleHeartbeat(int generation) {
    _work = _work.then((_) async {
      if (!_current(generation)) return;
      bool? connected;
      try {
        connected = await _account.heartbeatOnlineTv(_id);
      } catch (_) {
        // Older services continue to support the separate QR pairing flow.
      }
      if (!_current(generation)) return;
      if (_connected != connected) setState(() => _connected = connected);
      _next = Timer(
        const Duration(seconds: 5),
        () => _scheduleHeartbeat(generation),
      );
    });
  }

  Future<void> _stop() async {
    if (_scope != _account.currentAccountScope) return;
    try {
      await _account.stopOnlineTv(_id);
    } catch (_) {
      // The server expires the TV when it stops receiving heartbeats.
    }
  }

  @override
  void dispose() {
    ++_generation;
    _next?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_visible) unawaited(_work.then((_) => _stop()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connected;
    if (connected == null) return const SizedBox.shrink();
    final copy = _account.controller.copy;
    final label = NearbyTv.label(_id);
    return Semantics(
      liveRegion: true,
      child: Text(
        connected
            ? copy.localized('已连接 · $label', 'Connected · $label')
            : copy.localized('在线 · $label', 'Online · $label'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
