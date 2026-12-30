import 'dart:io';
import 'package:app_update/android_transfer.dart' as shared;
import 'package:app_client/updates.dart';
import 'package:http/http.dart' as http;

PublicReleaseSource releaseSource(
  String appId,
  Uri origin,
  http.Client client,
) => PublicReleaseSource(appId: appId, origin: origin, client: client);
Future<void> runWifiPrefetch({Directory? directory}) =>
    shared.runWifiPrefetch(sourceFactory: releaseSource, directory: directory);
