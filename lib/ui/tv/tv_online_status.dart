import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../features/television/tv_controller.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/television/tv_lan_protocol.dart';

/// Keeps this TV view discoverable while it is visible and signed in.
class TvOnlineStatus extends StatefulWidget {
  const TvOnlineStatus({
    super.key,
    required this.account,
    required this.dispatch,
    this.deviceId,
    this.kind,
    this.lan,
    this.onStatusChanged,
  });

  final TvController account;
  final Future<void> Function(TvRemoteCommand) dispatch;
  final String? deviceId;
  final TvDeviceKind? kind;
  final TvLanPeer? lan;
  final void Function(bool connected, String onlineLabel)? onStatusChanged;

  @override
  State<TvOnlineStatus> createState() => _TvOnlineStatusState();
}

class _TvOnlineStatusState extends State<TvOnlineStatus>
    with WidgetsBindingObserver {
  late final _id = widget.deviceId ?? const Uuid().v4();
  late final TvController _account;
  late final String? _scope;
  Future<void> _heartbeatWork = Future.value();
  Timer? _nextHeartbeat;
  Timer? _nextRead;
  int _generation = 0;
  int? _confirmedGeneration;
  bool _visible = false;
  bool _started = false;
  bool _reading = false;
  bool? _connected;
  String? _remoteId;

  @override
  void initState() {
    super.initState();
    _account = widget.account;
    _scope = _account.currentAccountScope;
    WidgetsBinding.instance.addObserver(this);
    _setVisibility(WidgetsBinding.instance.lifecycleState);
    final label = NearbyTv.label(_id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onStatusChanged?.call(false, label);
    });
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
    _nextHeartbeat?.cancel();
    _nextRead?.cancel();
    if (visible) {
      _started = true;
      _scheduleHeartbeat(generation);
    }
    // A brief background transition leaves the session available until its
    // server timeout. Exiting the TV workspace still unregisters it below.
  }

  bool _current(int generation) =>
      mounted &&
      _visible &&
      generation == _generation &&
      _scope == _account.currentAccountScope;

  void _scheduleHeartbeat(int generation) {
    _heartbeatWork = _heartbeatWork.then((_) async {
      if (!_current(generation)) return;
      try {
        final state = await _account.heartbeatOnlineTv(
          _id,
          kind: widget.kind,
          lan: widget.lan,
        );
        if (!_current(generation)) return;
        _confirmedGeneration = generation;
        _updateConnection(state.connected, state.remoteId);
        _scheduleRead(generation);
      } catch (_) {
        // Keep the last confirmed connection during a transport failure.
      }
      if (!_current(generation)) return;
      _nextHeartbeat = Timer(
        const Duration(seconds: 5),
        () => _scheduleHeartbeat(generation),
      );
    });
  }

  void _scheduleRead(
    int generation, [
    Duration delay = const Duration(milliseconds: 450),
  ]) {
    if (!_current(generation) ||
        _confirmedGeneration != generation ||
        _remoteId == null ||
        _reading ||
        _nextRead?.isActive == true) {
      return;
    }
    _nextRead = Timer(delay, () => unawaited(_readCommands(generation)));
  }

  Future<void> _readCommands(int generation) async {
    final remote = _remoteId;
    if (!_current(generation) || remote == null) return;
    _reading = true;
    var delay = const Duration(milliseconds: 450);
    try {
      final commands = await _account.readTvRemote(_id, remote);
      for (var index = 0; index < commands.length; index++) {
        if (!_current(generation) || _remoteId != remote) return;
        final command = commands[index];
        try {
          await widget.dispatch(command);
        } catch (_) {
          // An unavailable game or cancelled navigation does not discard later commands.
        }
        if (index + 1 < commands.length) {
          await WidgetsBinding.instance.endOfFrame;
        }
      }
    } catch (_) {
      // The heartbeat confirms whether the remote session still exists.
      delay = const Duration(seconds: 2);
    } finally {
      _reading = false;
      _scheduleRead(_generation, delay);
    }
  }

  void _updateConnection(bool? connected, String? remoteId) {
    final showNotice =
        connected == true && (_connected != true || _remoteId != remoteId);
    if (_connected != connected || _remoteId != remoteId) {
      setState(() {
        _connected = connected;
        _remoteId = remoteId;
      });
      widget.onStatusChanged?.call(connected == true, NearbyTv.label(_id));
    }
    if (!showNotice || widget.onStatusChanged != null) return;
    final copy = _account.copy;
    final name = _account.displayName;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const CircleAvatar(child: Icon(Icons.person_outline)),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                copy.localized('$name 的手机已连接', '$name’s phone connected'),
              ),
            ),
          ],
        ),
      ),
    );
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
    _nextHeartbeat?.cancel();
    _nextRead?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_started) unawaited(_heartbeatWork.then((_) => _stop()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connected;
    final copy = _account.copy;
    final label = NearbyTv.label(_id);
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CircleAvatar(radius: 16, child: Icon(Icons.person_outline)),
            const SizedBox(height: 6),
            Text(
              _account.displayName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
            if (connected != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  connected
                      ? copy.localized('已连接 · $label', 'Connected · $label')
                      : copy.localized('在线 · $label', 'Online · $label'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
