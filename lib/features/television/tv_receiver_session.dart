import 'dart:async';
import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/widgets.dart';
import '../identity/services/tv_pairing_client.dart';
import 'tv_lan_discovery.dart';
import 'tv_lan_receiver.dart';
import 'tv_lan_store.dart';

/// Own one listener for the foreground TV, including Wi-Fi address changes.
class TvReceiverSession extends ChangeNotifier with WidgetsBindingObserver {
  TvReceiverSession(this.dispatch) {
    WidgetsBinding.instance.addObserver(this);
    _setActive(true);
  }
  final Future<void> Function(TvRemoteCommand) dispatch;
  TvLanReceiver? receiver;
  BonsoirBroadcast? _broadcast;
  Timer? _timer;
  bool _active = false;
  int _generation = 0;
  Future<void> _work = Future.value();
  bool failed = false;
  int paired = 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.inactive) {
      _setActive(state == AppLifecycleState.resumed);
    }
  }

  void _setActive(bool value) {
    if (_active == value) return;
    _active = value;
    _timer?.cancel();
    final epoch = ++_generation;
    _work = _work.then((_) async {
      final old = receiver;
      receiver = null;
      await _stopBroadcast();
      try {
        await old?.close();
      } catch (_) {}
      if (value && epoch == _generation) await _refresh(epoch);
    });
  }

  Future<void> _stopBroadcast() async {
    final old = _broadcast;
    _broadcast = null;
    try {
      await old?.stop().timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  Future<void> _refresh(int epoch) async {
    try {
      final id = await TvLanStore.deviceId();
      if (epoch != _generation) return;
      final oldHost = receiver?.peer?.host;
      if (receiver == null) {
        receiver = await TvLanReceiver.start(
          deviceId: id,
          name: 'Android TV · ${NearbyTv.label(id)}',
          dispatch: dispatch,
        );
        receiver!.onPaired = () {
          if (_active && epoch == _generation) {
            paired++;
            notifyListeners();
          }
        };
      } else {
        await receiver!.refreshAddress();
      }
      if (epoch != _generation) return;
      final peer = receiver!.peer;
      if (oldHost != peer?.host) await _stopBroadcast();
      failed = false;
      if (epoch != _generation) return;
      notifyListeners();
      if (peer != null && _broadcast == null && canDiscoverLocalTvs) {
        _broadcast = tvAdvertisement(peer);
        try {
          await advertiseLocalTv(_broadcast!);
        } catch (_) {
          await _stopBroadcast();
        }
      }
    } catch (_) {
      if (epoch == _generation) {
        failed = true;
        notifyListeners();
      }
    } finally {
      if (epoch == _generation && _active) {
        _timer = Timer(const Duration(seconds: 10), () {
          _work = _refresh(epoch);
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _setActive(false);
    super.dispose();
  }
}
