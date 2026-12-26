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
import '../../features/library/state/document_resolver_provider.dart';
import '../../features/television/tv_controller.dart';
import '../../features/television/tv_receiver_session.dart';
import 'tv_online_status.dart';
import 'tv_pair_page.dart';
import 'tv_reader.dart';
import 'tv_sign_in_page.dart';

/// A guest can skip once per visit. Re-entering TV rechecks the account.
class TvEntry extends ConsumerStatefulWidget {
  const TvEntry({super.key, required this.child, this.overlayWeb});
  final Widget child;
  final ValueChanged<bool>? overlayWeb;

  @override
  ConsumerState<TvEntry> createState() => _TvEntryState();
}

class _TvEntryState extends ConsumerState<TvEntry> {
  bool _skipped = false;
  bool? _showingLogin;

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(
      accountStatusProvider.select((a) => a?.session.user != null),
    );
    if (signedIn) _skipped = false;
    final showLogin = !signedIn && !_skipped;
    if (_showingLogin != showLogin) {
      _showingLogin = showLogin;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showingLogin == showLogin) {
          widget.overlayWeb?.call(showLogin);
        }
      });
    }
    if (!showLogin) return widget.child;
    return TvSignInPage(
      account: ref.read(tvControllerProvider),
      onSkip: () => setState(() => _skipped = true),
    );
  }
}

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
  Timer? _deadline;
  bool _failed = false, _ready = false, _pairing = false, _panel = false;
  int _generation = 0;
  String? _reading;
  var _reader = GlobalKey<TvReaderState>();
  List<GameInfo> get _games => ref.read(catalogSnapshotProvider);
  GameInfo? _game(String? id) => _games.where((g) => g.id == id).firstOrNull;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _start();
      });
    } else {
      _session = TvReceiverSession(_dispatch)..addListener(_changed);
      unawaited(_load());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final generation = ++_generation;
    _deadline?.cancel();
    setState(() {
      _failed = false;
      _ready = false;
      _view = null;
    });
    void fail() {
      if (mounted && generation == _generation) {
        setState(() {
          _failed = true;
          _ready = false;
        });
      }
    }

    _deadline = Timer(const Duration(seconds: 15), fail);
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
            if (error.isForMainFrame == true) fail();
          },
        ),
      );
      await view.addJavaScriptChannel(
        'BoardTv',
        onMessageReceived: (msg) {
          if (mounted && generation == _generation) receive(msg.message);
        },
      );
      if (!mounted || generation != _generation) return;
      setState(() => _view = view);
      await view.loadRequest(Uri.parse(_url));
    } catch (_) {
      fail();
    }
  }

  Future<void> _send(String method, Map<String, Object?> params) async {
    if (!mounted || !_ready) return;
    final data = jsonEncode({'method': method, 'params': params});
    if (kIsWeb) {
      widget.sendWeb!(data);
      return;
    }
    try {
      await _view!
          .runJavaScript(
            'window.dispatchEvent(new CustomEvent("board-tv",{detail:$data}))',
          )
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _ready = false;
        });
      }
    }
  }

  void _start() {
    _deadline?.cancel();
    setState(() {
      _ready = true;
      _failed = false;
    });
    _catalog();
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
      case 'ready':
        _start();
      case 'retry':
        unawaited(_reloadCatalog());
      case 'pair':
        unawaited(_pair());
      case 'read':
        if (id is String && _game(id) != null) _openBook(id);
      case 'state':
        _panel = action['panel'] == true;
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

  Future<void> _pair() async {
    if (_pairing || _reading != null || !mounted) return;
    _pairing = true;
    widget.overlayWeb?.call(true);
    final controller = ref.read(tvControllerProvider);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => kIsWeb && !controller.isSignedIn
              ? TvSignInPage(account: controller)
              : TvPairPage(session: _session, controller: controller),
        ),
      );
    } finally {
      _pairing = false;
      if (mounted && _reading == null) widget.overlayWeb?.call(false);
    }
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
    final launch = command.launch;
    if (_pairing) {
      if (ModalRoute.isCurrentOf(context) == false) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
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
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(catalogSnapshotProvider, (_, next) {
      if (_reading != null && !next.any((g) => g.id == _reading)) _closeBook();
      _catalog();
    });
    final scope = ref.watch(
      accountStatusProvider.select((a) => a?.session.scopeKey),
    );
    final receiver = _session?.receiver;
    final game = _game(_reading);
    return PopScope(
      canPop: kIsWeb,
      onPopInvokedWithResult: (popped, _) {
        if (popped || kIsWeb) return;
        if (_reading != null) {
          _closeBook();
        } else if (_panel) {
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
                  if (key == null || _reading != null || _pairing) {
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
                child: FilledButton(
                  autofocus: true,
                  onPressed: _load,
                  child: const Text('电视页面加载失败，重试'),
                ),
              ),
            if (scope != null && (kIsWeb || receiver != null))
              Offstage(
                child: TvOnlineStatus(
                  key: ValueKey((scope, receiver)),
                  account: ref.read(tvControllerProvider),
                  deviceId: receiver?.deviceId,
                  lan: receiver?.peer,
                  dispatch: _dispatch,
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
