import 'dart:async';

import '../identity/services/tv_pairing_client.dart';
import 'tv_lan_protocol.dart';

class TvLanReceiver {
  static Future<TvLanReceiver> start({
    required String deviceId,
    required String name,
    required Future<void> Function(TvRemoteCommand) dispatch,
  }) => Future.error(UnsupportedError('Native TV receiver required'));

  String get deviceId => throw UnsupportedError('Native only');
  TvLanPeer? get peer => null;
  Future<void> refreshAddress() async {}
  void Function()? onPaired;
  void cancelCode() {}
  String newCode() => throw UnsupportedError('Native TV receiver required');
  Future<void> revokeAll() async {}
  void updateState(String screen, {String? gameId, int? page}) {}
  Future<void> close() async {}
}
