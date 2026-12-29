import 'package:app_update/service.dart';
import 'package:flutter/foundation.dart';

/// Acquire the workspace barrier only after verification. Android may still
/// wait for the foreground and Windows may reject the installer after that.
final class WorkspaceUpdateService
    implements AppUpdateService, CancellableAppUpdateService {
  WorkspaceUpdateService({
    required AppUpdateService Function(Future<void> Function() beforeInstall)
    create,
    required Future<VoidCallback> Function() prepare,
  }) {
    _inner = create(() async {
      if (!_installing || _release != null) {
        throw AppUpdateFailure('更新状态已改变，请重试');
      }
      _release = await prepare();
    });
  }

  late final AppUpdateService _inner;
  bool _installing = false;
  VoidCallback? _release;

  @override
  Future<AppUpdateInfo> check() async {
    final cached = _startupInfo;
    _startupInfo = null;
    return cached ?? await _inner.check();
  }

  // The shared startup dialog asks for the candidate again. Reuse it once,
  // on this service only, so a forced prompt can't disappear on a second GET.
  AppUpdateInfo? _startupInfo;
  Future<AppUpdateInfo> checkForStartup() async {
    final info = await _inner.check();
    _startupInfo = info;
    return info;
  }

  @override
  Future<void> install(
    AppUpdateInfo info, {
    void Function(AppUpdateProgress)? onProgress,
  }) async {
    if (_installing) throw AppUpdateFailure('更新操作正在进行');
    _installing = true;
    try {
      await _inner.install(info, onProgress: onProgress);
    } finally {
      final release = _release;
      _release = null;
      _installing = false;
      release?.call();
    }
  }

  @override
  bool get canCancel =>
      _inner is CancellableAppUpdateService &&
      (_inner as CancellableAppUpdateService).canCancel;

  @override
  void cancel() {
    if (canCancel) (_inner as CancellableAppUpdateService).cancel();
  }

  @override
  void dispose() => _inner.dispose();
}
