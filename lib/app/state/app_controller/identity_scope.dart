part of '../app_controller.dart';

extension AppIdentityScopeController on AppController {
  Future<void> _abortStartup() async {
    _identityScopeEpoch++;
    ai.invalidateAiModels();
    assistantSession.sync();
    _notifyListeners();
    await _initializationFuture?.timeout(const Duration(seconds: 15));
  }

  Future<void> _activateScope(ActiveAccountScope scope) async {
    _selectedGameId = games.firstOrNull?.id ?? 'puerto-rico';
    _preferencesService = scope.preferences;
    _bindGameProviders();
    _notifyListeners();

    const hint = ScopeReloadHint(reloadConversations: true);
    final commits = await Future.wait([
      history.readForReload(scope, hint),
      voice.readForReload(scope, hint),
    ]);
    bool current() =>
        !_controllerDisposed &&
        providers.read(activeAccountScopeProvider) == scope &&
        providers.read(workspaceLifecycleProvider).isSwitching;
    if (!current()) return;
    await Future.wait([
      skins.restore(),
      activityLog.restore(),
      _restoreGameProviders(switching: true),
    ]);

    if (current()) {
      for (final commit in commits) {
        commit();
      }
    }
  }

  Future<bool> reloadServicePersonalState({
    bool reloadConversations = true,
  }) async {
    if (!personalDataIdle) return false;
    return workspace.reloadIfIdle(
      hint: ScopeReloadHint(reloadConversations: reloadConversations),
    );
  }
}
