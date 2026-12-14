import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/app_copy.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/state/favorites_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import 'games_pane.dart';
import 'theme.dart';

class DesktopFavoritesPane extends ConsumerWidget {
  const DesktopFavoritesPane({
    super.key,
    required this.showPreview,
    required this.onNavigate,
    required this.onOpenGame,
    required this.onToggleFavorite,
  });

  final bool showPreview;
  final ValueChanged<String> onNavigate;
  final ValueChanged<GameInfo> onOpenGame;
  final ValueChanged<GameInfo> onToggleFavorite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);
    ref.watch(favoritesProvider);

    final games = ref.read(favoritesProvider.notifier).favoriteGames;
    if (games.isEmpty) {
      return _FavoritesEmptyState(
        copy: ref.read(appSettingsProvider.notifier).copy,
        onOpenLibrary: () => onNavigate('games'),
      );
    }
    return DesktopGamesPane(
      sourceGames: games,
      showPreview: showPreview,
      onNavigate: onNavigate,
      onOpenGame: onOpenGame,
      onToggleFavorite: onToggleFavorite,
    );
  }
}

class _FavoritesEmptyState extends StatelessWidget {
  const _FavoritesEmptyState({required this.copy, required this.onOpenLibrary});

  final AppCopy copy;
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 520,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.favorite_border_rounded,
                size: 54,
                color: desktopColors(context).orange,
              ),
              SizedBox(height: 14),
              Text(
                copy.favoritesEmptyTitle,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 8),
              Text(
                copy.favoritesEmptyMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: desktopColors(context).secondaryText,
                  height: 1.6,
                ),
              ),
              SizedBox(height: 18),
              FilledButton.icon(
                key: ValueKey<String>('desktop-favorites-open-library'),
                onPressed: onOpenLibrary,
                icon: Icon(Icons.casino_rounded),
                label: Text(copy.favoritesGoToLibrary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
