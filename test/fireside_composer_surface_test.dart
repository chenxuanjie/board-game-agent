import 'package:board_game_agent/ui/shared/assistant/fireside_composer_surface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Fireside paints during hover and stops behind another route', (
    tester,
  ) async {
    final text = TextEditingController();
    final navigator = GlobalKey<NavigatorState>();
    addTearDown(text.dispose);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: Center(
            child: FiresideComposerSurface(
              textController: text,
              focused: false,
              sendPulse: 0,
              child: const SizedBox(width: 520, height: 110),
            ),
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(770, 280));
    await mouse.moveTo(const Offset(630, 280));
    await tester.pump(const Duration(milliseconds: 20));
    await mouse.moveTo(const Offset(540, 280));
    text.text = '桌游规则';
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.hasRunningAnimations, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);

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
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Fireside spawns symmetric embers, deduplicates repeated wipes, and bursts on sendPulse',
    (tester) async {
      final text = TextEditingController();
      int pulse = 0;
      late StateSetter updateHost;
      addTearDown(text.dispose);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      const double cardWidth = 520;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  updateHost = setState;
                  return FiresideComposerSurface(
                    textController: text,
                    focused: true,
                    sendPulse: pulse,
                    child: const SizedBox(width: cardWidth, height: 110),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));

      final state = tester.state<FiresideComposerSurfaceState>(
        find.byType(FiresideComposerSurface),
      );

      // Verify left/right ember spawn symmetry: neither wing should drift 50px+ outside card.
      final positions = state.debugEmberPositions;
      expect(positions.length, 54);
      final leftWing = positions.where((p) => p.dx < 60).toList();
      final rightWing = positions.where((p) => p.dx > cardWidth - 60).toList();
      expect(leftWing, isNotEmpty);
      expect(rightWing, isNotEmpty);
      final double maxLeftOutside = leftWing.fold(
        0.0,
        (best, p) => p.dx < 0 && -p.dx > best ? -p.dx : best,
      );
      final double maxRightOutside = rightWing.fold(
        0.0,
        (best, p) => p.dx > cardWidth && (p.dx - cardWidth) > best
            ? (p.dx - cardWidth)
            : best,
      );
      expect(maxLeftOutside, lessThanOrEqualTo(42));
      expect(maxRightOutside, lessThanOrEqualTo(42));

      // Scrub repeatedly back and forth across a 120px strip: nearby stamps merge in place.
      final Rect rect = tester.getRect(find.byType(FiresideComposerSurface));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: rect.center);
      for (int pass = 0; pass < 24; pass++) {
        final double targetX = rect.center.dx + (pass.isEven ? 60 : -60);
        await mouse.moveTo(Offset(targetX, rect.center.dy));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(state.debugWipeStampCount, greaterThan(0));
      expect(state.debugWipeStampCount, lessThanOrEqualTo(24));

      // Incrementing sendPulse triggers a 16-spark burst.
      expect(state.debugBurstCount, 0);
      updateHost(() => pulse++);
      await tester.pump(const Duration(milliseconds: 16));
      expect(state.debugBurstCount, 16);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Compact mobile Fireside spawns 22 top-edge embers, melts fog on focus/typing without wipe stamps, and suppresses embers during recording',
    (tester) async {
      final text = TextEditingController();
      bool focused = false;
      bool suppress = false;
      int pulse = 0;
      late StateSetter updateHost;
      addTearDown(text.dispose);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      const double cardWidth = 340;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  updateHost = setState;
                  return FiresideComposerSurface(
                    textController: text,
                    focused: focused,
                    sendPulse: pulse,
                    compact: true,
                    capsule: true,
                    suppressAtmosphere: suppress,
                    child: const SizedBox(width: cardWidth, height: 64),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));

      final state = tester.state<FiresideComposerSurfaceState>(
        find.byType(FiresideComposerSurface),
      );
      expect(state.debugEmberPositions.length, 22);
      for (final Offset pos in state.debugEmberPositions) {
        expect(pos.dx, inInclusiveRange(-14, cardWidth + 14));
      }

      // Touch dragging across the card creates zero wipe stamps (no saveLayer).
      final Rect rect = tester.getRect(find.byType(FiresideComposerSurface));
      final TestGesture finger = await tester.startGesture(rect.centerLeft);
      await finger.moveTo(rect.centerRight);
      await tester.pump(const Duration(milliseconds: 24));
      await finger.up();
      expect(state.debugWipeStampCount, 0);

      // Focus + typing warms the hearth and smoothly melts compact fog opacity.
      final double idleFog = state.debugCompactFogOpacity;
      updateHost(() => focused = true);
      text.text = '壁炉温暖测试';
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(state.debugCompactFogOpacity, lessThan(idleFog - 0.15));
      expect(state.debugWipeStampCount, 0);

      // Send triggers compact 8-spark burst.
      final int beforeBurst = state.debugBurstCount;
      updateHost(() => pulse++);
      await tester.pump(const Duration(milliseconds: 16));
      expect(state.debugBurstCount, greaterThanOrEqualTo(beforeBurst + 8));

      // Suppressing atmosphere (mobile recording banner) fades embers out and
      // prevents send/typing from adding new bursts.
      updateHost(() => suppress = true);
      for (int i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(state.debugAtmosphereOpacity, lessThan(0.05));
      final int suppressedBursts = state.debugBurstCount;
      updateHost(() => pulse++);
      await tester.pump(const Duration(milliseconds: 16));
      expect(state.debugBurstCount, lessThanOrEqualTo(suppressedBursts));
      expect(tester.takeException(), isNull);
    },
  );
}
