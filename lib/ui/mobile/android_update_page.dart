import 'dart:async';
import 'package:app_update/app_update.dart';
import 'package:flutter/material.dart';
import '../../core/platform/update_notifications.dart';

import '../../features/settings/services/board_game_app_update_service.dart';
import '../../core/platform/background_transfer_notifications.dart';

/// Owned by the app, so closing the dialog never disposes a running transfer.
class AndroidApkDownload extends ChangeNotifier {
  AndroidApkDownload({this.run = downloadAndroidUpdate});
  final Future<void> Function(
    Uri,
    AppUpdateInfo,
    Future<void>,
    void Function(AppUpdateProgress),
  )
  run;
  Completer<void>? _cancel;
  Uri? origin;
  AppUpdateInfo? info;
  AppUpdateProgress? progress;
  String? failure;
  bool _disposed = false;
  bool get running => _cancel != null;
  bool get cancelling => _cancel?.isCompleted == true;
  void cancel() {
    if (running && !cancelling) {
      _cancel!.complete();
      notifyListeners();
    }
  }

  Future<void> start(Uri source, AppUpdateInfo candidate) async {
    if (running || _disposed) return;
    final cancel = _cancel = Completer<void>();
    origin = source;
    info = candidate;
    failure = null;
    progress = null;
    notifyListeners();
    try {
      await run(source, candidate, cancel.future, (value) {
        if (!_disposed && _cancel == cancel) {
          progress = value;
          notifyListeners();
        }
      });
    } catch (e) {
      if (!cancel.isCompleted) {
        failure = switch (e) {
          BackgroundTransferFailure() => e.message.toString(),
          AppUpdateFailure() => e.message.toString(),
          _ => '',
        };
      }
    } finally {
      progress = null;
      _cancel = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (running && !cancelling) _cancel!.complete();
    super.dispose();
  }
}

// Automatic downloading is a separate preference from prompting at startup.
bool shouldPromptOnAndroidStartup(AppUpdateInfo info, PackageState status) =>
    info.isAvailable &&
    (info.required || (status.ready && status.build == info.latestBuild));

class AndroidUpdateDialog extends StatefulWidget {
  const AndroidUpdateDialog({
    super.key,
    required this.service,
    required this.origin,
    required this.chinese,
    required this.download,
    this.initial,
    this.initialStatus,
    this.embedded = false,
    this.checkOnOpen = true,
  });
  final AppUpdateService service;
  final Uri origin;
  final bool chinese;
  final AndroidApkDownload download;
  final AppUpdateInfo? initial;
  final PackageState? initialStatus;
  final bool embedded;
  final bool checkOnOpen;
  @override
  State<AndroidUpdateDialog> createState() => _AndroidUpdateDialogState();
}

class _AndroidUpdateDialogState extends State<AndroidUpdateDialog> {
  AppUpdateInfo? info;
  PackageState status = const PackageState();
  Timer? timer;
  bool busy = false, checking = false;
  String? failure;
  AndroidApkDownload get task => widget.download;
  bool get manual => task.running && task.origin == widget.origin;
  String t(String zh, String en) => widget.chinese ? zh : en;
  @override
  void initState() {
    super.initState();
    task.addListener(changed);
    info = manual ? task.info : widget.initial;
    if (info == null) {
      if (widget.checkOnOpen || !widget.embedded) {
        unawaited(check());
      }
    } else if (!manual) {
      final cached = widget.initialStatus;
      if (cached != null && cached.build == info!.latestBuild) {
        status = cached;
      }
      if (!status.ready) unawaited(poll());
    }
  }

  void changed() {
    if (task.origin != widget.origin) return;
    setState(() {
      info = task.info;
      failure = task.failure == ''
          ? t('下载失败，请重试', 'Download failed')
          : task.failure;
    });
    if (!manual) unawaited(poll());
  }

  Future<void> check() async {
    if (checking || busy || manual) return;
    setState(() {
      checking = true;
      failure = null;
    });
    try {
      final next = await widget.service.check();
      if (!mounted) return;
      info = next;
      await poll();
    } catch (_) {
      failure = t('检查失败，请重试', 'Check failed');
    } finally {
      if (mounted) {
        setState(() {
          checking = false;
        });
      }
    }
  }

  int generation = 0;
  Future<void> poll() async {
    timer?.cancel();
    if (!mounted || busy || manual) return;
    final ticket = ++generation;
    final current = await WifiUpdates.status(widget.origin);
    if (!mounted || manual || busy || ticket != generation) return;
    setState(
      () => status = current.build == info?.latestBuild
          ? current
          : const PackageState(),
    );
    if (info?.isAvailable == true && !status.ready) {
      timer = Timer(Duration(seconds: status.percent < 0 ? 3 : 1), poll);
    }
  }

