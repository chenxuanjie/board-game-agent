import 'package:board_game_agent/ui/shared/settings_kit/settings_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'settings_kit works standalone with SettingsKitStyle.fromTheme and uniform 40px controls',
    (tester) async {
      String activeTab = 'general';
      String selectedOption = 'a';
      String segment = 'fast';
      bool toggleValue = true;
      final TextEditingController textController = TextEditingController(
        text: 'https://example.invalid/v1',
      );
      addTearDown(textController.dispose);

      await tester.binding.setSurfaceSize(const Size(1024, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) {
                  final style = SettingsKitStyle.fromTheme(Theme.of(context));
                  return SettingsKitScope(
                    style: style,
                    child: SettingsPageScaffold(
                      title: 'Settings',
                      activeTabId: activeTab,
                      onSelectTab: (id) => setState(() => activeTab = id),
                      headerTrailing: const SettingsHeaderActionButton(
                        icon: Icons.import_export_rounded,
                        label: 'Transfer',
                      ),
                      tabs: <SettingsTabSpec>[
                        SettingsTabSpec(
                          id: 'general',
                          tabKey: const ValueKey('kit-tab-general'),
                          label: 'General',
                          builder: (_) => SettingsGroupCard(
                            footer: const SettingsStatusBadge(
                              label: 'Ready',
                              tone: SettingsStatusTone.success,
                            ),
                            children: <Widget>[
                              SettingsRow(
                                title: 'Endpoint',
                                subtitle: 'Reusable text input',
                                trailing: SettingsTextField(
                                  fieldKey: const ValueKey('kit-text'),
                                  controller: textController,
                                  width: 320,
                                ),
                              ),
                              SettingsRow(
                                title: 'Preset',
                                subtitle: 'Reusable dropdown',
                                trailing: SettingsDropdownField<String>(
                                  fieldKey: const ValueKey('kit-dropdown'),
                                  value: selectedOption,
                                  items: const <String>['a', 'b'],
                                  labelOf: (v) => 'Option $v',
                                  width: 320,
                                  onChanged: (v) => setState(
                                    () => selectedOption = v ?? selectedOption,
                                  ),
                                ),
                              ),
                              SettingsRow(
                                title: 'Mode',
                                subtitle: 'Reusable segmented control',
                                trailing: SettingsSegmentedControl<String>(
                                  key: const ValueKey('kit-segment'),
                                  selectedValue: segment,
                                  options:
                                      const <SettingsSegmentOption<String>>[
                                        SettingsSegmentOption(
                                          value: 'standard',
                                          label: 'Standard',
                                        ),
                                        SettingsSegmentOption(
                                          value: 'fast',
                                          label: 'Fast',
                                          highlightAccent: true,
                                        ),
                                      ],
                                  onChanged: (v) => setState(() => segment = v),
                                ),
                              ),
                              SettingsSwitchRow(
                                key: const ValueKey('kit-switch'),
                                title: 'Enabled',
                                subtitle: 'Reusable switch row',
                                value: toggleValue,
                                onChanged: (v) =>
                                    setState(() => toggleValue = v),
                              ),
                            ],
                          ),
                        ),
                        SettingsTabSpec(
                          id: 'about',
                          tabKey: const ValueKey('kit-tab-about'),
                          label: 'About',
                          builder: (_) => const SettingsGroupCard(
                            children: <Widget>[
                              SettingsIdentityRow(
                                leading: Icon(Icons.apps_rounded),
                                title: 'Shared App',
                                subtitle: 'Zero business dependency',
                                trailing: Text('v1.0.0'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Transfer'), findsOneWidget);
      expect(find.text('Ready'), findsOneWidget);
      for (final key in const <String>[
        'kit-text',
        'kit-dropdown',
        'kit-segment',
      ]) {
        expect(
          tester.getSize(find.byKey(ValueKey<String>(key))).height,
          closeTo(40, 1.0),
        );
      }

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      expect(segment, 'standard');

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(toggleValue, isFalse);

      await tester.tap(find.byKey(const ValueKey('kit-tab-about')));
      await tester.pumpAndSettle();
      expect(find.text('Shared App'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings_kit button styles preserve host theme fontFamily', (
    tester,
  ) async {
    late ButtonStyle outlined;
    late ButtonStyle primary;
    late ButtonStyle textStyleButton;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true, fontFamily: 'CustomHostFont'),
        home: Builder(
          builder: (context) {
            final style = SettingsKitStyle.fromTheme(Theme.of(context));
            outlined = style.outlinedButtonStyle(context);
            primary = style.primaryButtonStyle(context);
            textStyleButton = style.textButtonStyle(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    for (final buttonStyle in [outlined, primary, textStyleButton]) {
      expect(
        buttonStyle.textStyle?.resolve(<WidgetState>{})?.fontFamily,
        'CustomHostFont',
      );
    }
  });

  testWidgets(
    'settings_kit animates sliding tab bar, segmented thumb, conditional reveal, and info pulse',
    (tester) async {
      String activeTab = 'general';
      String segment = 'standard';
      bool showExtra = false;
      SettingsStatusTone statusTone = SettingsStatusTone.info;
      String statusLabel = 'Checking…';
      late StateSetter update;

      await tester.binding.setSurfaceSize(const Size(1024, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  final style = SettingsKitStyle.fromTheme(Theme.of(context));
                  return SettingsKitScope(
                    style: style,
                    child: SettingsPageScaffold(
                      title: 'Motion Test',
                      activeTabId: activeTab,
                      onSelectTab: (id) => setState(() => activeTab = id),
                      tabs: <SettingsTabSpec>[
                        SettingsTabSpec(
                          id: 'general',
                          tabKey: const ValueKey('motion-tab-general'),
                          label: 'General',
                          builder: (_) => SettingsGroupCard(
                            footer: SettingsStatusBadge(
                              label: statusLabel,
                              tone: statusTone,
                              textKey: const ValueKey('motion-status'),
                            ),
                            children: <Widget>[
                              SettingsRow(
                                title: 'Speed',
                                trailing: SettingsSegmentedControl<String>(
                                  key: const ValueKey('motion-segment'),
                                  selectedValue: segment,
                                  options:
                                      const <SettingsSegmentOption<String>>[
                                        SettingsSegmentOption(
                                          value: 'standard',
                                          label: 'Standard',
                                        ),
                                        SettingsSegmentOption(
                                          value: 'fast',
                                          label: 'Fast',
                                          highlightAccent: true,
                                        ),
                                      ],
                                  onChanged: (v) => setState(() => segment = v),
                                ),
                              ),
                              SettingsAnimatedReveal(
                                visible: showExtra,
                                child: const SettingsRow(
                                  key: ValueKey('motion-extra-row'),
                                  title: 'Reasoning',
                                  trailing: Text('High'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        SettingsTabSpec(
                          id: 'about',
                          tabKey: const ValueKey('motion-tab-about'),
                          label: 'About & Updates',
                          builder: (_) => const SettingsGroupCard(
                            children: <Widget>[
                              SettingsRow(
                                title: 'Version',
                                trailing: Text('1.0.0'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // Info status dot pulses with a soft halo shadow.
      await tester.pump(const Duration(milliseconds: 550));
      final dotContainer = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey('settings-status-dot')),
      );
      final dotDecoration = dotContainer.decoration as BoxDecoration?;
      expect(dotDecoration?.boxShadow, isNotEmpty);

      // Switching away from info stops pulsing cleanly so pumpAndSettle finishes.
      update(() {
        statusTone = SettingsStatusTone.success;
        statusLabel = 'Ready';
      });
      await tester.pumpAndSettle();
      final settledDot = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey('settings-status-dot')),
      );
      expect((settledDot.decoration as BoxDecoration?)?.boxShadow, isNull);
      expect(find.text('Ready'), findsOneWidget);

      // Sliding segmented thumb glides between options.
      final Finder thumbFinder = find.byKey(
        const ValueKey('settings-segment-thumb'),
      );
      final double startThumbLeft = tester.getRect(thumbFinder).left;
      await tester.tap(find.text('Fast'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final double midThumbLeft = tester.getRect(thumbFinder).left;
      await tester.pumpAndSettle();
      final double endThumbLeft = tester.getRect(thumbFinder).left;
      expect(midThumbLeft, greaterThan(startThumbLeft));
      expect(endThumbLeft, greaterThan(midThumbLeft));

      // Conditional reveal starts unmounted, unfolds smoothly, and unmounts on hide.
      expect(find.byKey(const ValueKey('motion-extra-row')), findsNothing);
      update(() => showExtra = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final double midRevealHeight = tester
          .getSize(find.byType(SettingsAnimatedReveal))
          .height;
      await tester.pumpAndSettle();
      final double fullRevealHeight = tester
          .getSize(find.byType(SettingsAnimatedReveal))
          .height;
      expect(midRevealHeight, greaterThan(0));
      expect(fullRevealHeight, greaterThan(midRevealHeight));
      expect(find.byKey(const ValueKey('motion-extra-row')), findsOneWidget);

      update(() => showExtra = false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('motion-extra-row')), findsNothing);

      // Sliding tab indicator glides to the newly selected tab and morphs width.
      final Finder tabIndicator = find.byKey(
        const ValueKey('settings-tab-indicator'),
      );
      final Rect startTabRect = tester.getRect(tabIndicator);
      final Rect targetTabRect = tester.getRect(
        find.byKey(const ValueKey('motion-tab-about')),
      );
      await tester.tap(find.byKey(const ValueKey('motion-tab-about')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final Rect midTabRect = tester.getRect(tabIndicator);
      await tester.pumpAndSettle();
      final Rect endTabRect = tester.getRect(tabIndicator);
      expect(midTabRect.left, greaterThan(startTabRect.left));
      expect(endTabRect.left, closeTo(targetTabRect.left, 1.0));
      expect(endTabRect.width, closeTo(targetTabRect.width, 1.0));
      expect(find.text('Version'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings_kit honors MediaQuery.disableAnimations', (
    tester,
  ) async {
    bool showExtra = false;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return SettingsKitScope(
                  style: SettingsKitStyle.fromTheme(Theme.of(context)),
                  child: SettingsGroupCard(
                    footer: const SettingsStatusBadge(
                      label: 'Probing…',
                      tone: SettingsStatusTone.info,
                    ),
                    children: <Widget>[
                      const SettingsRow(title: 'Base', trailing: Text('OK')),
                      SettingsAnimatedReveal(
                        visible: showExtra,
                        child: const SettingsRow(
                          key: ValueKey('reduced-extra'),
                          title: 'Extra',
                          trailing: Text('Shown'),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    // With disableAnimations, info pulse does not run so pumpAndSettle completes.
    await tester.pumpAndSettle();
    final dot = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('settings-status-dot')),
    );
    expect((dot.decoration as BoxDecoration?)?.boxShadow, isNull);

    // Reveal mounts and unmounts immediately without waiting for timers.
    update(() => showExtra = true);
    await tester.pump();
    expect(find.byKey(const ValueKey('reduced-extra')), findsOneWidget);
    update(() => showExtra = false);
    await tester.pump();
    expect(find.byKey(const ValueKey('reduced-extra')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
