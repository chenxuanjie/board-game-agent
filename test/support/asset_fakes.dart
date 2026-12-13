import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/models/cached_asset.dart';
import 'package:board_game_agent/features/library/models/remote_asset_file.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';

class EmptyFileCache extends RemoteAssetService {
  EmptyFileCache({super.client});

  @override
  Future<File?> cachedFileFor(String remotePath) async => null;
}

class EmptyAssetCache extends EmptyFileCache {
  EmptyAssetCache({super.client});

  @override
  Future<CachedAsset?> ensureCached({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
    bool allowCachedFallback = true,
  }) async => null;
}

/// All asset reads are empty. Unexpected HTTP requests fail locally.
class OfflineAssets extends EmptyAssetCache {
  OfflineAssets() : super(client: _NoopHttpClient());

  @override
  Future<String?> fetchRemoteText({
    required List<AssetSourceConfig> sources,
    required String remotePath,
  }) async => null;

  @override
  Future<List<RemoteAssetFile>> listFilesRecursively({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    int maxDepth = 6,
    int maxEntries = 1000,
  }) async => const <RemoteAssetFile>[];
}

class _NoopHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return Future<http.StreamedResponse>.error(
      StateError('network disabled for widget test'),
    );
  }
}
