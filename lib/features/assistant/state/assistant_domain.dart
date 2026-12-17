import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/localization/app_language.dart';
import '../../activities/state/activities_provider.dart';
import '../../games/models/game_info.dart';
import '../../games/state/catalog_provider.dart';
import '../../library/state/service_connectivity_provider.dart';
import '../../settings/services/preferences_service.dart';
import '../../settings/state/app_settings_provider.dart';
import '../services/ai_service.dart';
import '../services/realtime_voice_service.dart';
import '../services/speech_service.dart';
import '../services/tts_service.dart';

import 'ai_config_provider.dart';

final assistantServicesProvider = Provider<AssistantServices>(
  (ref) => throw StateError('Assistant services missing'),
);

/// Device services survive personal scope replacement. Callbacks always
/// target the current speech controller, even after a new login.
final class AssistantServices {
  AssistantServices(
    this.ai,
    this.speech,
    this.tts,
    this.realtime,
    this.abortStartup,
  );
  final AiService ai;
  final SpeechService speech;
  final TtsService tts;
  final RealtimeVoiceService realtime;
  final Future<void> Function() abortStartup;
  int generation = 0;
  bool closing = false;
  bool speechInitialized = false;
  bool speechAvailable = false;
  VoidCallback? listeningStopped;
  ValueChanged<String>? listeningError;
  void onListeningStopped() => listeningStopped?.call();
  void onListeningError(String message) => listeningError?.call(message);
}

abstract class AssistantDomain implements ScopedWorkParticipant {
  AssistantDomain(this.ref, this.scope, this.services);
  final Ref ref;
  final ActiveAccountScope scope;
  final AssistantServices services;
  int get identityEpoch => services.generation;
  bool get closed => !ref.mounted || services.closing;
  bool get switching =>
      !ref.mounted || ref.read(workspaceIdentityUnavailableProvider);
  bool get reloading =>
      ref.mounted && ref.read(workspaceLifecycleProvider).isReloading;
  bool get preparingUpdate =>
      ref.mounted && ref.read(workspaceLifecycleProvider).isPreparingUpdate;
  bool get mutationsBlocked =>
      closed || switching || reloading || preparingUpdate;
  PreferencesService get scopePreferences => scope.preferences;
  String? get identityUserId => scopePreferences.identityUserId;
  void publish() {
    if (!closed) ref.notifyListeners();
  }

  Future<bool> awaitMutation() async =>
      !closed &&
      await workspace.awaitMutationsAllowed(scope.epoch) &&
      !closed &&
      workspace.canMutate(scope.epoch);
  WorkspaceLifecycleCoordinator get workspace =>
      ref.read(workspaceLifecycleProvider.notifier);
  AppSettings get settings => ref.read(appSettingsProvider.notifier);
  Activities get activityLog => ref.read(activitiesProvider.notifier);
  AiConfig get ai => ref.read(aiConfigProvider.notifier);
  Catalog get catalog => ref.read(catalogProvider.notifier);
  ServiceConnectivity get connectivity =>
      ref.read(serviceConnectivityProvider.notifier);
  String get selectedGameId => ref.read(selectedGameIdProvider);
  set selectedGameId(String id) =>
      ref.read(selectedGameIdProvider.notifier).select(id);
  AppLanguage get language => settings.language;
  AppCopy get copy => settings.copy;
  List<GameInfo> get games =>
      !ref.mounted ? const [] : ref.read(catalogSnapshotProvider);
  bool get hasGames => games.isNotEmpty;
  GameInfo get selectedGame => ref.read(selectedGameProvider);
}
