import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../../app/state/app_controller.dart';
import '../../core/theme/app_palette.dart';
import '../../features/games/models/game_info.dart';
import '../../features/library/services/tv_reading_history.dart';
import '../mobile/game_cover.dart';
import '../shared/documents/document_viewer_launcher.dart';
import '../shared/remote_scroll_view.dart';
import 'tv_focus_button.dart';

class TvGameDetail extends StatefulWidget {
  const TvGameDetail({
    super.key,
    required this.controller,
    required this.game,
    this.openRulebook = false,
    this.resume,
    this.onReadingProgress,
    this.onReadingVisibility,
  });

  final AppController controller;
  final GameInfo game;
  final bool openRulebook;
  final TvReadingBookmark? resume;
  final ValueChanged<TvReadingBookmark>? onReadingProgress;
  final ValueChanged<bool>? onReadingVisibility;

  @override
  State<TvGameDetail> createState() => _TvGameDetailState();
}

class _TvGameDetailState extends State<TvGameDetail> {
  final _rulebookFocus = FocusNode(debugLabel: 'TV rulebook');
  bool _opening = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.openRulebook) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) _openRulebook();
      });
    }
  }

  @override
  void dispose() {
    _rulebookFocus.dispose();
    super.dispose();
  }

  Future<void> _openRulebook() async {
    if (_opening) return;
    final copy = widget.controller.copy;
    setState(() {
      _opening = true;
      _error = null;
    });

    try {
      final document = await widget.controller.resolveRulebookDocument(
        widget.game,
      );
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (document == null) {
        setState(() => _error = copy.documentLoadFailed(copy.rulesBook));
        return;
      }
      final fingerprint = sha256
          .convert(utf8.encode(document.remotePath))
          .toString();
      final resume = widget.resume;
      final onProgress = widget.onReadingProgress;
      final gameId = widget.game.id;
      widget.onReadingVisibility?.call(true);
      try {
        await DocumentViewerLauncher.open(
          context,
          controller: widget.controller,
          document: document,
          title: '${widget.game.title} · ${copy.rulesBook}',
          remoteControl: true,
          initialPosition: resume?.document == fingerprint
              ? resume?.position
              : null,
          onPositionChanged: onProgress == null
              ? null
              : (position) {
                  onProgress(TvReadingBookmark(gameId, fingerprint, position));
                },
        );
      } finally {
        widget.onReadingVisibility?.call(false);
      }
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        _rulebookFocus.requestFocus();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = copy.documentLoadFailed(copy.rulesBook));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.controller.copy;
    final game = widget.game;
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final metadata =
        [game.categoryLine, game.releaseYear, game.playerCount, game.playTime]
            .where((part) => part.trim().isNotEmpty && part.trim() != '—')
            .join('  ·  ');
    final descriptions = [
      if (game.subtitle.trim().isNotEmpty) game.subtitle,
      if (game.summary.trim().isNotEmpty &&
          game.summary.trim() != game.subtitle.trim())
        game.summary,
    ];
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          game.title,
          style: theme.textTheme.headlineLarge,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        if (metadata.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            metadata,
            style: theme.textTheme.titleMedium?.copyWith(
              color: palette.textSecondary,
            ),
          ),
        ],
      ],
    );
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final horizontal = (constraints.maxWidth * .05).clamp(24.0, 72.0);
          final vertical = (constraints.maxHeight * .045).clamp(16.0, 40.0);
          return SafeArea(
            minimum: EdgeInsets.fromLTRB(
              horizontal,
              vertical,
              horizontal,
              vertical,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (constraints.maxWidth >= 660) ...[
                  SizedBox(
                    width: (constraints.maxWidth * .33).clamp(198.0, 420.0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: ColoredBox(
                        color: palette.surface,
                        child: Center(
                          child: MobileGameCover(
                            controller: widget.controller,
                            game: game,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 28),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _action(
                            label: copy.back,
                            icon: Icons.arrow_back_rounded,
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                          _action(
                            label: copy.rulesBook,
                            icon: Icons.menu_book_rounded,
                            onPressed: _openRulebook,
                            focusNode: _rulebookFocus,
                            emphasized: true,
                            busy: _opening,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: RemoteScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              header,
                              if (_error case final error?) ...[
                                const SizedBox(height: 12),
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    error,
                                    style: TextStyle(color: palette.error),
                                  ),
                                ),
                              ],
                              if (descriptions.isNotEmpty) ...[
                                const SizedBox(height: 20),
                                Text(
                                  copy.overviewTitle,
                                  style: theme.textTheme.titleLarge,
                                ),
                                const SizedBox(height: 8),
                                for (final description in descriptions)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Text(
                                      description,
                                      style: theme.textTheme.bodyLarge
                                          ?.copyWith(
                                            color: palette.textSecondary,
                                            fontSize: 18,
                                            height: 1.55,
                                          ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _action({
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
    FocusNode? focusNode,
    bool emphasized = false,
    bool busy = false,
  }) {
    return TvFocusButton(
      focusNode: focusNode,
      autofocus: emphasized,
      emphasized: emphasized,
      onPressed: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 22,
              child: busy
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Icon(icon, size: 22),
            ),
            const SizedBox(width: 9),
            Text(label, style: const TextStyle(fontSize: 17)),
          ],
        ),
      ),
    );
  }
}
