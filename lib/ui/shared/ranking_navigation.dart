import 'dart:async';

import 'package:flutter/material.dart';

import '../../features/assistant/services/ag_ui_conversation.dart';
import 'game_ranking_screen.dart';

/// Opens the shared ranking route and reports its first visible frame.
final class RankingNavigation {
  NavigatorState? Function()? resolveNavigator;

  Future<RankingOpenResult> open(Future<void> abort) async {
    final cancelled = await Future.any([
      abort.then((_) => true),
      Future.value(false),
    ]);
    if (cancelled) return RankingOpenResult.unavailable;
    final navigator = resolveNavigator?.call();
    if (navigator == null || !navigator.mounted) {
      return RankingOpenResult.unavailable;
    }
    Route<dynamic>? current;
    navigator.popUntil((route) {
      current = route;
      return true;
    });
    if (current is! PageRoute || current?.isCurrent != true) {
      return RankingOpenResult.unavailable;
    }
    if (current?.settings.name == GameRankingScreen.routeName) {
      return RankingOpenResult.alreadyOpen;
    }
    final presentation = _RankingPresentation();
    final Future<void> popped;
    try {
      popped = navigator.pushNamed<void>(
        GameRankingScreen.routeName,
        arguments: presentation,
      );
    } on FlutterError {
      return RankingOpenResult.unavailable;
    }
    return Future.any([
      presentation.visible.future,
      popped.then((_) => RankingOpenResult.unavailable),
      abort.then((_) => RankingOpenResult.unavailable),
    ]).timeout(
      const Duration(seconds: 3),
      onTimeout: () => RankingOpenResult.unavailable,
    );
  }

  static Widget observe(BuildContext context, Widget child) {
    final route = ModalRoute.of(context);
    final args = route?.settings.arguments;
    if (args is _RankingPresentation && !args.visible.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted &&
            route?.isCurrent == true &&
            !args.visible.isCompleted) {
          args.visible.complete(RankingOpenResult.opened);
        }
      });
    }
    return child;
  }
}

final class _RankingPresentation {
  final visible = Completer<RankingOpenResult>();
}
