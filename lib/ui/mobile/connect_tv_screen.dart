import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../features/identity/services/account_service.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/television/tv_lan_discovery.dart';
import '../../features/television/tv_lan_protocol.dart';
import '../../features/television/tv_lan_store.dart';
import '../shared/account_screen.dart';
import 'tv_remote_screen.dart';
import 'connected_tv_card.dart';

class ConnectTvScreen extends StatefulWidget {
  const ConnectTvScreen({
    super.key,
    required this.account,
    this.launch,
    this.initialPairing,
  });
  final AccountService account;
  final TvLaunchRequest? launch;
  final TvLanPairing? initialPairing;

  @override
  State<ConnectTvScreen> createState() => _ConnectTvScreenState();
}

class _ConnectTvScreenState extends State<ConnectTvScreen>
    with WidgetsBindingObserver {
  final _discovery = TvLanDiscovery();
  late final _updates = Listenable.merge([_account.tvRemote, _discovery]);
  TvLanPeer? _previous;
  bool get _wantDiscovery =>
      _account.tvRemote.connection == null || _choosingAnother;

  void _syncDiscovery() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final foreground =
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    if (foreground && _wantDiscovery) {
      unawaited(_discovery.start());
    } else {
      unawaited(_discovery.stop());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncDiscovery();

  Future<void> _loadPrevious() async {
    try {
      final peer = await TvLanStore.previous();
      if (mounted) setState(() => _previous = peer);
    } catch (_) {
      // The current device list and manual connection can still be used.
    }
  }

  final _code = TextEditingController();
  late Future<List<ConnectedTv>> _devices;
  late Future<List<NearbyTv>> _nearby;
  late Future<List<OnlineTv>> _online;
  Future<List<OnlineTv>>? _onlineLoad;
  Timer? _onlineTimer;
  bool _busy = false;
  bool _choosingAnother = false;
  String? _pendingRemoteTv;
  String? _message;
  AccountService get _account => widget.account;

  @override
  void initState() {
    super.initState();
    _scope = _account.currentAccountScope;
    _account.addListener(_accountChanged);
    _account.tvRemote.addListener(_syncDiscovery);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadPrevious());
    _syncDiscovery();
    _devices = _account.tvRemote.connection == null
        ? _loadDevices()
        : Future.value(const []);
    _nearby = _account.tvRemote.connection == null
        ? _loadNearby()
        : Future.value(const []);
    _online = _account.tvRemote.connection == null
        ? _loadOnline()
        : Future.value(const []);
    _onlineTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (!_busy &&
          _account.isSignedIn &&
          (_account.tvRemote.connection == null || _choosingAnother) &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
          ModalRoute.isCurrentOf(context) != false) {
        setState(() {
          _online = _loadOnline();
        });
      }
    });
  }

  // Discovery can be hidden by the remote route before requests finish.
  // Keep errors observed; FutureBuilder still receives and displays them.
  Future<List<ConnectedTv>> _loadDevices() {
    final load = _account.isSignedIn
        ? _account.connectedTvs()
        : Future<List<ConnectedTv>>.value(const []);
    load.ignore();
    return load;
  }

  Future<List<NearbyTv>> _loadNearby() {
    final load = _account.isSignedIn
        ? _account.nearbyTvs()
        : Future<List<NearbyTv>>.value(const []);
    load.ignore();
    return load;
  }

  Future<List<OnlineTv>> _loadOnline() {
    if (!_account.isSignedIn) return Future.value(const []);
    final current = _onlineLoad;
    if (current != null) return current;
    late final Future<List<OnlineTv>> load;
    load = _account.onlineTvs().whenComplete(() {
      if (identical(_onlineLoad, load)) _onlineLoad = null;
    });
    load.ignore();
    return _onlineLoad = load;
  }

  String? _scope;
  void _accountChanged() {
    final scope = _account.currentAccountScope;
    if (_scope == scope) return;
    setState(() {
      _scope = scope;
      _devices = _loadDevices();
      _nearby = _loadNearby();
      _onlineLoad = null;
      _online = _loadOnline();
      _message = null;
      _choosingAnother = false;
      _code.clear();
    });
  }

  @override
  void dispose() {
    _onlineTimer?.cancel();
    _account.removeListener(_accountChanged);
    _account.tvRemote.removeListener(_syncDiscovery);
    WidgetsBinding.instance.removeObserver(this);
    _discovery.dispose();
    _code.dispose();
    super.dispose();
  }

  String _kind(TvDeviceKind kind) => switch (kind) {
    TvDeviceKind.web => _account.controller.copy.localized(
      '网页全屏',
      'Web fullscreen',
    ),
    TvDeviceKind.android => 'Android TV',
    TvDeviceKind.windows => 'Windows TV',
  };

  Future<void> _connectTo({
    OnlineTv? online,
    TvLanPeer? peer,
    String? code,
  }) async {
    if (_busy || (online == null && peer == null)) return;
    final copy = _account.controller.copy;
    final scope = _scope;
    bool active() =>
        mounted && scope == _scope && ModalRoute.isCurrentOf(context) == true;
    setState(() {
      _busy = true;
      _pendingRemoteTv = online?.id ?? peer?.id ?? 'manual';
      _message = null;
    });
    String? relayId;
    OnlineTv? fallback = online;
    bool handedOff = false;
    try {
      String? label;
      var viaLocal = false;
      final candidate = peer ?? online?.lan;
      if (candidate != null) {
        try {
          final local = await _account.connectLocalTv(
            candidate,
            code: code,
            active: active,
            requestCode: () => mounted && scope == _scope
                ? _requestLocalCode()
                : Future.value(),
          );
          handedOff = true;
          viaLocal = true;
          _previous = local;
          label =
              local.name ??
              '${copy.localized('电视', 'TV')} · ${NearbyTv.label(local.id!)}';
        } on TvLanFault catch (error) {
          if (error.code != TvLanFault.unavailable) rethrow;
          if (fallback == null &&
              candidate.id != null &&
              active() &&
              _account.isSignedIn) {
            try {
              fallback = (await _loadOnline())
                  .where((tv) => tv.id == candidate.id)
                  .firstOrNull;
            } catch (_) {
              // NAS availability is independent of the local route failure.
            }
          }
          if (fallback == null) rethrow;
        }
      }
      if (!active()) return;
      if (!viaLocal && fallback != null) {
        relayId = await _account.connectOnlineTv(fallback);
        if (!active()) return;
        if (relayId == null) {
          _message = copy.localized(
            '当前电视或服务尚未支持手机遥控。',
            'Phone remote control is unavailable on this TV or service.',
          );
          return;
        }
        if (!await _waitForRemote(fallback.id, relayId, scope)) {
          _message = copy.localized(
            '电视没有响应，请重试。',
            'The TV did not respond. Try again.',
          );
          return;
        }
        if (!active()) return;
        _account.tvRemote.attach(fallback.id, relayId);
        handedOff = true;
        label = '${_kind(fallback.kind)} · ${NearbyTv.label(fallback.id)}';
      }
      final connection = _account.tvRemote.connection;
      if (!mounted || connection == null || label == null || !active()) return;
      setState(() {
        _choosingAnother = false;
        _message = null;
      });
      _syncDiscovery();
      if (widget.launch case final launch?) {
        await _account.sendTvLaunch(
          connection.tvId,
          connection.remoteId,
          launch,
        );
        if (!mounted || !active()) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(copy.localized('已发送到电视', 'Sent to TV'))),
        );
        Navigator.of(context).pop();
        return;
      }
      // Open the controller immediately, but leave the application session
      // attached when the user returns to the device picker.
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => TvRemoteScreen(
            account: _account,
            tvId: connection.tvId,
            remoteId: connection.remoteId,
            deviceLabel: label!,
          ),
        ),
      );
    } catch (error) {
      if (mounted && scope == _scope) {
        _message = handedOff
            ? copy.localized('发送失败，请返回重试', 'Could not send. Go back and retry.')
            : switch (error) {
                TvLanFault(code: TvLanFault.invalidCode) => copy.localized(
                  '配对码不正确或已失效，请在电视上重新生成。',
                  'The pairing code is invalid or expired. Generate a new one on the TV.',
                ),
                TvLanFault(code: TvLanFault.pairingRequired) => copy.localized(
                  '电视尚未配对。',
                  'The TV is not paired.',
                ),
                TvLanFault(code: TvLanFault.wrongDevice) => copy.localized(
                  '这个地址上的电视已变更。',
                  'The TV at this address has changed.',
                ),
                TvLanFault(code: TvLanFault.unavailable) => copy.localized(
                  '无法直连电视，请检查地址和浏览器的局域网权限。',
                  'Could not reach the TV. Check the address and browser local network permission.',
                ),
                AppClientFailure(status: 404) => copy.localized(
                  '电视已离线，请重试。',
                  'The TV is offline. Try again.',
                ),
                _ => copy.localized(
                  '连接失败，请重试。',
                  'Could not connect. Try again.',
                ),
              };
      }
    } finally {
      if (!handedOff &&
          relayId != null &&
          fallback != null &&
          scope == _account.currentAccountScope) {
        unawaited(
          _account
              .disconnectTvRemote(fallback.id, relayId)
              .catchError((Object _) {}),
        );
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _pendingRemoteTv = null;
          if (scope == _scope && _wantDiscovery) {
            _onlineLoad = null;
            _online = _loadOnline();
          }
        });
      }
    }
  }

  Future<String?> _requestLocalCode() => _inputDialog(
    title: _account.controller.copy.localized(
      '输入局域网配对码',
      'Enter local TV code',
    ),
    helper: _account.controller.copy.localized(
      '在电视打开「局域网配对」，输入显示的六位数字。',
      'Open Local TV pairing on the TV and enter its six-digit code.',
    ),
    validate: (value) => tvLanCodePattern.hasMatch(value),
    keyboard: TextInputType.number,
  );

  Future<String?> _inputDialog({
    required String title,
    required bool Function(String) validate,
    String? helper,
    TextInputType? keyboard,
  }) {
    final copy = _account.controller.copy;
    var input = '';
    return showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: TextField(
            autofocus: true,
            keyboardType: keyboard,
            decoration: InputDecoration(helperText: helper, helperMaxLines: 3),
            onChanged: (value) => setDialogState(() => input = value.trim()),
            onSubmitted: (_) {
              if (validate(input)) Navigator.of(dialog).pop(input);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: Text(copy.back),
            ),
            FilledButton(
              onPressed: validate(input)
                  ? () => Navigator.of(dialog).pop(input)
                  : null,
              child: Text(copy.localized('连接', 'Connect')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _manual() async {
    final copy = _account.controller.copy;
    final address = await _inputDialog(
      title: copy.localized('输入电视地址', 'Enter TV address'),
      helper: '192.168.1.50:8765',
      validate: (value) {
        try {
          TvLanPeer.manual(value);
          return true;
        } on FormatException {
          return false;
        }
      },
      keyboard: TextInputType.url,
    );
    if (address != null && mounted) {
      await _connectTo(peer: TvLanPeer.manual(address));
    }
  }

  Future<bool> _waitForRemote(String tvId, String id, String? scope) async {
    final elapsed = Stopwatch()..start();
    for (var attempt = 0; attempt < 10; attempt++) {
      if (!mounted ||
          scope != _scope ||
          elapsed.elapsed >= const Duration(seconds: 14)) {
        return false;
      }
      if (await _account.tvRemoteStatus(tvId, id)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 750));
    }
    return false;
  }

  Future<void> _requestLogin(NearbyTv tv) async {
    if (_busy) return;
    final copy = _account.controller.copy;
    final scope = _account.currentAccountScope;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _account.requestNearbyTv(tv);
      if (!mounted || scope != _account.currentAccountScope) return;
      setState(() {
        _message = copy.localized(
          '已发送登录请求，请查看电视屏幕。',
          'Request sent. Check your TV screen.',
        );
        _nearby = _loadNearby();
      });
    } catch (error) {
      if (!mounted || scope != _account.currentAccountScope) return;
      setState(() {
        _message = error is AppClientFailure && error.status == 404
            ? copy.localized(
                '电视已停止等待，请刷新后重试',
                'The TV is no longer waiting. Refresh and try again.',
              )
            : copy.localized(
                '发送失败，请重试',
                'Could not send the request. Try again.',
              );
        _nearby = _loadNearby();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => _TvQrScanner(account: _account)),
    );
    if (code == null || !mounted) return;
    if (TvLanPairing.parse(code) case final pairing?) {
      await _connectTo(peer: pairing.peer, code: pairing.code);
    } else if (_account.isSignedIn) {
      _code.text = code;
      await _connect();
    } else {
      final copy = _account.controller.copy;
      setState(
        () => _message = copy.localized(
          '此二维码用于登录电视，请先登录手机账号。',
          'This QR code signs the TV in. Sign in on your phone first.',
        ),
      );
    }
  }

  Future<void> _connect() async {
    if (_busy) return;
    final copy = _account.controller.copy;
    final code = parseTvPairingCode(_code.text);
    if (code == null) {
      setState(
        () => _message = copy.localized(
          '请输入电视显示的 8 位配对码',
          'Enter the 8-character code shown on your TV',
        ),
      );
      return;
    }
    final scope = _account.currentAccountScope;
    setState(() {
      _message = null;
      _busy = true;
    });
    try {
      final kind = await _account.inspectTv(code);
      if (!mounted || scope != _account.currentAccountScope) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(copy.localized('确认电视登录', 'Confirm TV sign-in')),
          content: Text(
            copy.localized(
              '使用「${_account.displayName}」登录 ${_kind(kind)}。请核对电视显示的配对码 ${code.substring(0, 4)}-${code.substring(4)}。',
              'Sign in to ${_kind(kind)} as ${_account.displayName}. Check that the TV shows ${code.substring(0, 4)}-${code.substring(4)}.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(copy.back),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy.localized('确认登录', 'Confirm sign-in')),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          scope != _account.currentAccountScope) {
        return;
      }
      await _account.approveTv(code);
      if (mounted && scope == _account.currentAccountScope) {
        setState(() {
          _code.clear();
          _message = copy.localized(
            '已授权。电视登录后可下拉刷新设备列表。',
            'Approved. Refresh the device list after the TV signs in.',
          );
          _devices = _loadDevices();
        });
      }
    } catch (error) {
      if (mounted && scope == _account.currentAccountScope) {
        setState(
          () => _message = error is AppClientFailure && error.status == 404
              ? copy.localized(
                  '找不到此配对码，或配对码已失效',
                  'Pairing code not found or expired',
                )
              : copy.localized(
                  '连接电视失败，请重试',
                  'Could not connect to the TV. Try again.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(ConnectedTv tv) async {
    if (_busy) return;
    final copy = _account.controller.copy;
    final scope = _account.currentAccountScope;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(copy.localized('撤销电视登录', 'Revoke TV sign-in')),
        content: Text(
          copy.localized(
            '要将这台 ${_kind(tv.kind)} 退出当前账号吗？',
            'Sign this ${_kind(tv.kind)} out?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(copy.back),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy.localized('撤销', 'Revoke')),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _busy ||
        scope != _account.currentAccountScope) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _account.revokeTv(tv.id);
      if (mounted && scope == _account.currentAccountScope) {
        setState(() {
          _message = copy.localized('已撤销电视登录', 'TV sign-in revoked');
          _devices = _loadDevices();
        });
      }
    } catch (_) {
      if (mounted && scope == _account.currentAccountScope) {
        setState(
          () => _message = copy.localized(
            '撤销失败，请重试',
            'Could not revoke sign-in. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _updates,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final copy = _account.controller.copy;
    final connection = _account.tvRemote.connection;
    if (connection != null &&
        !_choosingAnother &&
        _pendingRemoteTv == null &&
        (widget.initialPairing == null ||
            widget.initialPairing?.peer.id == connection.tvId)) {
      return Scaffold(
        appBar: AppBar(title: Text(copy.localized('连接电视', 'Connect a TV'))),
        body: _pageBody(
          ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const ConnectedTvCard(),
              if (_message case final message?)
                Semantics(liveRegion: true, child: Text(message)),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _choosingAnother = true;
                        _devices = _loadDevices();
                        _nearby = _loadNearby();
                        _online = _loadOnline();
                        _syncDiscovery();
                      }),
                icon: const Icon(Icons.swap_horiz),
                label: Text(copy.localized('切换电视', 'Switch TV')),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        try {
                          await _account.disconnectTvRemote(
                            connection.tvId,
                            connection.remoteId,
                          );
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  copy.localized(
                                    '断开失败，请重试',
                                    'Could not disconnect. Try again.',
                                  ),
                                ),
                              ),
                            );
                          }
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                child: Text(copy.localized('退出连接', 'Disconnect')),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.launch == null
              ? copy.localized('连接电视', 'Connect a TV')
              : copy.localized('选择电视', 'Choose a TV'),
        ),
        actions: [
          if (_choosingAnother)
            TextButton(
              onPressed: _busy
                  ? null
                  : () {
                      setState(() => _choosingAnother = false);
                      _syncDiscovery();
                    },
              child: Text(copy.localized('取消切换', 'Cancel switch')),
            ),
        ],
      ),
      body: _pageBody(
        RefreshIndicator(
          onRefresh: () async {
            setState(() {
              _devices = _loadDevices();
              _nearby = _loadNearby();
              _online = _loadOnline();
            });
            try {
              await Future.wait([_devices, _nearby, _online]);
            } catch (_) {
              /* Rendered below. */
            }
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                copy.localized('可用电视', 'Available TVs'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              FutureBuilder<List<OnlineTv>>(
                key: ValueKey(_scope),
                future: _online,
                builder: (context, snapshot) {
                  final online = {
                    for (final tv in snapshot.data ?? const <OnlineTv>[])
                      tv.id: tv,
                  };
                  final recent = _previous;
                  final discovered = {
                    for (final peer in _discovery.peers) peer.id!: peer,
                    if (recent?.id case final id?)
                      if (!_discovery.peers.any((peer) => peer.id == id) &&
                          online[id]?.lan == null)
                        id: recent!,
                  };
                  final ids = {...online.keys, ...discovered.keys};
                  if (ids.isEmpty &&
                      snapshot.connectionState != ConnectionState.done) {
                    return const LinearProgressIndicator();
                  }
                  if (ids.isEmpty) {
                    return Text(
                      snapshot.hasError
                          ? copy.localized(
                              '暂时无法读取在线电视。',
                              'Could not load online TVs.',
                            )
                          : copy.localized(
                              '可扫码或输入电视地址。',
                              'Scan a QR code or enter the TV address.',
                            ),
                    );
                  }
                  return Column(
                    children: [
                      for (final id in ids)
                        _deviceTile(
                          id,
                          online[id],
                          discovered[id],
                          recent?.id == id,
                        ),
                    ],
                  );
                },
              ),
              if (!_account.isSignedIn)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => const AccountScreen(),
                          ),
                        ),
                  child: Text(
                    copy.localized('登录以查看账号在线电视', 'Sign in for online TVs'),
                  ),
                ),
              if (widget.initialPairing case final pairing?)
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () =>
                            _connectTo(peer: pairing.peer, code: pairing.code),
                  icon: const Icon(Icons.tv),
                  label: Text(
                    copy.localized(
                      '连接电视 · ${NearbyTv.label(pairing.peer.id!)}',
                      'Connect TV · ${NearbyTv.label(pairing.peer.id!)}',
                    ),
                  ),
                ),
              if (connection == null)
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _scan,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: Text(copy.localized('扫描电视二维码', 'Scan TV QR code')),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _manual,
                      icon: const Icon(Icons.lan_outlined),
                      label: Text(copy.localized('输入电视地址', 'Enter TV address')),
                    ),
                  ],
                ),
              if (_account.isSignedIn)
                FutureBuilder<List<NearbyTv>>(
                  future: _nearby,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    if (snapshot.hasError) {
                      return Text(
                        copy.localized(
                          '暂时无法查找附近电视，可刷新重试或使用配对码。',
                          'Could not find nearby TVs. Refresh or use a pairing code.',
                        ),
                      );
                    }
                    final devices = snapshot.data ?? const [];
                    if (devices.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Column(
                      children: [
                        for (final tv in devices)
                          ListTile(
                            leading: const Icon(Icons.tv),
                            title: Text(
                              '${_kind(tv.kind)} · ${NearbyTv.label(tv.id)}',
                            ),
                            subtitle: Text(
                              copy.localized(
                                '附近电视 · 用手机登录',
                                'Nearby · Sign in with phone',
                              ),
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: _busy ? null : () => _requestLogin(tv),
                          ),
                      ],
                    );
                  },
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_message case final message?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Semantics(liveRegion: true, child: Text(message)),
                ),
              if (connection == null && _account.isSignedIn) ...[
                const SizedBox(height: 18),
                Text(
                  copy.localized('用账号登录电视', 'Sign in to the TV'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _code,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  onSubmitted: _busy ? null : (_) => _connect(),
                  decoration: InputDecoration(
                    labelText: copy.localized(
                      '输入电视配对码',
                      'Enter TV pairing code',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton(
                    onPressed: _busy ? null : _connect,
                    child: Text(copy.localized('继续', 'Continue')),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              if (_account.isSignedIn)
                ExpansionTile(
                  maintainState: true,
                  title: Text(copy.localized('管理电视登录', 'Manage TV sign-ins')),
                  leading: const Icon(Icons.manage_accounts_outlined),
                  children: [
                    FutureBuilder<List<ConnectedTv>>(
                      future: _devices,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        if (snapshot.hasError) {
                          return Text(
                            copy.localized(
                              '无法读取设备列表',
                              'Could not load devices',
                            ),
                          );
                        }
                        final devices = snapshot.data ?? const [];
                        if (devices.isEmpty) {
                          return Text(
                            copy.localized(
                              '暂无电视登录授权',
                              'No TV sign-in permissions',
                            ),
                          );
                        }
                        final locale = MaterialLocalizations.of(context);
                        return Column(
                          children: [
                            for (final tv in devices)
                              ListTile(
                                leading: const Icon(Icons.tv),
                                title: Text(_kind(tv.kind)),
                                subtitle: Text(
                                  '${locale.formatShortDate(tv.createdAt.toLocal())} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(tv.createdAt.toLocal()))}',
                                ),
                                trailing: TextButton(
                                  onPressed: _busy ? null : () => _revoke(tv),
                                  child: Text(copy.localized('撤销', 'Revoke')),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _deviceTile(
    String id,
    OnlineTv? online,
    TvLanPeer? local,
    bool recent,
  ) {
    final copy = _account.controller.copy;
    final candidate = local ?? online?.lan;
    final status = _pendingRemoteTv == id
        ? OnlineTvStatus.connecting
        : online?.status;
    final name =
        candidate?.name ??
        '${online == null ? copy.localized('电视', 'TV') : _kind(online.kind)} · ${NearbyTv.label(id)}';
    return ListTile(
      key: ValueKey(id),
      leading: const Icon(Icons.tv),
      title: Text(name),
      subtitle: Text(
        candidate != null
            ? recent &&
                      online == null &&
                      !_discovery.peers.any((peer) => peer.id == id)
                  ? copy.localized('上次连接', 'Last connected')
                  : copy.localized('优先局域网直连', 'Local connection preferred')
            : copy.localized('同账号在线', 'Online on this account'),
      ),
      trailing: Text(switch (status) {
        OnlineTvStatus.connecting => copy.localized('正在连接…', 'Connecting…'),
        OnlineTvStatus.connected => copy.localized('已连接', 'Connected'),
        _ => copy.localized('连接', 'Connect'),
      }),
      onTap: !_busy && status != OnlineTvStatus.connecting
          ? () => _connectTo(online: online, peer: candidate)
          : null,
    );
  }

  Widget _pageBody(Widget child) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: child,
    ),
  );
}

class _TvQrScanner extends StatefulWidget {
  const _TvQrScanner({required this.account});
  final AccountService account;

  @override
  State<_TvQrScanner> createState() => _TvQrScannerState();
}

class _TvQrScannerState extends State<_TvQrScanner> {
  final _scanner = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;
  bool _invalid = false;

  @override
  void dispose() {
    unawaited(_scanner.dispose());
    super.dispose();
  }

  void _detected(BarcodeCapture capture) {
    if (_handled || !mounted) return;
    for (final item in capture.barcodes) {
      final raw = item.rawValue;
      if (raw == null) continue;
      final code = TvLanPairing.parse(raw) != null
          ? raw
          : raw.startsWith('board-game-agent:tv:')
          ? parseTvPairingCode(raw)
          : null;
      if (code == null) continue;
      _handled = true;
      Navigator.of(context).pop(code);
      return;
    }
    if (!_invalid) setState(() => _invalid = true);
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.account.controller.copy;
    return Scaffold(
      appBar: AppBar(title: Text(copy.localized('扫描电视二维码', 'Scan TV QR code'))),
      body: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _scanner,
              onDetect: _detected,
              errorBuilder: (context, error) => Center(
                child: Text(
                  copy.localized(
                    '摄像头不可用，请返回输入配对码',
                    'Camera unavailable. Go back and enter the pairing code.',
                  ),
                ),
              ),
            ),
          ),
          if (_invalid)
            Text(
              copy.localized(
                '请扫描桌游导师电视端显示的二维码',
                'Scan the QR code shown on the Board Game Agent TV screen',
              ),
            ),
          SafeArea(
            child: TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(copy.localized('改用配对码', 'Enter the pairing code')),
            ),
          ),
        ],
      ),
    );
  }
}
