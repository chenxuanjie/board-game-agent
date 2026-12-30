import 'package:app_update/android_background.dart';
import 'package:board_game_agent/features/settings/services/board_game_app_update_service.dart';
import 'dart:async';
import 'package:app_update/app_update.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:board_game_agent/features/settings/services/workspace_update_service.dart';
import 'package:board_game_agent/app/state/workspace_lifecycle.dart';
import 'support/riverpod_test_harness.dart';

const available = AppUpdateInfo(
  status: AppUpdateStatus.available,
  artifactSize: 100,
);

class _Notices extends NoBackgroundTransferNotifications {
  final events = <String>[];
  bool refuse = false;
  Completer<void>? foreground;
  @override
  Future<void> start({
    required String id,
    required String title,
    required String message,
    int total = 0,
  }) async {
    if (refuse) throw BackgroundTransferFailure('请允许通知');
    events.add('start:$id:$total');
  }

  @override
  void progress({
    required String id,
    required String message,
    required int completed,
    required int total,
  }) {
    events.add('progress:$id:$completed/$total');
  }

  @override
  Future<void> finish({
    required String id,
    required String message,
    bool failed = false,
  }) async {
    events.add('finish:$id:$failed');
  }

  @override
  Future<void> waitForForeground({Future<void>? cancellation}) async {
    if (foreground == null) return;
    await Future.any<void>([
      foreground!.future,
      if (cancellation != null)
        cancellation.then((_) => throw BackgroundTransferFailure('取消安装')),
    ]);
  }
}

class _Updater implements AppUpdateService, CancellableAppUpdateService {
  Future<void> Function()? prepare;
  bool rejectChecksum = false;
  int transfers = 0, installs = 0;
  @override
  Future<AppUpdateInfo> check() async {
    checks++;
    return candidate;
  }

