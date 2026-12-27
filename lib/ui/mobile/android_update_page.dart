import 'dart:async';
import 'package:app_update/app_update.dart';
import 'package:flutter/material.dart';
import '../../core/platform/update_notifications.dart';

/// The background job never owns a workspace lock. Only an explicit action
/// enters the standard foreground verification and installation flow.
class AndroidUpdatePage extends StatefulWidget {
  const AndroidUpdatePage({
    super.key,
    required this.service,
    required this.origin,
    required this.chinese,
  });
  final AppUpdateService service;
  final Uri origin;
  final bool chinese;
  @override
  State<AndroidUpdatePage> createState() => _AndroidUpdatePageState();
}

class _AndroidUpdatePageState extends State<AndroidUpdatePage> {
  AppUpdateInfo? info;
  PackageState status = const PackageState();
  Timer? timer;
  AppUpdateProgress? progress;
  bool busy = false, checking = false, launched = false, polling = false;
  String? failure;
  String t(String zh, String en) => widget.chinese ? zh : en;
  @override
  void initState() {
    super.initState();
    unawaited(check());
  }

  Future<void> check() async {
    if (checking || busy) return;
    setState(() {
      checking = true;
      failure = null;
      info = null;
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

  Future<void> poll() async {
    if (!mounted || polling || busy) return;
    polling = true;
    final current = await WifiUpdates.status(widget.origin);
    polling = false;
    if (!mounted || busy) return;
    setState(
      () => status = current.build == info?.latestBuild
          ? current
          : const PackageState(),
    );
    timer?.cancel();
    if (info?.isAvailable == true && !status.ready && !launched) {
      timer = Timer(Duration(seconds: status.percent < 0 ? 3 : 1), poll);
    }
  }

  Future<void> install() async {
    if (busy || checking || info == null) return;
    timer?.cancel();
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      // Re-read the authoritative candidate before accepting a cached APK.
      final fresh = await widget.service.check();
      if (!mounted) return;
      if (!fresh.isAvailable || fresh.latestBuild != info!.latestBuild) {
        info = fresh;
        status = const PackageState();
        return;
      }
      info = fresh;
      await widget.service.install(
        fresh,
        onProgress: (p) {
          if (mounted) setState(() => progress = p);
        },
      );
      launched = true;
    } catch (e) {
      failure = e is AppUpdateFailure
          ? e.message.toString()
          : t('更新未完成', 'Update interrupted');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
        unawaited(poll());
      }
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    widget.service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final update = info;
    final downloading = status.percent >= 0 && !busy && !status.ready;
    final service = widget.service;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text(t('应用更新', 'App update'))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (checking)
                  const LinearProgressIndicator()
                else if (launched)
                  Text(t('请在系统中完成安装', 'Complete installation in Android'))
                else if (update == null || !update.isAvailable) ...[
                  Text(
                    failure ?? update?.message ?? t('当前已是最新版本', 'Up to date'),
                  ),
                  TextButton(
                    onPressed: check,
                    child: Text(t('重新检查', 'Check again')),
                  ),
                ] else ...[
                  Text(
                    'v${update.latestVersion}',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  for (final note in update.releaseNotes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(note),
                    ),
                  if (status.ready && !busy)
                    Text(t('安装包已就绪', 'Ready to install')),
                  if (downloading || busy) ...[
                    LinearProgressIndicator(
                      value: busy ? progress?.fraction : status.percent / 100,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      busy
                          ? t('正在准备更新', 'Preparing update')
                          : t(
                              'Wi-Fi 下载中 · ${status.percent}%',
                              'Wi-Fi download · ${status.percent}%',
                            ),
                    ),
                  ],
                  if (failure != null)
                    Text(
                      failure!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  const SizedBox(height: 20),
                  if (!busy && !downloading)
                    FilledButton(
                      onPressed: install,
                      child: Text(
                        status.ready
                            ? t('立即安装', 'Install now')
                            : t('下载并安装', 'Download and install'),
                      ),
                    ),
                  if (busy &&
                      service is CancellableAppUpdateService &&
                      (service as CancellableAppUpdateService).canCancel)
                    TextButton(
                      onPressed:
                          (service as CancellableAppUpdateService).cancel,
                      child: Text(t('取消', 'Cancel')),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
