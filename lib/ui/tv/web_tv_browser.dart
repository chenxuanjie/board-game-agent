import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;
import 'tv_host.dart';

@JS('boardTvSend')
external void _send(JSString message);
@JS('boardTvOverlay')
external void _overlay(JSBoolean value);
@JS('boardTvListen')
external void _listen(JSFunction? handler);

class WebTvLayer extends StatefulWidget {
  const WebTvLayer({
    super.key,
    required this.initialization,
    required this.child,
  });
  final Future<void> initialization;
  final Widget child;
  @override
  State<WebTvLayer> createState() => _WebTvLayerState();
}

class _WebTvLayerState extends State<WebTvLayer> {
  bool active = false;
  FocusNode? _returnFocus;
  GlobalKey<TvHostState> host = GlobalKey<TvHostState>();
  @override
  void initState() {
    super.initState();
    if (web.window.top == web.window) {
      _listen(
        ((JSString message) {
          final data = message.toDart;
          if (data == 'closed' || data == 'ready') {
            if (!mounted) return;
            if (!active && data == 'ready') {
              _returnFocus = FocusManager.instance.primaryFocus;
            }
            setState(() {
              active = data == 'ready';
              if (active) host = GlobalKey<TvHostState>();
            });
            if (!active) {
              final focus = _returnFocus;
              _returnFocus = null;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !active && focus?.context?.mounted == true) {
                  focus!.requestFocus();
                }
              });
            }
          } else {
            host.currentState?.receive(data);
          }
        }).toJS,
      );
    }
  }

  // Flutter TV controls must receive keys instead of the field behind the TV.
  void _showOverlay(BuildContext route, bool visible) {
    if (visible) FocusScope.of(route).requestFocus();
    _overlay(visible.toJS);
  }

  @override
  void dispose() {
    if (web.window.top == web.window) _listen(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (active)
        Navigator(
          key: ValueKey(host),
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            // Keep the underlying search field until a Flutter TV route opens.
            requestFocus: false,
            builder: (context) => FutureBuilder<void>(
              future: widget.initialization,
              builder: (_, snapshot) {
                if (snapshot.connectionState != ConnectionState.done ||
                    snapshot.hasError) {
                  return const SizedBox.shrink();
                }
                return TvEntry(
                  overlayWeb: (visible) => _showOverlay(context, visible),
                  child: TvHost(
                    key: host,
                    sendWeb: (message) => _send(message.toJS),
                    overlayWeb: (visible) => _showOverlay(context, visible),
                  ),
                );
              },
            ),
          ),
        ),
    ],
  );
}
