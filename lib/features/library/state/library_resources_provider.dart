import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:io';
import 'package:flutter/painting.dart' show PaintingBinding;
import '../../../core/localization/app_language.dart';
import '../../../core/models/app_activity.dart';
import '../../assistant/services/ai_error_presenter.dart';
import '../../games/models/game_info.dart';
import '../../games/state/catalog_provider.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/cached_asset.dart';
import '../models/desktop_library_resource.dart';
import '../models/resource_language.dart';
import '../models/game_resource.dart';
import 'library_source_provider.dart';
import 'library_updates_provider.dart';

typedef LibraryResourcesState = ({
  List<DesktopLibraryResource> items,
  LibraryLoadState phase,
  String? error,
  bool refreshing,
  int revision,
  int loaded,
  int total,
});

final libraryResourcesProvider =
    NotifierProvider<LibraryResources, LibraryResourcesState>(
      LibraryResources.new,
    );

class LibraryResources extends Notifier<LibraryResourcesState> {
  late LibrarySource _source;
  final _resolvedAssetPaths = <String, String>{};
  Future<void>? _refresh;
  bool _forceRequested = false;
  int _prefetch = 0;
  int _contentRevision = 0;
  AppLanguage get _language => ref.read(appLanguageProvider);
  List<GameInfo> get _games => ref.read(catalogSnapshotProvider);
  List<DesktopLibraryResource> get libraryResources => state.items;
  LibraryLoadState get libraryLoadState => state.phase;
  String? get libraryLoadError => state.error;
  bool get isRefreshingLibrary => state.refreshing;
  int get libraryContentRevision => state.revision;
  bool get homeAssetsLoading => state.loaded < state.total;
  int get homeAssetsLoaded => state.loaded;
  int get homeAssetsTotal => state.total;
  String? resolvedAssetPath(String path) => _resolvedAssetPaths[path];
  bool current(int revision) => ref.mounted && revision == _contentRevision;
  void rememberPath(String path, String localPath) =>
      _resolvedAssetPaths[path] = localPath;

  @override
  LibraryResourcesState build() {
    _source = ref.watch(librarySourceProvider);
    ref.onDispose(() {
      _refresh = null;
      _forceRequested = false;
      _prefetch++;
      _contentRevision++;
      _resolvedAssetPaths.clear();
    });
    ref.listen(catalogProvider.select((state) => state.publishedRevision), (
      before,
      after,
    ) {
      if (before != null && before != after) invalidateContent();
    });
    ref.listen(
      catalogProvider.select((state) => state.games),
      (_, games) => _publishIndex(games),
    );
    final catalog = ref.read(catalogProvider);
    final items = _catalogLibraryResources(catalog.games);
    return (
      items: items,
      phase: items.isNotEmpty
          ? LibraryLoadState.success
          : catalog.phase == LibraryLoadState.empty
          ? LibraryLoadState.empty
          : LibraryLoadState.idle,
      error: null,
      refreshing: false,
      revision: _contentRevision,
      loaded: 0,
      total: 0,
    );
  }

  void _publishIndex(List<GameInfo> games) {
    final items = _catalogLibraryResources(games);
    state = (
      items: items,
      phase: items.isEmpty ? LibraryLoadState.empty : LibraryLoadState.success,
      error: null,
      refreshing: state.refreshing,
      revision: _contentRevision,
      loaded: state.loaded,
      total: state.total,
    );
  }

  void invalidateContent() {
    _resolvedAssetPaths.clear();
    _contentRevision++;
    _prefetch++;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    _progress(0, 0);
  }

  void _progress(int loaded, int total) {
    state = (
      items: state.items,
      phase: state.phase,
      error: state.error,
      refreshing: state.refreshing,
      revision: _contentRevision,
      loaded: loaded,
      total: total,
    );
  }

  Future<void> prefetchHomeImages() async {
    final generation = ++_prefetch;
    final paths = <String>{
      for (final game in _games.take(6)) ...[
        game.coverAssetPath,
        game.bannerAssetPath,
      ],
    }..remove('');
    var loaded = 0;
    _progress(loaded, paths.length);
    for (final path in paths) {
      await resolveImagePath(path);
      if (!ref.mounted || generation != _prefetch) return;
      _progress(++loaded, paths.length);
    }
  }

