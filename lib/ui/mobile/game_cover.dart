import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/library/state/library_resources_provider.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import '../shared/game_cover_motion.dart';
import '../shared/image_reveal.dart';

import '../../features/games/models/game_info.dart';
import '../../app/state/app_controller.dart';

class MobileGameCover extends StatefulWidget {
  const MobileGameCover({
    super.key,
    required this.controller,
    required this.game,
    this.fit = BoxFit.cover,
  });

  final AppController controller;
  final GameInfo game;
  final BoxFit fit;

  @override
  State<MobileGameCover> createState() => _MobileGameCoverState();
}

class _MobileGameCoverState extends State<MobileGameCover> {
  String? _resolvedPath;
  bool _resolving = false;
  bool _resolutionAttempted = false;
  int _resolutionGeneration = 0;
  late ProviderSubscription<int> _revision;
  void _listenForRevisions() {
    _revision = widget.controller.providers.listen(
      libraryResourcesProvider.select((s) => s.revision),
      (_, _) => _refreshContent(),
    );
  }

  @override
  void initState() {
    super.initState();
    _listenForRevisions();
    _resolveRemote();
  }

  void _refreshContent() {
    setState(() => _resolvedPath = null);
    _resolutionAttempted = false;
    _resolving = false;
    _resolutionGeneration++;
    _resolveRemote();
  }

  @override
  void dispose() {
    _revision.close();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MobileGameCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game.coverAssetPath != widget.game.coverAssetPath ||
        oldWidget.controller != widget.controller) {
      if (oldWidget.controller != widget.controller) {
        _revision.close();
        _listenForRevisions();
      }
      _resolvedPath = null;
      _resolving = false;
      _resolutionAttempted = false;
      _resolutionGeneration += 1;
      _resolveRemote();
    }
  }

  Future<void> _resolveRemote() async {
    if (_resolving || _resolutionAttempted) return;
    _resolving = true;
    final generation = _resolutionGeneration;
    String? path;
    try {
      path = await widget.controller.resources.resolveImagePath(
        widget.game.coverAssetPath,
      );
    } catch (_) {
      path = null;
    }
    if (!mounted || generation != _resolutionGeneration) return;
    setState(() {
      _resolvedPath = path;
      _resolving = false;
      _resolutionAttempted = true;
    });
  }

  @override
  Widget build(BuildContext context) =>
      GameCoverSource(path: widget.game.coverAssetPath, child: _image(context));

  Widget _image(BuildContext context) {
    if (_resolvedPath == null) _resolveRemote();
    return _cachedOrPlaceholder();
  }

  Widget _cachedOrPlaceholder() {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) return _placeholder();
    if (path.startsWith('https://') || path.startsWith('http://')) {
      return Image.network(
        path,
        gaplessPlayback: true,
        frameBuilder: revealImageFrame,
        fit: widget.fit,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    if (path.startsWith('data:')) {
      return Image.memory(
        gaplessPlayback: true,
        Uri.parse(path).data!.contentAsBytes(),
        frameBuilder: revealImageFrame,
        fit: widget.fit,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    return Image.file(
      gaplessPlayback: true,
      frameBuilder: revealImageFrame,
      File(path),
      fit: widget.fit,
      width: widget.fit == BoxFit.contain ? null : double.infinity,
      height: widget.fit == BoxFit.contain ? null : double.infinity,
      errorBuilder: (_, _, _) => _placeholder(),
    );
  }

  Widget _placeholder() => !_resolutionAttempted
      ? const ImageLoadingPlaceholder()
      : ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Center(
            child: Icon(
              Icons.casino_rounded,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        );
}