  int checks = 0;
  AppUpdateInfo candidate = available;
  @override
  bool get canCancel => true;
  @override
  void cancel() {}
  @override
  void dispose() {}
  @override
  Future<void> install(
    AppUpdateInfo info, {
    void Function(AppUpdateProgress)? onProgress,
  }) async {
    transfers++;
    onProgress?.call(
      const AppUpdateProgress(receivedBytes: 30, totalBytes: 100),
    );
    onProgress?.call(
      const AppUpdateProgress(
        receivedBytes: 100,
        totalBytes: 100,
        phase: AppUpdatePhase.verifying,
      ),
    );
    if (rejectChecksum) throw AppUpdateFailure('校验失败');
    await prepare?.call();
    installs++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const latest = AppUpdateInfo(
    status: AppUpdateStatus.available,
    latestBuild: 3,
    latestVersion: '3.0',
  );
  const readyPackage = PackageState(build: 3, ready: true, version: '3.0');
  testWidgets('About restores native progress and opens the original dialog', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var ready = false;
    messenger.setMockMethodCallHandler(
      WifiUpdates.channel,
      (call) async => {'build': 3, 'ready': ready, 'percent': ready ? -1 : 45},
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(WifiUpdates.channel, null),
    );
    final origin = Uri.parse('https://nas.test');
    final service = _Updater()..candidate = latest;
    final task = AndroidApkDownload(run: downloadAndroidUpdate);
    addTearDown(task.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AppAboutPage(
          updateService: service,
          disposeUpdateService: false,
          config: const AppAboutConfig(
            appName: 'demo',
            subtitle: 'test',
            appIcon: SizedBox(),
            fallbackVersion: '1',
            fallbackBuild: '1',
          ),
          updateTile: Builder(
            builder: (context) => AndroidUpdateTile(
              origin: origin,
              chinese: true,
              download: task,
              onTap: (initial) => showDialog<void>(
                context: context,
                builder: (_) => AndroidUpdateDialog(
                  service: service,
                  download: task,
                  origin: origin,
                  chinese: true,
                  initial: initial,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('正在下载更新'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.byType(AndroidUpdateTile),
          matching: find.byType(Card),
        ),
        matching: find.byType(ListTile),
      ),
      findsNWidgets(2),
    );
    task.remember(origin, latest);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AndroidUpdateTile));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('45%')),
      findsOneWidget,
    );
    await tester.tap(find.text('后台下载'));
    await tester.pumpAndSettle();
    ready = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('新版本已准备就绪'), findsOneWidget);
    await tester.tap(find.byType(AndroidUpdateTile));
    await tester.pumpAndSettle();
    expect(find.text('立即安装'), findsOneWidget);
    expect(service.checks, 0);
    expect(service.installs, 0);
    await tester.pumpWidget(const SizedBox());
  });
  test(
    'optional startup waits for a verified package matching the offered build',
    () {
      for (final state in const [
        PackageState(),
        PackageState(build: 3, percent: 100),
        PackageState(build: 2, ready: true),
      ]) {
        expect(shouldPromptOnAndroidStartup(latest, state), isFalse);
      }
      expect(shouldPromptOnAndroidStartup(latest, readyPackage), isTrue);
      expect(
        shouldPromptOnAndroidStartup(
          const AppUpdateInfo(status: AppUpdateStatus.upToDate),
          readyPackage,
        ),
        isFalse,
      );
      expect(
        shouldPromptOnAndroidStartup(
          const AppUpdateInfo(
            status: AppUpdateStatus.available,
            required: true,
            latestBuild: 3,
          ),
          const PackageState(),
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'cold start shows Install now on the first frame without starting installation',
    (tester) async {
      final inner = _Updater()..candidate = latest;
      final task = AndroidApkDownload(run: downloadAndroidUpdate);
      addTearDown(task.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AndroidUpdateDialog(
            service: inner,
            origin: Uri.parse('https://api.test'),
            chinese: true,
            download: task,
            initial: latest,
            initialStatus: readyPackage,
          ),
        ),
      );
      expect(find.text('立即安装'), findsOneWidget);
      expect(find.text('立即更新'), findsNothing);
      expect(inner.checks, 0);
      expect(inner.transfers, 0);
      expect(inner.installs, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('startup reuses one candidate once, then rechecks', () async {
    final inner = _Updater();
    final service = WorkspaceUpdateService(
      create: (_) => inner,
      prepare: () async => () {},
    );
    addTearDown(service.dispose);
    expect(await service.checkForStartup(), same(available));
    expect(await service.check(), same(available));
    expect(inner.checks, 1);
    await service.check();
    expect(inner.checks, 2);
  });
  testWidgets(
    'background download survives dialog dismissal and returns to the same route',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const update = AppUpdateInfo(
        status: AppUpdateStatus.available,
        latestBuild: 2,
        latestVersion: '2.0',
        artifactSize: 100,
      );
      final origin = Uri.parse('https://api.test');
      final inner = _Updater()..candidate = update;
      var ready = false;
      var starts = 0;
      final finish = Completer<void>();
      final download = AndroidApkDownload(
        run: (uri, info, cancel, report) async {
          starts++;
          report(const AppUpdateProgress(receivedBytes: 40, totalBytes: 100));
          await finish.future;
          ready = true;
        },
      );
      addTearDown(download.dispose);
      messenger.setMockMethodCallHandler(
        WifiUpdates.channel,
        (call) async => {'build': 2, 'ready': ready},
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(WifiUpdates.channel, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => AndroidUpdateDialog(
                    download: download,
                    service: inner,
                    origin: origin,
                    chinese: true,
                  ),
                ),
                child: const Text('当前对话'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('当前对话');
      await tap('立即更新');
      expect(find.text('40%'), findsOneWidget);
      await tap('后台下载');
      expect(find.text('当前对话'), findsOneWidget);
      expect(download.running, isTrue);
      await tap('当前对话');
      expect(find.text('40%'), findsOneWidget);
      expect(inner.checks, 1);
      expect(starts, 1);
      finish.complete();
      await tester.pumpAndSettle();
      expect(find.text('立即安装'), findsOneWidget);
      expect(inner.installs, 0);
      await tap('稍后安装');
      await tap('当前对话');
      await tap('立即安装');
      expect(inner.installs, 1);
      expect(starts, 1);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  test(
    'cancel or failure releases the download without an installer handoff',
    () async {
      final origin = Uri.parse('https://api.test');
      var runs = 0;
      final download = AndroidApkDownload(
        run: (uri, info, cancel, report) async {
          runs++;
          if (runs == 1) await cancel;
          throw AppUpdateFailure('下载失败');
        },
      );
      addTearDown(download.dispose);
      final first = download.start(origin, available);
      await download.start(origin, available);
      expect(runs, 1);
      download.cancel();
      await first;
      expect(download.failure, isNull);
      expect(download.running, isFalse);
      await download.start(origin, available);
      expect(download.failure, '下载失败');
      expect(runs, 2);
    },
  );

  testWidgets('a required update cannot be dismissed or backgrounded', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      WifiUpdates.channel,
      (call) async => <String, Object>{},
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(WifiUpdates.channel, null),
    );
    final task = AndroidApkDownload(run: downloadAndroidUpdate);
    addTearDown(task.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AndroidUpdateDialog(
          service: _Updater(),
          origin: Uri.parse('https://api.test'),
          chinese: true,
          download: task,
          initial: const AppUpdateInfo(
            status: AppUpdateStatus.available,
            latestBuild: 3,
            latestVersion: '3.0',
            required: true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('稍后'), findsNothing);
    expect(find.text('立即更新'), findsOneWidget);
    expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  test('a missing verified package cannot reach the installer', () async {
    final inner = _Updater();
    final notices = _Notices();
    final service = AndroidBackgroundUpdateService(
      inner: inner,
      notifications: notices,
      readyOrigin: () => Uri.parse('https://api.test'),
    );
    addTearDown(service.dispose);
    await expectLater(
      service.install(available),
      throwsA(isA<AppUpdateFailure>()),
    );
    expect(notices.events, isEmpty);
    expect(inner.transfers, 0);
  });

  for (final stale in [false, true]) {
    testWidgets(
      'Android follows running download and verifies before explicit install (stale=$stale)',
      (tester) async {
        final inner = _Updater()
          ..candidate = const AppUpdateInfo(
            status: AppUpdateStatus.available,
            latestBuild: 2,
            latestVersion: '2.0',
          );
        final messenger = tester.binding.defaultBinaryMessenger;
        var ready = false;
        messenger.setMockMethodCallHandler(
          WifiUpdates.channel,
          (call) async => {'build': 2, 'ready': ready, 'percent': 42},
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(WifiUpdates.channel, null),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: AndroidUpdateDialog(
              download: AndroidApkDownload(run: downloadAndroidUpdate),
              service: inner,
              origin: Uri.parse('https://api.test'),
              chinese: true,
            ),
          ),
        );
        await tester.pump();
        expect(find.textContaining('42%'), findsOneWidget);
        expect(inner.transfers, 0);
        ready = true;
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(find.text('立即安装'), findsOneWidget);
        expect(inner.installs, 0);
        if (stale) {
          inner.candidate = const AppUpdateInfo(
            status: AppUpdateStatus.upToDate,
          );
        }
        await tester.tap(find.text('立即安装'));
        await tester.pump();
        expect(inner.checks, 2);
        expect(inner.installs, stale ? 0 : 1);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  test(
    'workspace stays locked until native handoff or Android cancellation',
    () async {
      final c = createTestProviderContainer();
      final w = c.read(workspaceLifecycleProvider.notifier);
      final notices = _Notices();
      final inner = _Updater();
      final service = WorkspaceUpdateService(
        create: (beforeInstall) {
          final android = AndroidBackgroundUpdateService(
            inner: inner,
            notifications: notices,
          );
          inner.prepare = () => android.beforeInstall(beforeInstall);
          return android;
        },
        prepare: () async {
          final release = await w.prepareForAppUpdate();
          notices.foreground = Completer<void>();
          return release;
        },
      );
      addTearDown(service.dispose);
      for (final cancel in [true, false]) {
        notices.foreground = null;
        final progress = <AppUpdateProgress>[];
        final task = service.install(available, onProgress: progress.add);
        await Future<void>.delayed(Duration.zero);
        expect(progress.last.phase, AppUpdatePhase.verifying);
        expect(w.canMutate(0), isFalse);
        await expectLater(
          service.install(available),
          throwsA(isA<AppUpdateFailure>()),
        );
        expect(w.canMutate(0), isFalse);
        if (cancel) {
          final failure = expectLater(task, throwsA(isA<AppUpdateFailure>()));
          expect(service.canCancel, isTrue);
          service.cancel();
          await failure;
          expect(inner.installs, 0);
        } else {
          notices.foreground!.complete();
          await task;
          expect(inner.installs, 1);
        }
        expect(w.canMutate(0), isTrue);
      }
    },
  );
  test(
    'APK download keeps real progress and cannot install until foreground',
    () async {
      final notices = _Notices()..foreground = Completer<void>();
      final inner = _Updater();
      final service = AndroidBackgroundUpdateService(
        inner: inner,
        notifications: notices,
      );
      inner.prepare = () => service.beforeInstall(() async {});
      final progress = <AppUpdateProgress>[];
      final work = service.install(available, onProgress: progress.add);
      await Future<void>.delayed(Duration.zero);
      expect(inner.transfers, 1);
      expect(inner.installs, 0);
      expect(notices.events, contains('progress:apk:30/100'));
      expect(progress.first.receivedBytes, 30);
      expect(notices.events.last, 'finish:apk:false');
      notices.foreground!.complete();
      await work;
      expect(inner.installs, 1);
      service.dispose();
    },
  );
  test(
    'invalid APK releases foreground work and never launches installer',
    () async {
      final notices = _Notices(), inner = _Updater()..rejectChecksum = true;
      final service = AndroidBackgroundUpdateService(
        inner: inner,
        notifications: notices,
      );
      await expectLater(
        service.install(available),
        throwsA(isA<AppUpdateFailure>()),
      );
      expect(inner.installs, 0);
      expect(notices.events.last, 'finish:apk:true');
      service.dispose();
    },
  );
  test(
    'notification refusal prevents starting an unprotected download',
    () async {
      final notices = _Notices()..refuse = true;
      final inner = _Updater();
      final service = AndroidBackgroundUpdateService(
        inner: inner,
        notifications: notices,
      );
      await expectLater(
        service.install(available),
        throwsA(isA<AppUpdateFailure>()),
      );
      expect(inner.transfers, 0);
      service.dispose();
    },
  );
  test(
    'cancel while waiting preserves package and cannot open installer later',
    () async {
      final notices = _Notices()..foreground = Completer<void>();
      final inner = _Updater();
      final service = AndroidBackgroundUpdateService(
        inner: inner,
        notifications: notices,
      );
      inner.prepare = () => service.beforeInstall(() async {});
      final work = service.install(available);
      final failure = expectLater(work, throwsA(isA<AppUpdateFailure>()));
      await Future<void>.delayed(Duration.zero);
      service.cancel();
      await failure;
      notices.foreground!.complete();
      expect(inner.installs, 0);
      service.dispose();
    },
  );
  test(
    'cancel while preparing blocks installer even if app stays foreground',
    () async {
      final notices = _Notices();
      final inner = _Updater();
      final service = AndroidBackgroundUpdateService(
        inner: inner,
        notifications: notices,
      );
      final preparation = Completer<void>();
      inner.prepare = () => service.beforeInstall(() => preparation.future);
      final work = service.install(available);
      final failed = expectLater(work, throwsA(isA<AppUpdateFailure>()));
      await Future<void>.delayed(Duration.zero);
      service.cancel();
      preparation.complete();
      await failed;
      expect(inner.installs, 0);
      service.dispose();
    },
  );
  testWidgets('Android installer waiter follows actual lifecycle', (
    tester,
  ) async {
    final notices = AndroidBackgroundTransferNotifications();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    var installed = false;
    final waiting = notices.waitForForeground().then((_) => installed = true);
    await tester.pump();
    expect(installed, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await waiting;
    expect(installed, isTrue);
  });
  test(
    'native start failure is surfaced and attempts to release any late start',
    () async {
      const channel = MethodChannel('test/download_progress');
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'start') {
              throw PlatformException(code: 'permission_denied');
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final notices = AndroidBackgroundTransferNotifications(channel: channel);
      await expectLater(
        notices.start(id: 'apk', title: '更新', message: '下载'),
        throwsA(isA<BackgroundTransferFailure>()),
      );
      expect(calls, ['start', 'finish']);
    },
  );
}