  /// Refreshes metadata only. Offline failures leave the last usable rows visible.
  Future<void> refreshLibraryResources({bool force = false}) {
    if (!_source.remote.accessAllowed) return Future.value();
    _forceRequested |= force;
    if (_refresh != null) return _refresh!;
    final source = _source;
    final record = ref.read(libraryActivityProvider)();
    bool currentSource() => ref.mounted && identical(source, _source);
    final future = Future<void>.microtask(() async {
      if (!currentSource()) return;
      String? error;
      try {
        final catalog = ref.read(catalogProvider.notifier);
        if (catalog.gameCatalogLoadState == LibraryLoadState.idle) {
          await catalog.restore();
          if (!currentSource()) return;
        }
        if (!_forceRequested &&
            (catalog.gameCatalogLoadState == LibraryLoadState.idle ||
                catalog.gameCatalogLoadState == LibraryLoadState.loading)) {
          await catalog.reloadGames();
        }
        if (!currentSource()) return;
        if (_forceRequested) {
          final updates = ref.read(libraryUpdatesProvider.notifier);
          await updates.checkForLibraryUpdates();
          if (!currentSource()) return;
          if (updates.libraryUpdateError case final error?) {
            throw StateError(error);
          }
        }
        if (catalog.gameCatalogFailed) throw StateError('资料目录暂不可用');
      } catch (failure) {
        if (!currentSource()) return;
        error = AiErrorPresentation.from(failure, language: _language).message;

        final copy = ref.read(appCopyProvider);
        record(
          kind: AppActivityKind.libraryLoadFailed,
          title: copy.activityLibraryLoadFailedTitle,
          message: copy.activityLibraryLoadFailedMessage(error),
        );
        debugPrint('[assets] desktop library index unavailable: $failure');
      } finally {
        if (currentSource()) {
          _refresh = null;
          _forceRequested = false;
          state = (
            items: state.items,
            phase: error != null
                ? LibraryLoadState.failure
                : state.items.isEmpty
                ? LibraryLoadState.empty
                : LibraryLoadState.success,
            error: error,
            refreshing: false,
            revision: _contentRevision,
            loaded: state.loaded,
            total: state.total,
          );
        }
      }
    });
    _refresh = future;
    state = (
      items: state.items,
      phase: state.items.isEmpty ? LibraryLoadState.loading : state.phase,
      error: null,
      refreshing: true,
      revision: _contentRevision,
      loaded: state.loaded,
      total: state.total,
    );
    return future;
  }

  List<DesktopLibraryResource> _catalogLibraryResources(
    Iterable<GameInfo> editions,
  ) {
    final resources = <DesktopLibraryResource>[];
    for (final edition in editions) {
      final game = edition;
      final Set<String> suppressedLegacyFaqs =
          GameResource.suppressedLegacyFaqIds(edition.resources);
      for (final resource in edition.resources) {
        if ((!resource.path.startsWith('docs/') &&
                !resource.isRenderableDocument) ||
            resource.isInOthersDirectory ||
            !resource.enabled ||
            !resource.isAvailable ||
            (resource.documentType == 'faq' && resource.isMarkdown)) {
          continue;
        }
        if (resource.documentType == 'faq' &&
            !resource.isStructuredFaq &&
            suppressedLegacyFaqs.contains(resource.id)) {
          continue;
        }
        resources.add(
          DesktopLibraryResource(
            id: resource.id,
            gameSlug: game.slug,
            gameTitle: game.title,
            remotePath: resource.assetPathFor(game.slug),
            title: _libraryResourceTitle(
              resource.path,
              documentType: resource.documentType,
            ),
            language: _libraryResourceLanguage(
              resource.path,
              explicitCode: resource.language,
            ),
            type: _libraryResourceType(
              resource.path,
              documentType: resource.documentType,
            ),
            format: _libraryResourceFormat(resource.path),
            isRemote: true,
            status: resource.status,
            enabled: resource.enabled,
            sourceClass: resource.sourceClass,
            sha256: resource.sha256,
          ),
        );
      }
    }
    resources.sort(_compareLibraryResources);
    return List.unmodifiable(resources);
  }

