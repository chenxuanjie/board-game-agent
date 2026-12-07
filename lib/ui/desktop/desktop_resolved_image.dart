import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/material.dart';
import '../shared/game_cover_motion.dart';
import '../shared/image_reveal.dart';

import '../../app/state/app_controller.dart';
import '../../core/theme/app_palette.dart';

/// Resolves a logical asset path through the controller's remote/cache layer.
///
/// Native workspaces use the verified file cache; Web uses public same-origin
/// resource URLs. Both resolve through the current SQL publication.
class DesktopResolvedImage extends StatefulWidget {
  const DesktopResolvedImage({
    super.key,
    required this.controller,
    required this.assetPath,
    required this.palette,
    this.placeholderBuilder,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
  });

  final AppController controller;
  final String assetPath;
  final AppPalette palette;
  final WidgetBuilder? placeholderBuilder;
  final BoxFit fit;
  final AlignmentGeometry alignment;

  @override
  State<DesktopResolvedImage> createState() => _DesktopResolvedImageState();
}

class _DesktopResolvedImageState extends State<DesktopResolvedImage> {
  late Future<String?> _pathFuture;
  int _revision = 0;
  void _refreshContent() {
    final next = widget.controller.libraryContentRevision;
    if (next == _revision) return;
    _revision = next;
    setState(
      () => _pathFuture = widget.controller.resolveImagePath(widget.assetPath),
    );
  }

  @override
  void initState() {
    super.initState();
    _revision = widget.controller.libraryContentRevision;
    widget.controller.addListener(_refreshContent);
    _pathFuture = widget.controller.resolveImagePath(widget.assetPath);
  }

  @override
  void didUpdateWidget(covariant DesktopResolvedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.assetPath != widget.assetPath) {
      if (oldWidget.controller != widget.controller) {
        oldWidget.controller.removeListener(_refreshContent);
        widget.controller.addListener(_refreshContent);
      }
      _revision = widget.controller.libraryContentRevision;
      _pathFuture = widget.controller.resolveImagePath(widget.assetPath);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refreshContent);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      GameCoverSource(path: widget.assetPath, child: _image(context));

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
