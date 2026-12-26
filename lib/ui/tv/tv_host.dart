import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/identity/state/account_runtime.dart';
import '../../features/television/tv_controller.dart';
import '../../features/television/tv_receiver_session.dart';
import '../../features/library/state/document_resolver_provider.dart';
import 'tv_online_status.dart';
import 'tv_pairing_coordinator.dart';
import 'tv_reader.dart';

class TvHost extends ConsumerStatefulWidget {
  const TvHost({super.key, this.sendWeb, this.overlayWeb});
  final ValueChanged<String>? sendWeb;
  final ValueChanged<bool>? overlayWeb;
  @override
  TvHostState createState() => TvHostState();
}

class TvHostState extends ConsumerState<TvHost> {
  static const _url = 'file:///android_asset/tv/index.html';
  WebViewController? _view;
  TvReceiverSession? _session;
  late final TvPairingCoordinator _pairing;
  late final String _initialView;
  Timer? _deadline;
  bool _ready = false, _panel = false;
  String? _failure;
  String _engine = '';
  String _stage = '';
  bool get _failed => _failure != null;
  String _activeView = 'home';
  int _generation = 0;
  String? _reading;
  var _reader = GlobalKey<TvReaderState>();

  bool get _usesWebBridge => kIsWeb || widget.sendWeb != null;
  List<GameInfo> get _games => ref.read(catalogSnapshotProvider);
  GameInfo? _game(String? id) => _games.where((g) => g.id == id).firstOrNull;

