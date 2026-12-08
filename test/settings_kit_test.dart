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
}
