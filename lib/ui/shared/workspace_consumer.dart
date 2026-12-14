import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Use the same workspace in navigator overlays, standalone pages and the app.
/// The optional listenable belongs to domains still awaiting migration.
class WorkspaceConsumer extends StatelessWidget {
  const WorkspaceConsumer({
    super.key,
    required this.container,
    required this.builder,
    this.listenable,
    this.child,
  });
  final ProviderContainer container;
  final Widget Function(BuildContext, WidgetRef, Widget?) builder;
  final Listenable? listenable;
  final Widget? child;
  @override
  Widget build(BuildContext context) {
    Widget content() => Consumer(builder: builder, child: child);
    final body = listenable == null
        ? content()
        : ListenableBuilder(
            listenable: listenable!,
            builder: (_, _) => content(),
          );
    ProviderContainer? inherited;
    try {
      inherited = ProviderScope.containerOf(context);
    } on StateError {
      // A page opened independently may not have an application scope.
    }
    if (identical(inherited, container)) return body;
    return UncontrolledProviderScope(container: container, child: body);
  }
}
