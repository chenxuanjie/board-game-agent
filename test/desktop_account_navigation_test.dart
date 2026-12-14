import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_identity/app_identity.dart';
import 'package:board_game_agent/app/state/app_bootstrap.dart';
import 'package:board_game_agent/core/localization/app_language.dart';
import 'package:board_game_agent/core/models/app_activity.dart';
import 'package:board_game_agent/core/models/connectivity_status.dart';
import 'package:board_game_agent/core/theme/color_scheme_option.dart';
import 'package:board_game_agent/features/assistant/models/ai_answer_mode.dart';
import 'package:board_game_agent/features/assistant/models/ai_api_config.dart';
import 'package:board_game_agent/features/assistant/models/chat_message.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/assistant/state/voice_provider.dart';
import 'package:board_game_agent/features/games/models/game_info.dart';
import 'package:board_game_agent/features/identity/services/board_personal_store.dart';
import 'package:board_game_agent/features/identity/state/account_runtime.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/features/settings/state/app_settings_provider.dart';
import 'package:board_game_agent/main.dart';
import 'package:board_game_agent/ui/desktop/window_controls.dart';
import 'package:board_game_agent/ui/desktop/workspace.dart';
import 'package:board_game_agent/ui/shared/account_screen.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:powersync/powersync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webdav_settings/webdav_settings.dart';