  DesktopLibraryResourceType _libraryResourceType(
    String path, {
    String? documentType,
  }) {
    final String explicit = documentType?.trim().toLowerCase() ?? '';
    switch (explicit) {
      case 'rulebook':
      case 'how_to_play':
        return DesktopLibraryResourceType.rulebook;
      case 'faq':
      case 'ruling':
      case 'errata':
        return DesktopLibraryResourceType.faq;
      case 'asset_index':
      case 'rules_reference':
      case 'supplement':
      case 'variant':
      case 'campaign_guide':
      case 'scenario_book':
        return DesktopLibraryResourceType.other;
      case 'player_aid':
      case 'player-aid':
      case 'playeraid':
      case 'aid':
      case 'quick_reference':
        return DesktopLibraryResourceType.playerAid;
    }

    final String lower = path.toLowerCase();
    if (lower.contains('faq') ||
        lower.contains('answer') ||
        lower.contains('ruling') ||
        lower.contains('errata')) {
      return DesktopLibraryResourceType.faq;
    }
    if (lower.contains('player_aid') ||
        lower.contains('player-aid') ||
        lower.contains('quick_reference')) {
      return DesktopLibraryResourceType.playerAid;
    }
    if (lower.contains('reference')) {
      return DesktopLibraryResourceType.other;
    }
    if (lower.contains('rulebook') ||
        lower.contains('how_to_play') ||
        lower.contains('learn_to_play') ||
        lower.endsWith('rules_official_page.html') ||
        lower.endsWith('rules_official_page.htm')) {
      return DesktopLibraryResourceType.rulebook;
    }
    return DesktopLibraryResourceType.other;
  }

  DesktopLibraryResourceFormat _libraryResourceFormat(String path) {
    final String lower = path.toLowerCase();
    final int dot = lower.lastIndexOf('.');
    final String extension = dot < 0 ? '' : lower.substring(dot + 1);
    switch (extension) {
      case 'md':
      case 'markdown':
        return DesktopLibraryResourceFormat.markdown;
      case 'pdf':
        return DesktopLibraryResourceFormat.pdf;
      case 'json':
        return DesktopLibraryResourceFormat.json;
      case 'html':
      case 'htm':
        return DesktopLibraryResourceFormat.html;
      case 'txt':
        return DesktopLibraryResourceFormat.text;
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'webp':
        return DesktopLibraryResourceFormat.image;
      default:
        return DesktopLibraryResourceFormat.other;
    }
  }

  String _libraryResourceLanguage(String path, {String? explicitCode}) {
    return resourceLanguageLabel(
      explicitCode,
      zh: true,
      compactUnknown: true,
      path: path,
    );
  }

  String _libraryResourceTitle(String path, {String? documentType}) {
    final String normalized = path.replaceAll('\\', '/');
    final String fileName = normalized.split('/').last;
    final int dot = fileName.lastIndexOf('.');
    final String stem = dot <= 0 ? fileName : fileName.substring(0, dot);
    final DesktopLibraryResourceType type = _libraryResourceType(
      path,
      documentType: documentType,
    );
    switch (type) {
      case DesktopLibraryResourceType.rulebook:
        return '规则书';
      case DesktopLibraryResourceType.faq:
        return '常见问题';
      case DesktopLibraryResourceType.assetIndex:
        return '资料索引';
      case DesktopLibraryResourceType.reference:
        return '规则参考';
      case DesktopLibraryResourceType.playerAid:
        return '玩家辅助';
      case DesktopLibraryResourceType.supplement:
        return '补充资料';
      case DesktopLibraryResourceType.other:
        return stem.replaceAll(RegExp(r'[_-]+'), ' ').trim();
    }
  }

  int _compareLibraryResources(
    DesktopLibraryResource left,
    DesktopLibraryResource right,
  ) {
    final int game = left.gameTitle.compareTo(right.gameTitle);
    if (game != 0) return game;
    final int type = left.type.index.compareTo(right.type.index);
    if (type != 0) return type;
    return left.remotePath.compareTo(right.remotePath);
  }

