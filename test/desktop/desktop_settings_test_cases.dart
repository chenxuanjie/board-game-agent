part of '../desktop_workspace_test.dart';

class _DesktopSettingsTestContext {
  const _DesktopSettingsTestContext({
    required ProviderContainer Function() controller,
    required _InMemoryPreferencesService Function() preferences,
  }) : _controller = controller,
       _preferences = preferences;

  final ProviderContainer Function() _controller;
  final _InMemoryPreferencesService Function() _preferences;

  ProviderContainer get controller => _controller();
  _InMemoryPreferencesService get preferences => _preferences();
}

Future<void> _selectDesktopSettingsTab(
  WidgetTester tester,
  String tab, {
  bool settle = true,
}) async {
  final finder = find.byKey(ValueKey<String>('desktop-settings-tab-$tab'));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

void _registerDesktopSettingsTests(_DesktopSettingsTestContext context) {
  testWidgets(
    'desktop Windows update shortcut invokes the check action separately from About',
    (tester) async {
      var checks = 0, about = 0;
      await _mount(
        tester,
        context.controller,
        const Size(1280, 800),
        onCheckUpdates: () => checks++,
        onOpenAbout: () => about++,
      );
      await _navigate(tester, '设置');
      await _selectDesktopSettingsTab(tester, 'about');
      final update = find.byKey(
        const ValueKey('desktop-settings-check-updates'),
      );
      await tester.ensureVisible(update);
      await tester.tap(update);
      await tester.pumpAndSettle();
      expect(checks, 1);
      expect(about, 0);
      expect(find.text('检查 Windows 更新'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('settings keeps AI configuration inline and invokes About', (
    tester,
  ) async {
    var aboutCalls = 0;
    await _mount(
      tester,
      context.controller,
      const Size(1280, 800),
      onOpenAbout: () => aboutCalls++,
    );
    await _navigate(tester, '设置');
    await _selectDesktopSettingsTab(tester, 'about');
    await tester.ensureVisible(find.text('关于应用'));
    await tester.tap(find.text('关于应用'));
    await tester.pumpAndSettle();
    expect(aboutCalls, 1);
    expect(find.byType(DesktopSettingsPane), findsOneWidget);
    await _selectDesktopSettingsTab(tester, 'ai');
    expect(
      find.byKey(const ValueKey<String>('desktop-settings-ai-save-check')),
      findsOneWidget,
    );
    expect(find.text('详细设置'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'settings controls reflect real state and disable unsupported actions',
    (tester) async {
      await context.controller.ai.saveAiApiConfig(
        context.controller.ai.aiApiConfig.copyWith(
          apiKey: 'test-secret-key',
          model: 'gpt-5.6-sol',
        ),
      );
      expect(context.preferences._aiApiConfig?.apiKey, 'test-secret-key');
      await _mount(tester, context.controller, const Size(1280, 800));
      await _navigate(tester, '设置');

      final Finder updateSwitchRow = find.byKey(
        const ValueKey<String>('desktop-settings-startup-update-check'),
      );
      final Switch updateSwitch = tester.widget<Switch>(
        find.descendant(of: updateSwitchRow, matching: find.byType(Switch)),
      );
      expect(updateSwitch.onChanged, isNotNull);
      await tester.tap(
        find.descendant(of: updateSwitchRow, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(context.controller.settings.checkForUpdates, isFalse);
      expect(context.preferences._checkForUpdates, isFalse);

      final Finder voiceSwitchRow = find.byKey(
        const ValueKey<String>('desktop-settings-voice-reply'),
      );
      final Switch voiceSwitch = tester.widget<Switch>(
        find.descendant(of: voiceSwitchRow, matching: find.byType(Switch)),
      );
      expect(voiceSwitch.onChanged, isNull);

      expect(find.text('夜幕棋局'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('desktop-settings-theme-classic')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('desktop-settings-theme-cinema')),
        findsNothing,
      );
      final Finder spatialTheme = find.byKey(
        ValueKey<String>(
          'desktop-settings-theme-${ColorSchemeOption.spatialCinema.code}',
        ),
      );
      await tester.tap(_desktopCardAction(spatialTheme));
      await tester.pumpAndSettle();
      expect(context.preferences._colorScheme, ColorSchemeOption.spatialCinema);

      final Finder warmwoodTheme = find.byKey(
        ValueKey<String>(
          'desktop-settings-theme-${ColorSchemeOption.warmwoodStudy.code}',
        ),
      );
      await tester.tap(_desktopCardAction(warmwoodTheme));
      await tester.pumpAndSettle();
      expect(context.controller.colorScheme, ColorSchemeOption.warmwoodStudy);
      expect(context.preferences._colorScheme, ColorSchemeOption.warmwoodStudy);

      await _selectDesktopSettingsTab(tester, 'ai');
      final Finder apiKeyField = find.byKey(
        const ValueKey<String>('desktop-settings-ai-api-key'),
      );
      expect(tester.widget<TextField>(apiKeyField).obscureText, isTrue);
      await tester.tap(find.byTooltip('显示 API Key'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(apiKeyField).obscureText, isFalse);
      expect(
        tester.widget<TextField>(apiKeyField).controller?.text,
        'test-secret-key',
      );

      expect(find.byType(Slider), findsNothing);
      expect(find.text('立即同步'), findsNothing);
      expect(find.text('恢复默认设置'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('desktop AI card exposes provider and discovered-model menus', (
    tester,
  ) async {
    await _mount(tester, context.controller, const Size(1280, 800));
    await _navigate(tester, '设置');
    await _selectDesktopSettingsTab(tester, 'ai');

    for (final key in <String>[
      'desktop-settings-ai-provider',
      'desktop-settings-ai-model',
    ]) {
      final field = find.descendant(
        of: find.byKey(ValueKey<String>(key)),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      expect(field, findsOneWidget);
      final dropdown = find.descendant(
        of: field,
        matching: find.byType(DropdownButton<String>),
      );
      expect(
        tester.widget<DropdownButton<String>>(dropdown).borderRadius,
        BorderRadius.circular(12),
      );
    }
    await tester.enterText(
      find.byKey(const ValueKey<String>('desktop-settings-ai-api-key')),
      'desktop-secret',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('desktop-settings-ai-base-url')),
      'https://desktop.example/v1',
    );
    expect(
      find.byKey(const ValueKey<String>('desktop-settings-ai-save-check')),
      findsOneWidget,
    );
    expect(find.text('详细设置'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('default AI service hides base URL and API key fields', (
    tester,
  ) async {
    await context.controller.ai.saveAiApiConfig(AiApiConfig.defaultLoomex);
    await _mount(tester, context.controller, const Size(1280, 800));
    await _navigate(tester, '设置');
    await _selectDesktopSettingsTab(tester, 'ai');
    expect(find.text('默认AI服务'), findsWidgets);
    expect(find.text('Loomex'), findsNothing);
    expect(
      find
          .byKey(const ValueKey<String>('desktop-settings-ai-base-url'))
          .hitTestable(),
      findsNothing,
    );
    expect(
      find
          .byKey(const ValueKey<String>('desktop-settings-ai-api-key'))
          .hitTestable(),
      findsNothing,
    );
  });

  testWidgets('desktop WebDAV settings use an independent connection page', (
    tester,
  ) async {
    final webDav = WebDavSettingsController(
      store: _MemoryWebDavSettingsStore(const WebDavSettings()),
      connectionTester: const _SuccessfulWebDavConnectionTester(),
    );
    await webDav.load();
    addTearDown(webDav.dispose);
    final providers = await _createController(webDav: webDav);
    addTearDown(providers.dispose);
    await _mount(tester, providers, const Size(1280, 800));
    await _navigate(tester, '设置');
    await _selectDesktopSettingsTab(tester, 'data');
    final entry = find.byKey(const ValueKey('desktop-settings-webdav-config'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-screen')), findsNothing);
    expect(find.text('WebDAV 备用连接'), findsWidgets);
    expect(
      find.byKey(const ValueKey('desktop-settings-webdav-username')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('desktop-settings-webdav-password')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  test(
    'desktop AI settings service persists and checks all card fields',
    () async {
      final List<DesktopAiCheckStep> steps = <DesktopAiCheckStep>[];
      final DesktopAiSettingsResult result =
          await DesktopAiSettingsService(context.controller.ai).saveAndCheck(
            const DesktopAiSettingsDraft(
              provider: 'Desktop Provider',
              model: 'gpt-5.6-sol',
              apiKey: 'desktop-secret',
              baseUrl: 'https://desktop.example/v1',
              reasoningEffort: AiReasoningEffort.high,
              responseSpeed: AiResponseSpeed.fast,
            ),
            onProgress: steps.add,
          );

      expect(result.connected, isTrue);
      expect(context.controller.ai.aiApiConfig.name, 'Desktop Provider');
      expect(context.controller.ai.aiApiConfig.model, 'gpt-5.6-sol');
      expect(context.controller.ai.aiApiConfig.apiKey, 'desktop-secret');
      expect(
        context.controller.ai.aiApiConfig.reasoningEffort,
        AiReasoningEffort.high,
      );
      expect(
        context.controller.ai.aiApiConfig.responseSpeed,
        AiResponseSpeed.fast,
      );
      expect(steps, <DesktopAiCheckStep>[
        DesktopAiCheckStep.saving,
        DesktopAiCheckStep.loadingModels,
        DesktopAiCheckStep.probingChat,
      ]);
      expect(
        context.controller.ai.aiApiConfig.baseUrl,
        'https://desktop.example/v1',
      );
      expect(context.preferences._aiApiConfig?.name, 'Desktop Provider');
      expect(
        context.controller.ai.aiConnectivityStatus.state,
        ConnectivityState.success,
      );
    },
  );

  testWidgets('desktop AI card shows model-specific effort and Fast controls', (
    tester,
  ) async {
    await context.controller.ai.saveAiApiConfig(
      context.controller.ai.aiApiConfig.copyWith(model: 'gpt-6-astra'),
    );
    await _mount(tester, context.controller, const Size(1280, 800));
    await _navigate(tester, '设置');
    await _selectDesktopSettingsTab(tester, 'ai');

    final Finder effort = find.byKey(
      const ValueKey<String>('desktop-settings-ai-reasoning'),
    );
    final Finder speed = find.byKey(
      const ValueKey<String>('desktop-settings-ai-speed'),
    );
    expect(effort, findsOneWidget);
    expect(speed, findsOneWidget);
    await tester.ensureVisible(effort);
    expect(find.text('无'), findsNothing);
    expect(find.text('自动'), findsNothing);
    expect(
      find.descendant(of: effort, matching: find.text('最高')),
      findsOneWidget,
    );
    await tester.tap(find.descendant(of: effort, matching: find.text('最高')));
    await tester.pumpAndSettle();
    expect(find.textContaining('配置已修改，请保存并检测'), findsOneWidget);
    expect(find.textContaining('请求值：'), findsNothing);

    final speedControl = tester
        .widget<SettingsSegmentedControl<AiResponseSpeed>>(speed);
    expect(speedControl.selectedValue, AiResponseSpeed.standard);
    expect(speedControl.options.map((option) => option.value), [
      AiResponseSpeed.standard,
      AiResponseSpeed.fast,
    ]);
    await tester.ensureVisible(speed);
    await tester.tap(find.descendant(of: speed, matching: find.text('快速')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fast 可能额外计费'), findsOneWidget);
    expect(find.textContaining('service_tier='), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop AI check reports model and chat probe stages', (
    tester,
  ) async {
    final _GatedDesktopAiService aiService = _GatedDesktopAiService();
    final ProviderContainer local = createTestWorkspace(
      preferencesService: _InMemoryPreferencesService(),
      aiService: aiService,
      gameManifestService: FixtureGameManifestService(),
      remoteAssetService: OfflineAssets(),
      speechService: SpeechService(),
      ttsService: UnavailableTts(),
    );
    addTearDown(local.dispose);
    await local.ai.saveAiApiConfig(
      local.ai.aiApiConfig.copyWith(model: 'gpt-5.6-sol', apiKey: 'test-key'),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: local,
        child: MaterialApp(
          theme: buildDesktopTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: DesktopSettingsPane(
                focusAiSettings: true,
                onOpenAbout: () {},
              ),
            ),
          ),
        ),
      ),
    );

    final Finder button = find.byKey(
      const ValueKey<String>('desktop-settings-ai-save-check'),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(find.textContaining('正在获取 /models'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('desktop-settings-ai-status')),
      findsOneWidget,
    );

    aiService.models.complete(const <AiModel>[AiModel(id: 'gpt-5.6-sol')]);
    await tester.pump();
    expect(find.textContaining('正在探测 Chat Completions'), findsOneWidget);

    aiService.health.complete(
      const AiHealthResult(
        success: true,
        message: 'ok',
        latency: Duration.zero,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('强度与 Fast 尚未验证'), findsOneWidget);
    expect(find.textContaining('连接正常：已保存'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('desktop-settings-ai-feedback')),
      findsNothing,
    );

    final Finder speed = find.byKey(
      const ValueKey<String>('desktop-settings-ai-speed'),
    );
    await tester.ensureVisible(speed);
    await tester.tap(find.descendant(of: speed, matching: find.text('快速')));
    await tester.pumpAndSettle();
    expect(find.textContaining('配置已修改，请保存并检测'), findsOneWidget);
    expect(find.textContaining('连接正常：'), findsNothing);
  });

  test('desktop AI settings discovers models before one is selected', () async {
    final DesktopAiSettingsResult result =
        await DesktopAiSettingsService(context.controller.ai).saveAndCheck(
          const DesktopAiSettingsDraft(
            provider: 'Desktop Provider',
            model: '',
            apiKey: 'desktop-secret',
            baseUrl: 'https://desktop.example/v1',
          ),
        );

    expect(result.connected, isFalse);
    expect(result.modelCount, 3);
    expect(
      context.controller.ai.availableAiModels.map((AiModel m) => m.id),
      <String>['gpt-5.5', 'gpt-5.6-sol', 'text-embedding-3-large'],
    );
    expect(context.controller.ai.aiApiConfig.model, isEmpty);
    expect(
      context.controller.ai.aiConnectivityStatus.state,
      ConnectivityState.warning,
    );
  });

  test(
    'discovery preserves all returned models without deleting a saved selection',
    () async {
      await context.controller.ai.saveAiApiConfig(
        context.controller.ai.aiApiConfig.copyWith(
          model: 'gpt-5.5',
          reasoningEffort: AiReasoningEffort.high,
        ),
      );

      final List<AiModel> visible = await context.controller.ai
          .refreshAiModels();

      expect(visible.map((AiModel model) => model.id), <String>[
        'gpt-5.5',
        'gpt-5.6-sol',
        'text-embedding-3-large',
      ]);
      expect(context.controller.ai.aiApiConfig.model, 'gpt-5.5');
      expect(context.controller.ai.selectedAiModelResolution.isUsable, isTrue);
      await context.controller.ai.setAiReasoningEffort(
        AiReasoningEffort.automatic,
      );
      expect(
        context.controller.ai.aiApiConfig.reasoningEffort,
        AiReasoningEffort.automatic,
      );
    },
  );

  test(
    'changing reasoning keeps discovery and retains stored effort across models',
    () async {
      await context.controller.ai.saveAiApiConfig(
        context.controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-sol'),
      );
      await context.controller.ai.refreshAiModels();
      await context.controller.ai.setAiReasoningEffort(AiReasoningEffort.none);

      expect(context.controller.ai.availableAiModels, hasLength(3));
      await context.controller.ai.setAiModel('gpt-6-astra');
      expect(
        context.controller.ai.aiApiConfig.reasoningEffort,
        AiReasoningEffort.none,
      );
      expect(context.controller.ai.availableAiModels, hasLength(3));
    },
  );

  testWidgets('switching to English updates the desktop settings shell', (
    tester,
  ) async {
    await _mount(tester, context.controller, const Size(1280, 800));
    await _navigate(tester, '设置');

    await tester.tap(
      find.byKey(const ValueKey<String>('desktop-settings-language')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    for (int attempt = 0; attempt < 30; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.text('General & Appearance').evaluate().isNotEmpty) {
        break;
      }
    }

    expect(context.controller.language, AppLanguage.en);
    expect(find.text('App preferences and services'), findsNothing);
    expect(find.text('General & Appearance'), findsOneWidget);
    expect(find.text('Interface language'), findsOneWidget);
    expect(find.text('Import / Export'), findsOneWidget);
    expect(find.text('AI Service'), findsOneWidget);
    expect(find.text('Appearance & Theme'), findsOneWidget);
    expect(find.text('Notification Settings'), findsNothing);
    expect(find.text('Library & Connections'), findsOneWidget);
    expect(find.text('About & Updates'), findsOneWidget);
    expect(find.text('应用偏好与服务'), findsNothing);
    expect(find.text('通知设置'), findsNothing);
    await _selectDesktopSettingsTab(tester, 'ai', settle: false);
    final speed = find.byKey(
      const ValueKey<String>('desktop-settings-ai-speed'),
    );
    await tester.ensureVisible(speed);
    expect(
      find.descendant(of: speed, matching: find.text('Standard')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.descendant(of: speed, matching: find.text('Fast')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Standard (Default)'), findsNothing);
    expect(find.text('标准'), findsNothing);
    expect(find.text('快速'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'focusAiSettings opens AI tab directly and settings tabs unify 10px button shapes',
    (tester) async {
      final webDav = WebDavSettingsController(
        store: _MemoryWebDavSettingsStore(const WebDavSettings()),
        connectionTester: const _SuccessfulWebDavConnectionTester(),
      );
      await webDav.load();
      addTearDown(webDav.dispose);
      final providers = await _createController(webDav: webDav);
      addTearDown(providers.dispose);
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: providers,
          child: MaterialApp(
            theme: buildDesktopTheme(),
            home: Scaffold(
              body: DesktopMetricsScope(
                metrics: DesktopResponsive.metricsFor(const Size(1280, 800)),
                child: SingleChildScrollView(
                  child: DesktopSettingsPane(
                    focusAiSettings: true,
                    onOpenAbout: () {},
                    onCheckUpdates: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // focusAiSettings opens straight on the AI tab, hides reasoning for
      // non-reasoning models, and unifies all input/control heights to 40px.
      expect(
        find.byKey(const ValueKey<String>('desktop-settings-panel-ai')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('desktop-settings-ai-reasoning')),
        findsNothing,
      );
      for (final key in const <String>[
        'desktop-settings-ai-provider',
        'desktop-settings-ai-base-url',
        'desktop-settings-ai-api-key',
        'desktop-settings-ai-model',
        'desktop-settings-ai-speed',
      ]) {
        expect(
          tester.getSize(find.byKey(ValueKey<String>(key))).height,
          closeTo(40, 1.0),
        );
      }
      final saveSurface = tester.widget<Container>(
        find.byKey(const ValueKey('loading-action-surface')),
      );
      expect(
        (saveSurface.decoration as BoxDecoration?)?.borderRadius,
        BorderRadius.circular(10),
      );
      expect(
        tester
            .getSize(
              find.byKey(
                const ValueKey<String>('desktop-settings-ai-save-check'),
              ),
            )
            .height,
        closeTo(40, 1.0),
      );

      // Library & Connections tab unifies all action buttons to 10px rounded-rect.
      await _selectDesktopSettingsTab(tester, 'data');
      for (final key in const <String>[
        'library-check-quick',
        'desktop-settings-test-sources',
        'desktop-settings-webdav-config',
      ]) {
        final button = tester.widget<ButtonStyleButton>(
          find.byKey(ValueKey<String>(key)),
        );
        final shape =
            button.style?.shape?.resolve(<WidgetState>{})
                as RoundedRectangleBorder?;
        expect(shape?.borderRadius, BorderRadius.circular(10));
      }

      // About tab unifies both buttons to 10px rounded-rect.
      await _selectDesktopSettingsTab(tester, 'about');
      for (final key in const <String>[
        'desktop-settings-check-updates',
        'desktop-settings-open-about',
      ]) {
        final button = tester.widget<ButtonStyleButton>(
          find.byKey(ValueKey<String>(key)),
        );
        final shape =
            button.style?.shape?.resolve(<WidgetState>{})
                as RoundedRectangleBorder?;
        expect(shape?.borderRadius, BorderRadius.circular(10));
      }

      // Spatial Cinema keeps LoadingActionButton parity on AI Save & check.
      await context.controller.settings.setColorScheme(
        ColorSchemeOption.spatialCinema,
      );
      await tester.pumpAndSettle();
      await _selectDesktopSettingsTab(tester, 'ai');
      final spatialSaveSurface = tester.widget<Container>(
        find.byKey(const ValueKey('loading-action-surface')),
      );
      expect(
        (spatialSaveSurface.decoration as BoxDecoration?)?.borderRadius,
        BorderRadius.circular(10),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _GatedDesktopAiService extends _FakeAiService {
  final Completer<List<AiModel>> models = Completer<List<AiModel>>();
  final Completer<AiHealthResult> health = Completer<AiHealthResult>();

  @override
  Future<List<AiModel>> listModels(AiApiConfig config) => models.future;

  @override
  Future<AiHealthResult> checkConnection(AiApiConfig config) => health.future;
}
