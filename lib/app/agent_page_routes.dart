import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/assistant/services/app_navigation_intent.dart';
import '../features/games/models/game_info.dart';
import '../features/games/state/browsing_history_provider.dart';
import '../features/settings/state/app_settings_provider.dart';
import '../ui/desktop/workspace.dart';
import '../ui/mobile/assistant_chat_screen.dart';
import '../ui/mobile/game_detail_screen.dart';
import '../ui/mobile/game_search_screen.dart';
import '../ui/mobile/home_screen.dart';
import '../ui/mobile/library_content.dart';
import '../ui/mobile/settings_screen.dart';
import '../ui/shared/ranking_navigation.dart';

Route<void>? buildAgentPageRoute(
  RouteSettings settings, {
  required bool desktop,
  required ProviderContainer providers,
  required Future<void> Function({bool checkOnOpen}) openAbout,
}) {
  final args = settings.arguments;
  if (settings.name != AppPagePresentation.routeName ||
      args is! AppPagePresentation) {
    return null;
  }
  return MaterialPageRoute<void>(
    settings: settings,
    builder: (context) => RankingPresentation.observe(
      context,
      _agentPage(
        context,
        args,
        desktop: desktop,
        providers: providers,
        openAbout: openAbout,
      ),
    ),
  );
}

Widget _agentPage(
  BuildContext context,
  AppPagePresentation args, {
  required bool desktop,
  required ProviderContainer providers,
  required Future<void> Function({bool checkOnOpen}) openAbout,
}) {
  final page = args.intent.page;
  if (desktop) {
    return DesktopWorkspace(
      initialPage: switch (page) {
        AppNavigationPage.search => 'home',
        AppNavigationPage.gameDetail => 'gameDetail',
        AppNavigationPage.gameAssistant => 'assistant',
        _ => page.id,
      },
      navigationEntry: true,
      initialSearch: page == AppNavigationPage.search || args.focusSearch,
      initialGame: page == AppNavigationPage.gameDetail ? args.game : null,
      onOpenAbout: openAbout,
      onCheckUpdates: () => openAbout(checkOnOpen: true),
    );
  }

  void openGame(GameInfo game) {
    unawaited(
      providers.read(recentGamesProvider.notifier).recordRecentlyViewed(game),
    );
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => GameDetailScreen(game: game)),
    );
  }

  return switch (page) {
    AppNavigationPage.home => HomeScreen(
      initialDestination: 'home',
      onOpenAbout: openAbout,
      onCheckUpdates: () => openAbout(checkOnOpen: true),
    ),
    AppNavigationPage.settings => MobileSettingsScreen(onOpenAbout: openAbout),
    AppNavigationPage.library => Scaffold(
      appBar: AppBar(
        title: Text(
          providers
              .read(appSettingsProvider.notifier)
              .copy
              .localized(page.zh, page.en),
        ),
      ),
      body: SafeArea(child: MobileLibraryContent(onOpenGame: openGame)),
    ),
    AppNavigationPage.search ||
    AppNavigationPage.favorites => MobileGameSearchScreen(
      favoritesOnly: page == AppNavigationPage.favorites,
      onOpenGame: openGame,
    ),
    AppNavigationPage.gameDetail => GameDetailScreen(game: args.game!),
    AppNavigationPage.globalAssistant ||
    AppNavigationPage.gameAssistant => AssistantChatScreen(
      useGlobalMode: page == AppNavigationPage.globalAssistant,
      customTitle: page == AppNavigationPage.globalAssistant
          ? providers.read(appSettingsProvider.notifier).copy.globalAiTitle
          : null,
    ),
  };
}
