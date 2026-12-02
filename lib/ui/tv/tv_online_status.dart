import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../features/identity/services/account_service.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../shared/documents/document_page_intent.dart';

/// Keeps this TV view discoverable while it is visible and signed in.
class TvOnlineStatus extends StatefulWidget {
  const TvOnlineStatus({
    super.key,
    required this.account,
    required this.focusContent,
    required this.onDiscover,
    required this.onLaunch,
  });

  final AccountService account;
  final VoidCallback focusContent;
  final VoidCallback onDiscover;
  final ValueChanged<TvLaunchRequest> onLaunch;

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
  String? _remoteId;
  int _readsUntilHeartbeat = 0;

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
      _readsUntilHeartbeat = 0;
      _scheduleHeartbeat(generation);
    } else {
      setState(() {
        _connected = null;
        _remoteId = null;
      });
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
      final remote = _remoteId;
      try {
        if (remote != null && _readsUntilHeartbeat > 0) {
          _readsUntilHeartbeat--;
          final commands = await _account.readTvRemote(_id, remote);
          for (var index = 0; index < commands.length; index++) {
            if (!_current(generation)) return;
            final command = commands[index];
            if (command.key case final key?) await _handleKey(key);
            if (command.launch case final launch?) widget.onLaunch(launch);
            if (index + 1 < commands.length) {
              await WidgetsBinding.instance.endOfFrame;
            }
          }
        } else {
          final state = await _account.heartbeatOnlineTv(_id);
          if (!_current(generation)) return;
          _readsUntilHeartbeat = 10;
          _updateConnection(state.connected, state.remoteId);
        }
      } on AppClientFailure catch (error) {
        if (!_current(generation)) return;
        if (error.status == 404 && remote != null) {
          _updateConnection(false, null);
        } else {
          _updateConnection(null, null);
        }
      } catch (_) {
        if (_current(generation)) _updateConnection(null, null);
      }
      if (!_current(generation)) return;
      _next = Timer(
        _remoteId == null
            ? const Duration(seconds: 5)
            : const Duration(milliseconds: 450),
        () => _scheduleHeartbeat(generation),
      );
    });
  }

  void _updateConnection(bool? connected, String? remoteId) {
    final showNotice =
        connected == true && (_connected != true || _remoteId != remoteId);
    if (_connected != connected || _remoteId != remoteId) {
      setState(() {
        _connected = connected;
        _remoteId = remoteId;
      });
    }
    if (!showNotice) return;
    final copy = _account.controller.copy;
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

  Future<void> _handleKey(TvRemoteKey key) async {
    if (key == TvRemoteKey.home) {
      widget.onDiscover();
      return;
    }
    final navigator = Navigator.of(context);
    final focusManager = FocusManager.instance;
    var node = focusManager.primaryFocus;
    if ((node == null || node is FocusScopeNode) &&
        ModalRoute.isCurrentOf(context) == true &&
        key != TvRemoteKey.back) {
      widget.focusContent();
      focusManager.applyFocusChangesIfNeeded();
      node = focusManager.primaryFocus;
    }
    final focus = node?.context;
    if (node == null ||
        focus == null ||
        Navigator.maybeOf(focus) != navigator) {
      return;
    }
    if (key == TvRemoteKey.back) {
      await navigator.maybePop();
      return;
    }
    if (key == TvRemoteKey.previousPage || key == TvRemoteKey.nextPage) {
      final result = Actions.maybeInvoke(
        focus,
        DocumentPageIntent(key == TvRemoteKey.previousPage ? -1 : 1),
      );
      if (result is Future<void>) await result;
      return;
    }
    final (physical, logical) = switch (key) {
      TvRemoteKey.up => (
        PhysicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowUp,
      ),
      TvRemoteKey.down => (
        PhysicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
      ),
      TvRemoteKey.left => (
        PhysicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowLeft,
      ),
      TvRemoteKey.right => (
        PhysicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
      ),
      TvRemoteKey.select => (
        PhysicalKeyboardKey.select,
        LogicalKeyboardKey.select,
      ),
      TvRemoteKey.back ||
      TvRemoteKey.home ||
      TvRemoteKey.previousPage ||
      TvRemoteKey.nextPage => throw StateError(
        'The active TV route handles this command',
      ),
    };
    final event = KeyDownEvent(
      physicalKey: physical,
      logicalKey: logical,
      timeStamp: Duration.zero,
    );
    // Use the focused TV control and its Flutter shortcuts without changing
    // the platform keyboard state.
    for (final target in [node, ...node.ancestors]) {
      final result = target.onKeyEvent?.call(target, event);
      if (result == KeyEventResult.handled ||
          result == KeyEventResult.skipRemainingHandlers) {
        break;
      }
    }
    focusManager.applyFocusChangesIfNeeded();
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
    final copy = _account.controller.copy;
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
