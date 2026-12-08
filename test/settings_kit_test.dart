import 'package:board_game_agent/ui/shared/settings_kit/settings_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'settings_kit mobile primitives support account hero, nav rows, picker sheet, and sub-pages standalone',
    (tester) async {
      bool signedIn = false;
      bool voiceEnabled = true;
      String selectedLang = 'zh';
      String speed = 'standard';

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: StatefulBuilder(
            builder: (context, setState) {
              final style = SettingsKitStyle.fromTheme(Theme.of(context));
              return SettingsKitScope(
                style: style,
                child: Builder(
                  builder: (kitContext) {
                    return SettingsMobileScaffold(
                      title: 'Settings',
                      headerTrailing: const SettingsHeaderActionButton(
                        icon: Icons.import_export_rounded,
                        label: 'Transfer',
                      ),
                      children: <Widget>[
                        SettingsAccountHeroCard(
                          key: const ValueKey('kit-account-hero'),
                          signedIn: signedIn,
                          leading: const Icon(Icons.person_outline_rounded),
                          title: signedIn ? 'Alex' : 'Sign in',
                          subtitle: signedIn
                              ? 'alex@example.com'
                              : 'Sync preferences',
                          statusLabel: signedIn ? 'Signed in' : null,
                          actionLabel: signedIn ? 'Manage' : 'Sign in',
                          onTap: () => setState(() => signedIn = !signedIn),
                        ),
                        const SettingsSectionLabel('Preferences'),
                        SettingsGroupCard(
                          children: <Widget>[
                            SettingsNavRow(
                              key: const ValueKey('kit-lang-row'),
                              title: 'Language',
                              valueText: selectedLang == 'zh'
                                  ? '简体中文'
                                  : 'English',
                              onTap: () async {
                                final picked =
                                    await showSettingsPickerSheet<String>(
                                      context: kitContext,
                                      title: 'Language',
                                      selectedValue: selectedLang,
                                      options:
                                          const <SettingsPickerOption<String>>[
                                            SettingsPickerOption(
                                              value: 'zh',
                                              label: '简体中文',
                                            ),
                                            SettingsPickerOption(
                                              value: 'en',
                                              label: 'English',
                                            ),
                                          ],
                                    );
                                if (picked != null) {
                                  setState(() => selectedLang = picked);
                                }
                              },
                            ),
                            SettingsCompactSwitchRow(
                              key: const ValueKey('kit-compact-switch'),
                              title: 'Voice output',
                              value: voiceEnabled,
                              onChanged: (v) =>
                                  setState(() => voiceEnabled = v),
                            ),
                            SettingsNavRow(
                              key: const ValueKey('kit-open-subpage'),
                              title: 'AI Service',
                              subtitle: 'OpenAI · gpt-5',
                              trailingBadge: const SettingsStatusBadge(
                                label: 'Ready',
                                tone: SettingsStatusTone.success,
                                compact: true,
                              ),
                              onTap: () => Navigator.of(kitContext).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => SettingsKitScope(
                                    style: style,
                                    child: StatefulBuilder(
                                      builder: (subContext, setSubState) =>
                                          SettingsSubPageScaffold(
                                            title: 'AI Service',
                                            stickyFooter: FilledButton(
                                              key: const ValueKey(
                                                'kit-subpage-save',
                                              ),
                                              onPressed: () {},
                                              child: const Text('Save'),
                                            ),
                                            children: <Widget>[
                                              SettingsGroupCard(
                                                children: <Widget>[
                                                  SettingsFormFieldRow(
                                                    label: 'Speed',
                                                    child:
                                                        SettingsSegmentedControl<
                                                          String
                                                        >(
                                                          key: const ValueKey(
                                                            'kit-expanded-seg',
                                                          ),
                                                          expand: true,
                                                          selectedValue: speed,
                                                          options: const [
                                                            SettingsSegmentOption(
                                                              value: 'standard',
                                                              label: 'Standard',
                                                            ),
                                                            SettingsSegmentOption(
                                                              value: 'fast',
                                                              label: 'Fast',
                                                              highlightAccent:
                                                                  true,
                                                            ),
                                                          ],
                                                          onChanged: (v) =>
                                                              setSubState(
                                                                () => speed = v,
                                                              ),
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Toggle account hero from guest to signed-in.
      expect(find.text('Sync preferences'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kit-account-hero')));
      await tester.pumpAndSettle();
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('Signed in'), findsOneWidget);

      // Pick language via bottom sheet.
      await tester.tap(find.byKey(const ValueKey('kit-lang-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(selectedLang, 'en');

      // Toggle compact switch.
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(voiceEnabled, isFalse);

      // Push sub-page with sticky footer & expanded segmented control.
      await tester.tap(find.byKey(const ValueKey('kit-open-subpage')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kit-subpage-save')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('kit-expanded-seg'))).width,
        greaterThan(300),
      );
      await tester.tap(find.text('Fast'));
      await tester.pumpAndSettle();
      expect(speed, 'fast');
      expect(tester.takeException(), isNull);
    },
  );
}