  Future<String?> resolveImagePath(String remotePath) async {
    if (remotePath.trim().isEmpty || isOtherStoragePath(remotePath)) {
      return null;
    }
    try {
      return await _cacheImage(remotePath);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _cacheImage(String remotePath) async {
    final revision = _contentRevision;
    if (kIsWeb && _source.remote.usesPublishedLibrary) {
      return _source.remote.resourceUri(remotePath)?.toString();
    }
    if (_resolvedAssetPaths.containsKey(remotePath)) {
      return _resolvedAssetPaths[remotePath];
    }
    if (kIsWeb) {
      final bytes = await _source.remote.cachedBytesFor(remotePath);
      if (!current(revision) || bytes == null) return null;
      final path = Uri.dataFromBytes(bytes).toString();
      _resolvedAssetPaths[remotePath] = path;
      return path;
    }
    final CachedAsset? cached = await _source.remote.ensureCached(
      sources: _source.sources,
      remotePath: remotePath,
    );
    if (!current(revision) || cached == null) {
      return null;
    }
    _resolvedAssetPaths[remotePath] = cached.localPath;
    return cached.localPath;
  }

  Future<String?> downloadLibraryResource({
    required DesktopLibraryResource resource,
    required String directoryPath,
  }) async {
    if (kIsWeb || directoryPath.trim().isEmpty) {
      return null;
    }
    final revision = _contentRevision;
    final CachedAsset? cached = await _source.remote.ensureCached(
      sources: _source.sources,
      remotePath: resource.remotePath,
      forceRefresh: true,
      allowCachedFallback: false,
    );
    if (!current(revision) || cached == null || !cached.exists) {
      return null;
    }
    final File source = File(cached.localPath);
    if (!await source.exists() || !current(revision)) {
      return null;
    }

    final Directory directory = Directory(directoryPath.trim());
    await directory.create(recursive: true);
    if (!current(revision)) return null;
    final String fileName = _downloadFileName(resource);
    if (fileName.isEmpty) {
      return null;
    }
    // Copy into a private staging directory on the destination volume.
    // Reserve the final name exclusively even when two exports race.
    final stage = await directory.createTemp('.board-export-');
    final temp = File('${stage.path}${Platform.pathSeparator}content');
    try {
      await source.copy(temp.path);
      final extension = _fileExtension(fileName);
      final stem = fileName.substring(0, fileName.length - extension.length);
      for (var i = 1; i <= 1000; i++) {
        if (!current(revision)) return null;
        final name = i == 1 ? fileName : '$stem ($i)$extension';
        final destination = File(
          '${directory.path}${Platform.pathSeparator}$name',
        );
        try {
          await destination.create(exclusive: true);
        } on PathExistsException {
          continue;
        }
        try {
          if (!current(revision)) {
            await destination.delete();
            return null;
          }
          await temp.rename(destination.path);
          return destination.path;
        } catch (_) {
          if (await destination.exists() && await destination.length() == 0) {
            await destination.delete();
          }
          rethrow;
        }
      }
      throw const FileSystemException('No available export name');
    } finally {
      if (await temp.exists()) await temp.delete();
      await stage.delete();
    }
  }

  String _safeDownloadFileName(String fileName) {
    final String sanitized = fileName
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceFirst(RegExp(r'[ .]+$'), '')
        .trim();
    return sanitized.isEmpty ? 'library-resource' : sanitized;
  }

  /// Builds the user-facing download name from the same localized metadata
  /// shown in the desktop library card without exposing the storage path.
  ///
  /// The resource list may have been loaded before the user switched language,
  /// so the current [GameInfo] is resolved by slug at download time. This
  /// keeps the file name in sync with the language currently displayed by the
  /// app without requiring another remote index request.
  String _downloadFileName(DesktopLibraryResource resource) {
    final GameInfo? game = _games
        .where((GameInfo item) => item.slug == resource.gameSlug)
        .cast<GameInfo?>()
        .firstWhere((GameInfo? item) => item != null, orElse: () => null);
    final String gameTitle =
        (game?.title.trim().isNotEmpty == true
                ? game!.title
                : resource.gameTitle)
            .trim();
    final String resourceTitle = _localizedLibraryResourceTitle(resource);
    final String extension = _fileExtension(resource.fileName);
    final String stem = gameTitle.isEmpty
        ? resourceTitle
        : '$gameTitle · $resourceTitle';
    return _safeDownloadFileName('$stem$extension');
  }

  String _localizedLibraryResourceTitle(DesktopLibraryResource resource) {
    final bool isChinese = _language == AppLanguage.zhHans;
    switch (resource.type) {
      case DesktopLibraryResourceType.rulebook:
        return isChinese ? '规则书' : 'Rulebook';
      case DesktopLibraryResourceType.faq:
        return isChinese ? '常见问题' : 'FAQ';
      case DesktopLibraryResourceType.assetIndex:
        return isChinese ? '资料索引' : 'Asset index';
      case DesktopLibraryResourceType.reference:
        return isChinese ? '规则参考' : 'Rules reference';
      case DesktopLibraryResourceType.playerAid:
        return isChinese ? '玩家辅助' : 'Player aid';
      case DesktopLibraryResourceType.supplement:
        return isChinese ? '补充资料' : 'Supplement';
      case DesktopLibraryResourceType.other:
        final String fallback = resource.title.trim();
        return fallback.isEmpty ? (isChinese ? '资料' : 'Resource') : fallback;
    }
  }

  String _fileExtension(String fileName) {
    final String normalized = fileName.trim();
    final int dot = normalized.lastIndexOf('.');
    if (dot <= 0 || dot == normalized.length - 1) {
      return '';
    }
    return normalized.substring(dot);
  }
}
