import 'package:board_game_agent/ui/shared/assistant/frost_snow_composer_surface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'FrostSnow animates during display, pauses behind routes or background, and stops under reduced motion',
    (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(
            body: Center(
              child: FrostSnowComposerSurface(
                focused: false,
                sendPulse: 0,
                child: SizedBox(width: 560, height: 110),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.hasRunningAnimations, isTrue);

      final FrostSnowComposerSurfaceState state = tester.state(
        find.byType(FrostSnowComposerSurface),
      );
      expect(state.debugFlakeCount, 58);
      expect(state.debugMaxRidgeHeight, greaterThan(4.0));

      // Backgrounding pauses the ticker.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.hasRunningAnimations, isTrue);

      // Covering with another route pauses the ticker.
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Other page')),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);

      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.hasRunningAnimations, isTrue);

      // Reduced motion disables the ticker while keeping static snow ridge & frost.
      await tester.pumpWidget(
        MaterialApp(
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const Scaffold(
            body: Center(
              child: FrostSnowComposerSurface(
                focused: true,
                sendPulse: 0,
                child: SizedBox(width: 560, height: 110),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FrostSnow ridge brushing carves snow height, spawns puffs, and sendPulse shakes snow',
    (WidgetTester tester) async {
      int pulse = 0;
      late StateSetter updateHost;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (BuildContext context, StateSetter setState) {
                  updateHost = setState;
                  return FrostSnowComposerSurface(
                    focused: true,
                    sendPulse: pulse,
                    child: const SizedBox(width: 560, height: 110),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));

      final FrostSnowComposerSurfaceState state = tester.state(
        find.byType(FrostSnowComposerSurface),
      );
      final double beforeHeight = state.debugRidgeHeightAt(280);
      expect(beforeHeight, greaterThan(5.0));

      // Brush pointer across the top snow ridge around center.
      final Rect rect = tester.getRect(find.byType(FrostSnowComposerSurface));
      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset(rect.left + 220, rect.top + 2));
      for (int step = 0; step < 6; step++) {
        await mouse.moveTo(Offset(rect.left + 230 + step * 18, rect.top + 2));
        await tester.pump(const Duration(milliseconds: 16));
      }

      final double afterHeight = state.debugRidgeHeightAt(280);
      expect(afterHeight, lessThan(beforeHeight - 0.5));
      expect(state.debugPuffCount, greaterThan(0));

      // Let puffs dissipate, then verify sendPulse scatters a fresh burst of puffs.
      for (int i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(state.debugPuffCount, 0);

      updateHost(() => pulse++);
      await tester.pump(const Duration(milliseconds: 16));
      expect(state.debugPuffCount, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Compact mobile mode uses lightweight snow budget, touch ridge brushing, and curtain suppression during recording',
    (WidgetTester tester) async {
      bool suppress = false;
      late StateSetter updateHost;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (BuildContext context, StateSetter setState) {
                  updateHost = setState;
                  return FrostSnowComposerSurface(
                    focused: false,
                    sendPulse: 0,
                    compact: true,
                    capsule: true,
                    suppressCurtain: suppress,
                    child: const SizedBox(width: 340, height: 64),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));

      final FrostSnowComposerSurfaceState state = tester.state(
        find.byType(FrostSnowComposerSurface),
      );
      expect(state.debugFlakeCount, 28);
      expect(state.debugMaxRidgeHeight, greaterThan(3.0));
      expect(state.debugMaxRidgeHeight, lessThanOrEqualTo(5.6));

      // Touch swipe across the top snow ridge brushes away snow and spawns puffs.
      final double before = state.debugRidgeHeightAt(170);
      final Rect rect = tester.getRect(find.byType(FrostSnowComposerSurface));
      final TestGesture finger = await tester.startGesture(
        Offset(rect.left + 130, rect.top + 2),
      );
      for (int step = 1; step <= 5; step++) {
        await finger.moveTo(Offset(rect.left + 130 + step * 16, rect.top + 2));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pump(const Duration(milliseconds: 16));

      expect(state.debugRidgeHeightAt(170), lessThan(before - 0.5));
      expect(state.debugPuffCount, greaterThan(0));

      // Suppressing the curtain (mobile recording banner) fades opacity to 0
      // and prevents ridge brushing from spawning new puffs.
      for (int i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(state.debugPuffCount, 0);

      updateHost(() => suppress = true);
      await tester.pump(const Duration(milliseconds: 240));
      final AnimatedOpacity overlayOpacity = tester.widget<AnimatedOpacity>(
        find.descendant(
          of: find.byType(FrostSnowComposerSurface),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(overlayOpacity.opacity, 0.0);

      final TestGesture blocked = await tester.startGesture(
        Offset(rect.left + 150, rect.top + 2),
      );
      await blocked.moveTo(Offset(rect.left + 200, rect.top + 2));
      await tester.pump(const Duration(milliseconds: 16));
      await blocked.up();
      expect(state.debugPuffCount, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
