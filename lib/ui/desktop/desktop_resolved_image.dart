import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../features/library/state/library_resources_provider.dart';
import '../shared/game_cover_motion.dart';
import '../shared/image_reveal.dart';

/// Resolves a logical asset path through the current library cache.
///
/// Native workspaces use the verified file cache; Web uses public same-origin
/// resource URLs. Both resolve through the current SQL publication.
class DesktopResolvedImage extends ConsumerStatefulWidget {
  const DesktopResolvedImage({
    super.key,
    required this.assetPath,
    required this.palette,
    this.placeholderBuilder,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
  });

  final String assetPath;
  final AppPalette palette;
  final WidgetBuilder? placeholderBuilder;
  final BoxFit fit;
  final AlignmentGeometry alignment;

  @override
  ConsumerState<DesktopResolvedImage> createState() =>
      _DesktopResolvedImageState();
}

class _DesktopResolvedImageState extends ConsumerState<DesktopResolvedImage> {
  late Future<String?> _pathFuture;
  late ProviderSubscription<int> _revision;
  void _listenForRevisions() {
    _revision = ref.listenManual(
      libraryResourcesProvider.select((s) => s.revision),
      (_, _) => _refreshContent(),
    );
  }

  void _refreshContent() {
    setState(
      () => _pathFuture = ref
          .read(libraryResourcesProvider.notifier)
          .resolveImagePath(widget.assetPath),
    );
  }

  @override
  void initState() {
    super.initState();
    _listenForRevisions();
    _pathFuture = ref
        .read(libraryResourcesProvider.notifier)
        .resolveImagePath(widget.assetPath);
  }

  @override
  void didUpdateWidget(covariant DesktopResolvedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetPath != widget.assetPath) {
      _pathFuture = ref
          .read(libraryResourcesProvider.notifier)
          .resolveImagePath(widget.assetPath);
    }
  }

  @override
  void dispose() {
    _revision.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GameCoverSource(path: widget.assetPath, child: _image(context));
  }

  Widget _image(BuildContext context) {
    return SizedBox.expand(
      child: FutureBuilder<String?>(
        future: _pathFuture,
        builder: (BuildContext context, AsyncSnapshot<String?> snapshot) {
          final String? path = snapshot.data;
          if (snapshot.connectionState != ConnectionState.done &&
              path == null &&
              !kIsWeb) {
            return const ImageLoadingPlaceholder();
          }
          if (snapshot.hasError || path == null || path.isEmpty) {
            return _placeholder(context);
          }
          if (path.startsWith('https://') || path.startsWith('http://')) {
            return Image.network(
              path,
              gaplessPlayback: true,
              fit: widget.fit,
              alignment: widget.alignment,
              frameBuilder: revealImageFrame,
              errorBuilder: (_, _, _) => _placeholder(context),
            );
          }
          if (path.startsWith('data:')) {
            return Image.memory(
              gaplessPlayback: true,
              Uri.parse(path).data!.contentAsBytes(),
              fit: widget.fit,
              alignment: widget.alignment,
              frameBuilder: revealImageFrame,
              errorBuilder: (_, _, _) => _placeholder(context),
            );
          }
          return Image.file(
            gaplessPlayback: true,
            frameBuilder: revealImageFrame,
            File(path),
            fit: widget.fit,
            alignment: widget.alignment,
            errorBuilder:
                (BuildContext context, Object error, StackTrace? stackTrace) =>
                    _placeholder(context),
          );
        },
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    return widget.placeholderBuilder?.call(context) ??
        DecoratedBox(
          decoration: BoxDecoration(color: widget.palette.surfaceVariant),
          child: Center(
            child: Icon(
              Icons.image_not_supported_outlined,
              size: 38,
              color: widget.palette.textSecondary,
            ),
          ),
        );
  }
}
