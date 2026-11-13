import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/state/app_controller.dart';
import '../../features/assistant/services/ag_ui_conversation.dart';
import '../../features/assistant/services/app_navigation_intent.dart';
import '../../features/games/models/game_info.dart';
import 'game_ranking_screen.dart';

/// Opens existing app pages and waits for the destination to become visible.
class RankingNavigation {
  NavigatorState? Function()? resolveNavigator;

  String? get page {
    final route = _activeRoute()?.route;
    final args = route?.settings.arguments;
    if (args is AppPagePresentation) return args.intent.page.id;
    if (route?.settings.name == GameRankingScreen.routeName) return 'rankings';
    return route?.settings.name == '/' ? 'workspace' : route?.settings.name;
  }

  String? get gameId {
    final args = _activeRoute()?.route.settings.arguments;
    return args is AppPagePresentation ? args.game?.id : null;
  }

  Future<bool> back(Future<void> abort) async {
    final cancelled = await Future.any([
      abort.then((_) => true),
      Future.value(false),
    ]);
    if (cancelled) return false;
    final active = _activeRoute();
    return active != null &&
        active.navigator.canPop() &&
        await active.navigator.maybePop();
  }

  ({NavigatorState navigator, PageRoute<dynamic> route})? _activeRoute() {
    final navigator = resolveNavigator?.call();
    if (navigator == null || !navigator.mounted) return null;
    final route = currentRoute(navigator);
    if (route is! PageRoute || !route.isCurrent) return null;
    return (navigator: navigator, route: route);
  }

  Future<RankingOpenResult> open(Future<void> abort) =>
      _open(GameRankingScreen.routeName, abort);

  Future<RankingOpenResult> openPage(
    AppController controller,
    AppNavigationIntent intent,
    String? source,
    Future<void> abort, {
    bool focusSearch = false,
  }) {
    final game = intent.gameId == null
        ? null
        : controller.games
              .where((game) => game.id == intent.gameId)
              .firstOrNull;
    return _open(
      AppPagePresentation.routeName,
      abort,
      presentation: AppPagePresentation(intent, game, focusSearch: focusSearch),
      canPresent: () =>
          controller.isCurrentAgentRun(source) &&
          (!intent.needsGame ||
              (game != null &&
                  controller.games.any((current) => current.id == game.id))),
      prepareAssistant: intent.page.isAssistant
          ? () => controller.openAssistantFromAgent(source, gameId: game?.id)
          : null,
    );
  }

  Future<RankingOpenResult> _open(
    String routeName,
    Future<void> abort, {
    RankingPresentation? presentation,
    bool Function()? canPresent,
    VoidCallback? Function()? prepareAssistant,
  }) async {
    // Observe already-completed cancellation before invoking Navigator.
    final cancelled = await Future.any([
      abort.then((_) => true),
      Future.value(false),
    ]);
    if (cancelled) return RankingOpenResult.unavailable;

    final active = _activeRoute();
    if (active == null || canPresent?.call() == false) {
      return RankingOpenResult.unavailable;
    }
    final current = active.route.settings.arguments;
    if (active.route.settings.name == routeName &&
        (presentation == null ||
            (presentation is AppPagePresentation &&
                current is AppPagePresentation &&
                presentation.intent.page == current.intent.page &&
                presentation.game?.id == current.game?.id &&
                !presentation.focusSearch))) {
      return RankingOpenResult.alreadyOpen;
    }

    final receipt = presentation ?? RankingPresentation();
    final restore = prepareAssistant?.call();
    if (prepareAssistant != null && restore == null) {
      return RankingOpenResult.unavailable;
    }
    try {
      final popped = active.navigator.pushNamed<void>(
        routeName,
        arguments: receipt,
      );
      if (restore != null) unawaited(popped.then((_) => restore()));
      return await Future.any([
        receipt.visible.future,
        popped.then((_) => RankingOpenResult.unavailable),
        abort.then((_) => RankingOpenResult.unavailable),
      ]).timeout(
        const Duration(seconds: 3),
        onTimeout: () => RankingOpenResult.unavailable,
      );
    } on FlutterError {
      restore?.call();
      return RankingOpenResult.unavailable;
    }
  }

  static Widget observe(BuildContext context, Widget child) =>
      RankingPresentation.observe(context, child);

  static Route<dynamic>? currentRoute(NavigatorState navigator) {
    Route<dynamic>? current;
    navigator.popUntil((route) {
      current = route;
      return true;
    });
    return current;
  }
}

class RankingPresentation {
  final visible = Completer<RankingOpenResult>();

  static Widget observe(BuildContext context, Widget child) {
    final route = ModalRoute.of(context);
    final args = route?.settings.arguments;
    if (args is RankingPresentation && !args.visible.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && route!.isCurrent && !args.visible.isCompleted) {
          args.visible.complete(RankingOpenResult.opened);
        }
      });
    }
    return child;
  }
}

class AppPagePresentation extends RankingPresentation {
  AppPagePresentation(this.intent, this.game, {this.focusSearch = false});

  final bool focusSearch;

  static const routeName = '/agent/page';

  final AppNavigationIntent intent;
  final GameInfo? game;
}
