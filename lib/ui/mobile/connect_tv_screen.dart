import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../features/identity/services/account_service.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../shared/account_screen.dart';
import 'tv_remote_screen.dart';
import 'connected_tv_card.dart';

class ConnectTvScreen extends StatefulWidget {
  const ConnectTvScreen({super.key, required this.account, this.launch});
  final AccountService account;
  final TvLaunchRequest? launch;

  @override
  State<ConnectTvScreen> createState() => _ConnectTvScreenState();
}

class _ConnectTvScreenState extends State<ConnectTvScreen> {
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
    _code.dispose();
    super.dispose();
  }

  String _kind(TvDeviceKind kind) => kind == TvDeviceKind.web
      ? _account.controller.copy.localized('网页全屏', 'Web fullscreen')
      : 'Android TV';

  Future<void> _connectOnline(OnlineTv tv) async {
    if (_busy) return;
    final copy = _account.controller.copy;
    final scope = _scope;
    setState(() {
      _busy = true;
      _pendingRemoteTv = tv.id;
      _message = null;
    });
    String? remoteId;
    var handedOff = _account.tvRemote.connection?.tvId == tv.id;
    try {
      final id = await _account.connectOnlineTv(tv);
      remoteId = id;
      if (!mounted || scope != _scope) return;
      if (id == null) {
        _message = copy.localized(
          '当前电视或服务尚未支持手机遥控。',
          'Phone remote control is unavailable on this TV or service.',
        );
        return;
      }
      final ready = await _waitForRemote(tv.id, id, scope);
      if (!mounted || scope != _scope) return;
      if (!ready) {
        _message = copy.localized(
          '电视没有响应，请重试。',
          'The TV did not respond. Try again.',
        );
        return;
      }
      if (ModalRoute.isCurrentOf(context) != true) return;
      _account.tvRemote.attach(tv.id, id);
      handedOff = true;
      if (widget.launch case final launch?) {
        await _account.sendTvLaunch(tv.id, id, launch);
        if (!mounted ||
            scope != _scope ||
            ModalRoute.isCurrentOf(context) != true) {
          return;
        }
      }
      if (widget.launch != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(copy.localized('已发送到电视', 'Sent to TV'))),
        );
        Navigator.of(context).pop();
        return;
      }
      _choosingAnother = false;
      _message = null;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => TvRemoteScreen(
            account: _account,
            tvId: tv.id,
            remoteId: id,
            deviceLabel: '${_kind(tv.kind)} · ${NearbyTv.label(tv.id)}',
          ),
        ),
      );
    } catch (error) {
      if (mounted && scope == _scope) {
        _message = handedOff
            ? copy.localized('发送失败，请返回重试', 'Could not send. Go back and retry.')
            : error is AppClientFailure && error.status == 404
            ? copy.localized('电视已离线，请重试。', 'The TV is offline. Try again.')
            : copy.localized('连接失败，请重试。', 'Could not connect. Try again.');
      }
    } finally {
      if (!handedOff &&
          remoteId != null &&
          scope == _account.currentAccountScope) {
        unawaited(
          _account
              .disconnectTvRemote(tv.id, remoteId)
              .catchError((Object _) {}),
        );
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _pendingRemoteTv = null;
          if (scope == _scope &&
              (_account.tvRemote.connection == null || _choosingAnother)) {
            _onlineLoad = null;
            _online = _loadOnline();
          }
        });
      }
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
    if (code != null && mounted) {
      _code.text = code;
      await _connect();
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
    listenable: _account.tvRemote,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final copy = _account.controller.copy;
    final connection = _account.tvRemote.connection;
    if (connection != null && !_choosingAnother && _pendingRemoteTv == null) {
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
                  : () => setState(() => _choosingAnother = false),
              child: Text(copy.localized('取消切换', 'Cancel switch')),
            ),
        ],
      ),
      body: _pageBody(
        !_account.isSignedIn
            ? Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const AccountScreen()),
                  ),
                  child: Text(
                    copy.localized('先登录手机账号', 'Sign in on your phone'),
                  ),
                ),
              )
            : RefreshIndicator(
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
                        if (!snapshot.hasData &&
                            snapshot.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        if (snapshot.hasError) {
                          return Text(
                            copy.localized(
                              '暂时无法读取在线电视。',
                              'Could not load online TVs.',
                            ),
                          );
                        }
                        final devices = snapshot.data ?? const [];
                        if (devices.isEmpty) {
                          return Text(
                            copy.localized(
                              '请在电视上登录同一账号，并打开电视界面。',
                              'Sign in with the same account and open the TV interface.',
                            ),
                          );
                        }
                        return Column(
                          children: [
                            for (final tv in devices)
                              ListTile(
                                key: ValueKey(tv.id),
                                leading: const Icon(Icons.tv),
                                subtitle: Text(
                                  copy.localized(
                                    '同账号 · 可直接连接',
                                    'Same account · Ready to connect',
                                  ),
                                ),
                                title: Text(
                                  '${_kind(tv.kind)} · ${NearbyTv.label(tv.id)}',
                                ),
                                trailing: Text(switch (_pendingRemoteTv == tv.id
                                    ? OnlineTvStatus.connecting
                                    : tv.status) {
                                  OnlineTvStatus.available => copy.localized(
                                    '连接',
                                    'Connect',
                                  ),
                                  OnlineTvStatus.connecting => copy.localized(
                                    '正在连接…',
                                    'Connecting…',
                                  ),
                                  OnlineTvStatus.connected => copy.localized(
                                    '已连接',
                                    'Connected',
                                  ),
                                }),
                                onTap:
                                    !_busy &&
                                        tv.status != OnlineTvStatus.connecting
                                    ? () => _connectOnline(tv)
                                    : null,
                              ),
                          ],
                        );
                      },
                    ),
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
                        child: Semantics(
                          liveRegion: true,
                          child: Text(message),
                        ),
                      ),
                    if (connection == null) ...[
                      const SizedBox(height: 18),
                      Text(
                        copy.localized(
                          '扫码或输入配对码',
                          'Scan or enter a pairing code',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _scan,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: Text(
                            copy.localized('扫描电视二维码', 'Scan TV QR code'),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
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
                    ExpansionTile(
                      maintainState: true,
                      title: Text(
                        copy.localized('管理电视登录', 'Manage TV sign-ins'),
                      ),
                      leading: const Icon(Icons.manage_accounts_outlined),
                      children: [
                        FutureBuilder<List<ConnectedTv>>(
                          future: _devices,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState !=
                                ConnectionState.done) {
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
                                      onPressed: _busy
                                          ? null
                                          : () => _revoke(tv),
                                      child: Text(
                                        copy.localized('撤销', 'Revoke'),
                                      ),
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
      if (raw == null || !raw.startsWith('board-game-agent:tv:')) continue;
      final code = parseTvPairingCode(raw);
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