import 'support/catalog_fixture.dart';
import 'support/memory_conversation_store.dart';
import 'support/memory_login_storage.dart';
import 'support/pump_local_commit.dart';
import 'support/voice_fakes.dart';
import 'support/workspace_fixture.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? false : null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
  });
  testWidgets(
    'AI failure, dictation and sync heartbeat do not rebuild MaterialApp',
    (tester) async {
      final speech = _LevelSpeech();
      final controller = _createWorkspace(
        ai: _FailingAi(),
        speech: speech,
        store: MemoryConversationStore(),
        tts: SilentTts(),
      );
      final account = bindAccount(
        providers: controller,
        savedLoginStorage: MemoryLoginStorage(),
      );
      final store = (await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp('bga-status-');
        final database = PowerSyncDatabase(
          schema: boardPersonalSchema,
          path: '${directory.path}/db.sqlite',
        );
        final store = BoardPersonalStore(database: database, datasetId: 'test');
        addTearDown(() async {
          await store.close();
          await directory.delete(recursive: true);
        });
        await database.initialize();
        return store;
      }))!;
      var storeNotifications = 0;
      store.addListener(() => storeNotifications++);

      final bootstrap = controller.read(appBootstrapProvider) as _TestBootstrap;

      await tester.pumpWidget(
        BoardGameAgentApp(
          providers: controller,

          updateSettingsController: WebDavSettingsController(
            store: _Store(),
            connectionTester: _Tester(),
          ),
        ),
      );
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      await tester.pump(const Duration(seconds: 5));
      var rootBuilds = 0;
      final originalCallback = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is MaterialApp) rootBuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = originalCallback);

      await controller.ai.saveAiApiConfig(
        controller.ai.aiApiConfig.copyWith(model: 'gpt-5.6-luna'),
      );
      await tester.pump();
      final sending = controller.runs.sendPrompt('AI 故障', useGlobalMode: true);
      await tester.pump();
      await sending;
      expect(
        controller.activityLog.activities.any(
          (entry) => entry.kind == AppActivityKind.aiFailed,
        ),
        isTrue,
      );
      await tester.pump();
      expect(rootBuilds, 0);

      final listening = controller.voice.startListening(
        onRecognizedText: (_) {},
      );
      await tester.pump();
      await listening;
      var inputLevelChanges = 0;
      controller.listen(speechLevelProvider, (_, _) => inputLevelChanges++);
      var generalNotifications = 0;
      controller.listen(
        voiceControllerProvider,
        (_, _) => generalNotifications++,
      );
      for (var frame = 0; frame < 20; frame++) {
        speech.emitLevel(frame.isEven ? 0 : 8);
        store.acceptSyncStatus(_status(downloading: frame.isEven));
        await account.auth.loadSavedLogins();
        await tester.pump(const Duration(milliseconds: 16));
        expect(rootBuilds, 0);
      }
      expect(generalNotifications, 0);
      expect(inputLevelChanges, 20);
      expect(storeNotifications, 0);

      // Error and recovery each notify once. Repeated errors do not.
      store.acceptSyncStatus(_status(error: StateError('offline')));
      await tester.pump();
      expect(store.syncError, isNotNull);
      store.acceptSyncStatus(_status(error: StateError('still offline')));
      await tester.pump();
      store.acceptSyncStatus(_status());
      await tester.pump();
      expect(store.syncError, isNull);
      expect(storeNotifications, 2);
      expect(rootBuilds, 0);
      await controller.voice.stopListening();
      expect(controller.voice.speechLevel, 0);

      final oldScheme = controller.colorScheme;
      final scheme = ColorSchemeOption.values.firstWhere(
        (value) => value != oldScheme,
      );
      await controller.settings.setColorScheme(scheme);
      await tester.pump();
      expect(rootBuilds, 1);
      final app = find.byType(MaterialApp);
      expect(
        tester.widget<MaterialApp>(app).theme!.scaffoldBackgroundColor,
        controller.palette.pageBackground,
      );

      final nextLanguage = controller.language == AppLanguage.en
          ? AppLanguage.zhHans
          : AppLanguage.en;
      await controller.settings.setLanguage(nextLanguage);
      await tester.pump();
      expect(rootBuilds, 2);
      expect(
        tester.widget<MaterialApp>(app).locale?.languageCode,
        nextLanguage == AppLanguage.en ? 'en' : 'zh',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await bootstrap.verifyDisposal(tester);
    },
  );

  testWidgets(
    'public resource checks work before and after account login',
    (tester) async {
      await tester.binding.setSurfaceSize(
        defaultTargetPlatform == TargetPlatform.android
            ? const Size(390, 844)
            : const Size(1280, 800),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final remote = _ProbeRemote();
      final controller = _createWorkspace(remote: remote);
      final gateway = _Gateway()..current = null;
      final settings = WebDavSettingsController(
        store: _Store(),
        connectionTester: _Tester(),
      );
      late AccountRuntime account;
      await tester.runAsync(() async {
        account = bindAccount(
          providers: controller,
          savedLoginStorage: MemoryLoginStorage(),

          gatewayFactory: (_) async => gateway,
          switchScope: (_) async {},
        );
        await account.connection.configureService(
          'https://service.example.test',
        );
      });
      final bootstrap = controller.read(appBootstrapProvider) as _TestBootstrap;
      await tester.pumpWidget(
        BoardGameAgentApp(
          providers: controller,

          updateSettingsController: settings,
        ),
      );
      // Drain native storage replies between frames without waiting for the
      // empty fixture's content loading animation to settle.
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find
            .byKey(const ValueKey('app-startup-loading'))
            .evaluate()
            .isEmpty) {
          break;
        }
      }
      expect(find.byKey(const ValueKey('app-startup-loading')), findsNothing);
      expect(account.isBusy, isFalse);

      expect(remote.resourceEvents, isNotEmpty);
      late Future<void> login;
      await tester.runAsync(() async {
        login = account.signIn(account: 'Fixture', password: 'fixture');
        await Future<void>.delayed(Duration.zero);
      });
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (account.isSignedIn && !account.isBusy) break;
      }
      await tester.runAsync(() => login);
      await tester.pump(const Duration(milliseconds: 500));
      expect(account.isSignedIn, isTrue);

      expect(remote.resourceEvents, isNotEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await bootstrap.verifyDisposal(tester);
      await gateway.events.close();
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );
  for (final slowScope in [false, true]) {
    testWidgets(
      'desktop logout shows login directly without a home frame ($slowScope)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        late ProviderContainer controller;
        late _Gateway gateway;
        late AccountRuntime account;
        Completer<void>? scopeGate;
        await tester.runAsync(() async {
          controller = _createWorkspace();
          gateway = _Gateway();
          account = bindAccount(
            httpClientFactory: () => MockClient(
              (_) async => http.Response(
                jsonEncode({
                  'favorites': {},
                  'votes': [],
                  'own_favorites': [],
                  'own_votes': [],
                }),
                200,
              ),
            ),
            providers: controller,
            savedLoginStorage: MemoryLoginStorage(),

            gatewayFactory: (_) async => gateway,
            switchScope: (scope) async {
              if (scope == null) await scopeGate?.future;
            },
          );
          await account.connection.configureService(
            'https://service.example.test',
          );
        });
        final settings = WebDavSettingsController(
          store: _Store(),
          connectionTester: _Tester(),
        );
        final bootstrap =
            controller.read(appBootstrapProvider) as _TestBootstrap;
        await tester.pumpWidget(
          BoardGameAgentApp(
            providers: controller,

            updateSettingsController: settings,
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
        expect(account.isSignedIn, isTrue);
        expect(
          find.byKey(const ValueKey('desktop-window-sidebar-background')),
          findsOneWidget,
        );
        final navigator = Navigator.of(
          tester.element(find.byType(DesktopWorkspace)),
        );
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const AccountScreen()),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('account-sign-out')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('desktop-window-sidebar-background')),
          findsNothing,
        );
        if (slowScope) {
          // The account service runs in runAsync. Its deliberately held gate
          // must belong to that same real clock, rather than the widget clock.
          await tester.runAsync(() async {
            scopeGate = Completer<void>();
          });
        }
        late Future<void> logout;
        await tester.runAsync(() async {
          await tester.ensureVisible(
            find.byKey(const ValueKey('account-sign-out')),
          );
          logout = account.signOut();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump();
        expect(find.byType(DesktopWorkspace), findsNothing);
        expect(find.byKey(const ValueKey('app-startup-loading')), findsNothing);
        if (slowScope) {
          expect(account.dataScopeReady, isFalse);
          expect(find.byType(WindowControls), findsOneWidget);
          expect(find.byType(AccountScreen), findsOneWidget);
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const ValueKey('account-sign-in')),
                )
                .onPressed,
            isNull,
          );
          await tester.tap(find.byType(BackButton));
          await tester.pump();
          expect(find.byType(AccountScreen), findsOneWidget);
          expect(find.byType(DesktopWorkspace), findsNothing);
          expect(
            find.byKey(const ValueKey('app-startup-loading')),
            findsNothing,
          );
          scopeGate!.complete();
        }
        await tester.runAsync(() => logout);
        // Inspect every transition frame, rather than only its settled result.
        // Neither a rebuilt startup screen nor a home route may be painted.
        for (final frame in [
          Duration.zero,
          const Duration(milliseconds: 1),
          const Duration(milliseconds: 16),
          const Duration(milliseconds: 16),
          const Duration(milliseconds: 32),
          const Duration(milliseconds: 120),
          const Duration(milliseconds: 240),
        ]) {
          await tester.pump(frame);
          expect(find.byType(DesktopWorkspace), findsNothing);
          expect(
            find.byKey(const ValueKey('app-startup-loading')),
            findsNothing,
          );
          expect(find.byKey(const ValueKey('account-sign-in')), findsOneWidget);
          expect(find.byType(WindowControls), findsOneWidget);
        }
        await tester.pumpAndSettle();
        expect(find.byType(AccountScreen), findsOneWidget);
        expect(find.byKey(const ValueKey('account-sign-in')), findsOneWidget);
        expect(find.byKey(const ValueKey('account-sign-out')), findsNothing);
        expect(find.byType(WindowControls), findsOneWidget);
        expect(tester.takeException(), isNull);
        // Signing in again must replace the login root with the account home,
        // without treating its rebuilt Navigator as a fresh application start.
        late Future<void> login;
        await tester.runAsync(() async {
          login = account.signIn(
            account: 'Fixture',
            password: 'fixture-password',
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        for (var frame = 0; frame < 4; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            find.byKey(const ValueKey('app-startup-loading')),
            findsNothing,
          );
        }
        await tester.runAsync(() => login);
        await tester.pumpAndSettle();
        expect(find.byType(DesktopWorkspace), findsOneWidget);
        expect(find.byType(AccountScreen), findsNothing);
        expect(
          find.byKey(const ValueKey('desktop-window-sidebar-background')),
          findsOneWidget,
        );
        // A subsequent logout uses the same direct login root. Only an explicit
        // back action after scope completion may return to the guest workspace.
        await tester.runAsync(() async {
          logout = account.signOut();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump();
        await tester.runAsync(() => logout);
        await tester.pumpAndSettle();
        expect(find.byType(AccountScreen), findsOneWidget);
        expect(find.byType(DesktopWorkspace), findsNothing);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(AccountScreen), findsNothing);
        expect(find.byType(DesktopWorkspace), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await bootstrap.verifyDisposal(tester);
        await gateway.events.close();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}

ProviderContainer _createWorkspace({
  RemoteAssetService? remote,
  AiService? ai,
  SpeechService? speech,
  MemoryConversationStore? store,
  TtsService? tts,
}) => createTestWorkspace(
  preferencesService: PreferencesService(),
  aiService: ai ?? _Ai(),
  gameManifestService: FixtureGameManifestService(),
  remoteAssetService: remote ?? RemoteAssetService(),
  speechService: speech ?? NoopCancelSpeech(),
  ttsService: tts ?? NoopStopTts(),
  conversationStore: store,
  providerOverrides: [
    appBootstrapProvider.overrideWith((ref) => _TestBootstrap(ref)),
  ],
);

class _TestBootstrap extends AppBootstrap {
  _TestBootstrap(Ref ref) : super(ref) {
    ref.onDispose(() {
      _disposedEarly |= !_servicesFinished;
      _disposals++;
    });
  }
  bool _servicesFinished = false;
  bool _disposedEarly = false;
  int _disposals = 0;
  Object? _disposalError;

  @override
  Future<void> disposeServices() async {
    try {
      await super.disposeServices();
    } catch (error) {
      _disposalError = error;
      rethrow;
    } finally {
      _servicesFinished = true;
    }
  }

  // The application owns shutdown. Pump both clocks until its completion
  // callback releases the provider container, including the slow logout case.
  Future<void> verifyDisposal(WidgetTester tester) async {
    await pumpUntilLocalCommit(tester, () => _disposals > 0);
    expect(_disposedEarly, isFalse);
    expect(_disposals, 1);
    expect(_disposalError, isNull);
  }

  @override
  Future<void> initialize() =>
      providers.read(appSettingsProvider.notifier).setCheckForUpdates(false);
}

class _ProbeRemote extends RemoteAssetService {
  final resourceEvents = <String>[];
  @override
  Future<ConnectivityStatus> checkAccess(
    AssetSourceConfig source, {
    Completer<void>? abort,
    void Function(int)? onRevision,
  }) async {
    resourceEvents.add('access');
    return ConnectivityStatus(
      state: ConnectivityState.success,
      message: '可用',
      checkedAt: DateTime.now(),
    );
  }

  @override
  Future<String?> fetchRemoteText({
    required List<AssetSourceConfig> sources,
    required String remotePath,
  }) async {
    if (remotePath == 'assets/catalog.json') resourceEvents.add('index');
    return null;
  }
}

class _Ai extends Fake implements AiService {
  @override
  void dispose() {}
}

class _Store implements WebDavSettingsStore {
  @override
  Future<WebDavSettings?> load() async => null;
  @override
  Future<void> save(WebDavSettings settings) async {}
}

class _Tester implements WebDavConnectionTester {
  @override
  Future<WebDavConnectionTestResult> test(WebDavSettings settings) async =>
      const WebDavConnectionTestResult.success();
}

class _Gateway implements IdentityGateway, IdentityLocalSessionCleanup {
  final events = StreamController<IdentityEvent>.broadcast();
  IdentityUser? current = const IdentityUser(
    id: 'fixture-user',
    displayName: 'Fixture',
  );
  @override
  IdentityUser? get cachedUser => current;
  @override
  Stream<IdentityEvent> get changes => events.stream;
  @override
  Future<IdentityUser?> verifyCurrentUser() async => current;
  @override
  Future<IdentityUser> signIn({
    required String account,
    required String password,
    String? otp,
  }) async =>
      current = const IdentityUser(id: 'fixture-user', displayName: 'Fixture');
  @override
  Future<void> signOut() => clearLocalSession();
  @override
  Future<void> clearLocalSession() async {
    current = null;
    events.add(const IdentityEvent(type: IdentityEventType.signedOut));
  }

  @override
  void cancelRequests() {}
  @override
  Future<void> dispose() async {}
}

class _FailingAi extends _Ai {
  @override
  Stream<BoardGameAiStreamEvent> streamReply({
    required String prompt,
    required AppLanguage language,
    required GameInfo game,
    required AiAnswerMode answerMode,
    required bool useGlobalMode,
    required AiApiConfig config,
    required List<AssetSourceConfig> assetSourceConfigs,
    required RemoteAssetService remoteAssetService,
    required List<ChatMessage> conversationHistory,
    String? conversationId,
    bool useCurrentGameKnowledge = false,
    Future<void>? abortTrigger,
  }) => Stream.error(StateError('simulated AI transport failure'));
}

class _LevelSpeech extends NoopCancelSpeech {
  ValueChanged<double>? _onLevel;

  @override
  Future<bool> reinitialize({VoidCallback? onListeningStopped}) async => true;

  @override
  Future<bool> startListening({
    required AppLanguage language,
    required ValueChanged<String> onResult,
    required VoidCallback onListeningStopped,
    ValueChanged<double>? onSoundLevel,
  }) async {
    _onLevel = onSoundLevel;
    return true;
  }

  void emitLevel(double level) => _onLevel!(level);
}

SyncStatus _status({bool downloading = false, Object? error}) {
  // Simulate SDK status events without opening a remote connection.
  // ignore: invalid_use_of_internal_member
  return SyncStatus(
    connected: true,
    connecting: false,
    lastSyncedAt: DateTime.utc(2026),
    downloadProgress: null,
    downloading: downloading,
    uploading: false,
    downloadError: error,
    uploadError: null,
    priorityStatusEntries: const [],
    streamSubscriptions: null,
    lastAppliedCheckpoint: null,
  );
}
