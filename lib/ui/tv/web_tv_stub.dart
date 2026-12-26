import 'package:flutter/widgets.dart';

class WebTvLayer extends StatelessWidget {
  const WebTvLayer({
    super.key,
    required this.initialization,
    required this.child,
  });
  final Future<void> initialization;
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}
