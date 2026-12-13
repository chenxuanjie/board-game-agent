import 'package:board_game_agent/features/settings/services/preferences_service.dart';

class MemoryVotePreferences extends PreferencesService {
  String? data;
  bool failWrite = false;

  @override
  Future<String?> loadGameVoteCache() async => data;

  @override
  Future<void> saveGameVoteCache(String value) async {
    if (failWrite) throw StateError('Local storage unavailable');
    data = value;
  }
}