  @override
  void initState() {
    super.initState();
    final controller = ref.read(tvControllerProvider);
    if (!_usesWebBridge) {
      _session = TvReceiverSession(_dispatch)..addListener(_changed);
    }
    _pairing = TvPairingCoordinator(
      account: controller,
      isWeb: _usesWebBridge,
      lanSession: _session,
      isActive: () => mounted,
    )..addListener(_onPairingChanged);

    _initialView = controller.isSignedIn ? 'home' : 'pairing';
    _activeView = _initialView;
    if (_initialView == 'pairing') {
      _pairing.openPairing(preferredMode: TvPairingMode.account);
    }

    if (_usesWebBridge) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _start();
      });
    } else {
      unawaited(_load());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _onPairingChanged() {
    if (!mounted) return;
    _pushSession();
  }

  void _fail(int generation, String reason) {
    if (!mounted || generation != _generation || _failed) return;
    _deadline?.cancel();
    setState(() {
      _failure = reason;
      _ready = false;
    });
  }

  Future<void> _load() async {
    final generation = ++_generation;
    _deadline?.cancel();
    setState(() {
      _failure = null;
      _engine = '';
      _ready = false;
      _view = null;
    });
    _stage = 'WebView 初始化';
    _deadline = Timer(const Duration(seconds: 15), () {
      if (!_ready) _fail(generation, '$_stage超时');
    });
    try {
      final view = WebViewController();
      await view.setJavaScriptMode(JavaScriptMode.unrestricted);
      await view.setBackgroundColor(const Color(0xff090706));
      await view.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) => request.url == _url
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) {
              _fail(generation, '本地页面加载错误 (${error.errorCode})');
            }
          },
        ),
      );
      await view.addJavaScriptChannel(
        'BoardTv',
        onMessageReceived: (msg) {
          if (!mounted || generation != _generation || _failed) return;
          receive(msg.message);
        },
      );
      if (!mounted || generation != _generation || _failed) return;
      _stage = '打开本地电视页面';
      setState(() => _view = view);
      await view.loadRequest(Uri.parse(_url));
    } catch (error) {
      _fail(generation, '$_stage失败 (${error.runtimeType})');
    }
  }

  Future<void> _send(String method, Map<String, Object?> params) async {
    if (!mounted || !_ready) return;
    final data = jsonEncode({'method': method, 'params': params});
    if (_usesWebBridge) {
      widget.sendWeb?.call(data);
      return;
    }
    final generation = _generation;
    try {
      await _view!
          .runJavaScript(
            'window.dispatchEvent(new CustomEvent("board-tv",{detail:$data}))',
          )
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      _fail(generation, '电视页面通信超时 ($method)');
    } catch (_) {
      _fail(generation, '电视页面通信失败 ($method)');
    }
  }

  void _start() {
    _deadline?.cancel();
    if (!_ready || _failed) {
      setState(() {
        _ready = true;
        _failure = null;
      });
    }
    if (_reading == null) widget.overlayWeb?.call(false);
    _pushSession();
    _catalog();
  }

  void _pushSession() {
    if (!mounted || !_ready) return;
    unawaited(
      _send('tv.session', _pairing.toPayload(initialView: _initialView)),
    );
  }

  void _catalog() {
    if (!mounted || !_ready) return;
    final resolver = ref.read(documentResolverProvider);
    unawaited(
      _send('tv.catalog', {
        'games': [
          for (final g in _games)
            {
              'id': g.id,
              'title': g.title,
              'subtitle': g.subtitle,
              'players': g.playerCount,
              'supported': g.supportedPlayers,
              'time': g.playTime,
              'age': g.playDetails.minimumAge,
              'category': g.categoryLine,
              'intro': g.heroTagline,
              'summary': g.summary,
              'art':
                  resolver.documentUri(g.bannerAssetPath)?.toString() ??
                  resolver.documentUri(g.coverAssetPath)?.toString() ??
                  '',
            },
        ],
      }),
    );
  }

  TvPairingMode? _parseMode(Object? raw) => switch (raw) {
    'account' => TvPairingMode.account,
    'lan' => TvPairingMode.lan,
    _ => null,
  };

  void receive(String data) {
    if (!mounted || data.length > 1024) return;
    final Object? action;
    try {
      action = jsonDecode(data);
    } on FormatException {
      return;
    }
    if (action is! Map) return;
    final id = action['id'];
    switch (action['type']) {
      case 'boot':
        if (_usesWebBridge || _ready || _failed) return;
        final version = action['version'];
        if (version is String && RegExp(r'^\d{1,4}$').hasMatch(version)) {
          _engine = ' · WebView $version';
        }
        switch (action['stage']) {
          case 'html':
            _stage = '等待电视脚本启动';
          case 'script':
            _fail(_generation, '本地脚本加载失败');
          case 'javascript':
            _fail(_generation, '电视脚本执行失败');
        }
      case 'ready':
        _start();
      case 'retry':
        unawaited(_reloadCatalog());
      case 'pair':
      case 'pairing.open':
        _activeView = 'pairing';
        _pairing.openPairing(preferredMode: _parseMode(action['mode']));
      case 'pairing.close':
        _activeView = 'home';
        _pairing.closePairing();
      case 'pairing.refresh':
        _pairing.refresh();
      case 'pairing.mode':
        final mode = _parseMode(action['mode']);
        if (mode != null) _pairing.switchMode(mode);
      case 'pairing.revokeLan':
        unawaited(_pairing.revokeAllLan());
      case 'account.signOut':
        unawaited(_pairing.signOutAccount());
      case 'read':
        if (id is String && _game(id) != null) _openBook(id);
      case 'state':
        _panel = action['panel'] == true;
        final view = action['view'];
        if (view == 'pairing' || view == 'home') {
          _activeView = view as String;
        }
        if (_reading == null) {
          final screen = action['screen'];
          if (screen == 'detail' ||
              screen == 'catalog' ||
              screen == 'discover') {
            _session?.receiver?.updateState(
              screen as String,
              gameId: id is String ? id : null,
            );
          }
        }
    }
  }

  Future<void> _reloadCatalog() async {
    await ref.read(catalogProvider.notifier).retryGameCatalog();
    _catalog();
  }

  void _openBook(String id) {
    widget.overlayWeb?.call(true);
    setState(() {
      _reader = GlobalKey<TvReaderState>();
      _reading = id;
    });
    _session?.receiver?.updateState('rulebook', gameId: id);
  }

  void _closeBook() {
    if (!mounted) return;
    setState(() => _reading = null);
    widget.overlayWeb?.call(false);
    unawaited(_send('tv.key', {'key': 'resume'}));
  }

  Future<void> _dispatch(TvRemoteCommand command) async {
    if (!mounted || !_ready) throw StateError('电视尚未准备好');
    if (_pairing.pairingOpen || _activeView == 'pairing') {
      _activeView = 'home';
      _pairing.closePairing();
      await _send('tv.view', {'view': 'home'});
    }
    final launch = command.launch;
    if (launch != null) {
      if (_game(launch.gameId) == null) throw StateError('未找到桌游');
      if (_reading != null) _closeBook();
      await _send('tv.open', {'gameId': launch.gameId, 'target': 'detail'});
      if (mounted && launch.target == TvLaunchTarget.rulebook) {
        _openBook(launch.gameId);
      }
      return;
    }
    final key = command.key!;
    if (_reading != null) {
      if (key == TvRemoteKey.back || key == TvRemoteKey.home) {
        _closeBook();
        if (key == TvRemoteKey.back) return;
      } else {
        _reader.currentState?.handle(key);
        return;
      }
    }
    await _send('tv.key', {'key': key.name});
  }

  @override
  void dispose() {
    _generation++;
    _deadline?.cancel();
    _pairing.removeListener(_onPairingChanged);
    _pairing.dispose();
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(catalogSnapshotProvider, (_, next) {
      if (_reading != null && !next.any((g) => g.id == _reading)) _closeBook();
      _catalog();
    });
    ref.listen(
      accountStatusProvider.select(
        (a) => (a?.session.scopeKey, a?.session.user?.displayName),
      ),
      (_, _) => _pairing.syncAccountState(),
    );
    final scope = ref.watch(
      accountStatusProvider.select((a) => a?.session.scopeKey),
    );
    final receiver = _session?.receiver;
    final game = _game(_reading);
    return PopScope(
      canPop: _usesWebBridge,
      onPopInvokedWithResult: (popped, _) {
        if (popped || _usesWebBridge) return;
        if (_reading != null) {
          _closeBook();
        } else if (_activeView == 'pairing' || _panel) {
          unawaited(_send('tv.key', {'key': 'back'}));
        } else {
          unawaited(SystemNavigator.pop());
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xff090706),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_view != null && !_failed)
              Focus(
                autofocus: true,
                onKeyEvent: (context, event) {
                  final key = {
                    LogicalKeyboardKey.arrowUp: TvRemoteKey.up,
                    LogicalKeyboardKey.arrowDown: TvRemoteKey.down,
                    LogicalKeyboardKey.arrowLeft: TvRemoteKey.left,
                    LogicalKeyboardKey.arrowRight: TvRemoteKey.right,
                    LogicalKeyboardKey.enter: TvRemoteKey.select,
                    LogicalKeyboardKey.select: TvRemoteKey.select,
                    LogicalKeyboardKey.gameButtonA: TvRemoteKey.select,
                  }[event.logicalKey];
                  if (key == null || _reading != null) {
                    return KeyEventResult.ignored;
                  }
                  if (event is KeyDownEvent ||
                      event is KeyRepeatEvent && key != TvRemoteKey.select) {
                    unawaited(_send('tv.key', {'key': key.name}));
                  }
                  return KeyEventResult.handled;
                },
                child: WebViewWidget(controller: _view!),
              ),
            if (!_ready && !_failed)
              const Center(child: CircularProgressIndicator()),
            if (_failed)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$_failure$_engine',
                      style: const TextStyle(color: Colors.white, fontSize: 18),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      autofocus: true,
                      onPressed: _load,
                      child: const Text('电视页面加载失败，重试'),
                    ),
                  ],
                ),
              ),
            if (scope != null && (_usesWebBridge || receiver != null))
              Offstage(
                child: TvOnlineStatus(
                  key: ValueKey((scope, receiver)),
                  account: ref.read(tvControllerProvider),
                  deviceId: receiver?.deviceId,
                  lan: receiver?.peer,
                  dispatch: _dispatch,
                  onStatusChanged: (connected, label) => _pairing
                      .updateOnlineStatus(connected: connected, label: label),
                ),
              ),
            if (game != null)
              TvReader(
                key: _reader,
                game: game,
                scope: scope,
                onBack: _closeBook,
                onPage: (page) => receiver?.updateState(
                  'rulebook',
                  gameId: game.id,
                  page: page,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