  Future<void> proceed() async {
    final update = info;
    if (busy || checking || manual || update == null) return;
    timer?.cancel();
    generation++;
    if (!status.ready) {
      final current = await WifiUpdates.status(widget.origin);
      if (!mounted || busy || manual) return;
      if (current.build == update.latestBuild &&
          (current.ready || current.percent >= 0)) {
        await poll();
        return;
      }
      await task.start(widget.origin, update);
      return;
    }
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      final fresh = await widget.service.check();
      if (!mounted) return;
      info = fresh;
      if (!fresh.isAvailable || fresh.latestBuild != update.latestBuild) {
        status = const PackageState();
        return;
      }
      await widget.service.install(fresh);
      if (mounted && !fresh.required && !widget.embedded) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      failure = e is AppUpdateFailure
          ? e.message.toString()
          : t('安装失败，请重试', 'Installation failed');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
        unawaited(poll());
      }
    }
  }

  @override
  void dispose() {
    task.removeListener(changed);
    timer?.cancel();
    widget.service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final update = info;
    final available = update?.isAvailable == true;
    final required = update?.required == true;
    final downloading =
        manual || (available && status.percent >= 0 && !status.ready);
    final progress = manual ? task.progress : null;
    final fraction = manual ? progress?.fraction : status.percent / 100;
    final verifying =
        progress?.phase == AppUpdatePhase.verifying ||
        (!manual && status.percent == 100);
    final ready = available && status.ready && !manual;
    final size = update?.artifactSize;
    final title = checking
        ? t('正在检查更新', 'Checking for updates')
        : busy
        ? t('正在准备安装', 'Preparing installation')
        : downloading
        ? (verifying
              ? t('正在校验安装包', 'Verifying download')
              : t('正在下载更新', 'Downloading update'))
        : ready && available
        ? t('新版本已准备就绪', 'Update ready')
        : available
        ? t('发现新版本', 'New version available')
        : t('应用更新', 'App update');
    if (widget.embedded) {
      final idle =
          info == null && !checking && !busy && !downloading && failure == null;
      return PopScope(
        canPop: !busy && !required,
        child: SafeArea(
          top: false,
          child: idle
              ? ListTile(
                  leading: const Icon(Icons.system_update_rounded),
                  title: Text(t('检查更新', 'Check for updates')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: check,
                )
              : Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    border: Border(
                      top: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.system_update_rounded,
                            size: 20,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              title,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          if (!checking && !downloading && !busy)
                            TextButton(
                              onPressed: check,
                              child: Text(t('重新检查', 'Check again')),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (checking || busy)
                        const LinearProgressIndicator()
                      else if (available) ...[
                        Text(
                          [
                            'v${update!.latestVersion ?? ''}',
                            if (size != null && size > 0)
                              '${(size / 1048576).toStringAsFixed(1)} MB',
                          ].join(' · '),
                        ),
                        if (downloading) ...[
                          const SizedBox(height: 12),
                          LinearProgressIndicator(
                            value: verifying ? null : fraction,
                          ),
                          if (!verifying && fraction != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text('${(fraction * 100).floor()}%'),
                            ),
                        ] else if (update.releaseNotes.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          for (final note in update.releaseNotes)
                            Text('· $note'),
                        ],
                      ] else if (failure == null)
                        Text(update?.message ?? t('当前已是最新版本', 'Up to date')),
                      if (failure != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            failure!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      if (!busy &&
                          ((downloading && !checking && !verifying) ||
                              (!checking && !downloading && available))) ...[
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (downloading && !checking && !verifying)
                              TextButton(
                                onPressed: task.cancelling
                                    ? null
                                    : () async {
                                        if (manual) {
                                          task.cancel();
                                        } else {
                                          await WifiUpdates.cancel(
                                            widget.origin,
                                            status.build,
                                          );
                                          if (mounted) await poll();
                                        }
                                      },
                                child: Text(t('取消下载', 'Cancel download')),
                              ),
                            if (!checking && !downloading && available)
                              FilledButton(
                                onPressed: proceed,
                                child: Text(
                                  ready
                                      ? t('立即安装', 'Install now')
                                      : t('立即更新', 'Update now'),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      );
    }
    return PopScope(
      canPop: !busy && !required,
      child: AlertDialog(
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (checking || busy)
                const LinearProgressIndicator()
              else if (available) ...[
                Text(
                  [
                    'v${update!.latestVersion ?? ''}',
                    if (size != null && size > 0)
                      '${(size / 1048576).toStringAsFixed(1)} MB',
                  ].join(' · '),
                ),
                if (downloading) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: verifying ? null : fraction),
                  if (!verifying && fraction != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('${(fraction * 100).floor()}%'),
                    ),
                ] else if (update.releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final note in update.releaseNotes) Text('· $note'),
                ],
              ] else if (failure == null)
                Text(update?.message ?? t('当前已是最新版本', 'Up to date')),
              if (failure != null)
                Text(
                  failure!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: busy
            ? null
            : [
                if (downloading && !checking && !verifying)
                  TextButton(
                    onPressed: task.cancelling
                        ? null
                        : () async {
                            if (manual) {
                              task.cancel();
                            } else {
                              await WifiUpdates.cancel(
                                widget.origin,
                                status.build,
                              );
                              if (mounted) await poll();
                            }
                          },
                    child: Text(t('取消下载', 'Cancel download')),
                  ),
                if (!required)
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      downloading
                          ? t('后台下载', 'Background')
                          : ready
                          ? t('稍后安装', 'Later')
                          : available
                          ? t('稍后', 'Later')
                          : t('关闭', 'Close'),
                    ),
                  ),
                if (!checking && !downloading && available)
                  FilledButton(
                    onPressed: proceed,
                    child: Text(
                      ready
                          ? t('立即安装', 'Install now')
                          : t('立即更新', 'Update now'),
                    ),
                  ),
                if (!checking &&
                    !downloading &&
                    (!available &&
                            (failure != null ||
                                update?.status == AppUpdateStatus.failed) ||
                        available && failure != null && !ready))
                  TextButton(onPressed: check, child: Text(t('重新检查', 'Retry'))),
              ],
      ),
    );
  }
}
