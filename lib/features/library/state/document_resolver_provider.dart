import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/app_copy.dart';
import '../../../core/localization/app_language.dart';
import '../../../core/models/connectivity_status.dart';
import '../../games/models/game_info.dart';
import '../../games/state/catalog_provider.dart';
import '../../settings/state/app_settings_provider.dart';
import '../models/cached_asset.dart';
import '../models/desktop_library_resource.dart';
import '../models/game_resource.dart';
import '../models/resolved_document.dart';
import 'library_resources_provider.dart';
import 'library_source_provider.dart';
import 'service_connectivity_provider.dart';

final documentResolverProvider = Provider(
  (ref) => DocumentResolver(ref, ref.watch(librarySourceProvider)),
);

final class DocumentResolver {
  DocumentResolver(this.ref, this.source);
  final Ref ref;
  final LibrarySource source;
  AppCopy get copy => ref.read(appCopyProvider);
  AppLanguage get language => ref.read(appLanguageProvider);
  LibraryResources get _resources =>
      ref.read(libraryResourcesProvider.notifier);
  bool _current(int revision) => ref.mounted && _resources.current(revision);
  void _report(ConnectivityStatus status) {
    if (ref.mounted) {
      ref.read(serviceConnectivityProvider.notifier).report(status);
    }
  }

  bool get libraryAccessAllowed => source.remote.accessAllowed;
  Uri? documentUri(String path) => source.remote.resourceUri(path);

  bool _requireLibraryAccess() {
    if (libraryAccessAllowed) return true;
    _report(
      ConnectivityStatus(
        state: ConnectivityState.failure,
        message: copy.localized(
          '公开资料暂不可用，请检查服务地址',
          'Public library unavailable. Check the service URL.',
        ),
        checkedAt: DateTime.now(),
      ),
    );

    return false;
  }

  Future<String?> cacheDocument(String remotePath) async {
    if (!_requireLibraryAccess()) return null;
    final revision = _resources.libraryContentRevision;
    if (remotePath.trim().isEmpty || isOtherStoragePath(remotePath)) {
      return null;
    }

    CachedAsset? cached;
    try {
      cached = await source.remote.ensureCached(
        sources: source.sources,
        remotePath: remotePath,
      );
    } catch (_) {
      cached = null;
    }
    if (!_current(revision)) return null;
    if (cached == null) {
      _report(
        ConnectivityStatus(
          state: ConnectivityState.failure,
          message: '文档暂时不可用',
          checkedAt: DateTime.now(),
        ),
      );

      return null;
    }
    _resources.rememberPath(remotePath, cached.localPath);
    _report(
      ConnectivityStatus(
        state: ConnectivityState.success,
        message: '文档已缓存',
        checkedAt: DateTime.now(),
      ),
    );

    return cached.localPath;
  }

  Future<List<int>?> loadDocumentBytes(String remotePath) async {
    if (!_requireLibraryAccess()) return null;
    final revision = _resources.libraryContentRevision;
    if (remotePath.trim().isEmpty || isOtherStoragePath(remotePath)) {
      return null;
    }
    try {
      final bytes = await source.remote.loadBytes(
        sources: source.sources,
        remotePath: remotePath,
      );
      if (!_current(revision)) return null;
      if (bytes == null || bytes.isEmpty) {
        _report(
          ConnectivityStatus(
            state: ConnectivityState.failure,
            message: '文档暂时不可用',
            checkedAt: DateTime.now(),
          ),
        );

        return null;
      }
      _report(
        ConnectivityStatus(
          state: ConnectivityState.success,
          message: '文档已加载',
          checkedAt: DateTime.now(),
        ),
      );

      return bytes;
    } catch (_) {
      if (!_current(revision)) return null;
      _report(
        ConnectivityStatus(
          state: ConnectivityState.failure,
          message: '文档暂时不可用',
          checkedAt: DateTime.now(),
        ),
      );

      return null;
    }
  }

  Future<String?> loadMarkdownDocument(String remotePath) async {
    return loadLibraryResourceText(remotePath);
  }

  Future<String?> loadLibraryResourceText(String remotePath) async {
    if (!_requireLibraryAccess()) return null;
    final revision = _resources.libraryContentRevision;
    final text = await source.remote.loadText(
      sources: source.sources,
      remotePath: remotePath,
    );
    return _current(revision) ? text : null;
  }

  Future<ResolvedDocument?> resolveRulebookDocument(GameInfo game) {
    return _resolveDocument(
      game: game,
      baseName: 'rulebook',
      fallbackLabel: copy.rulesBook,
    );
  }

  Future<ResolvedDocument?> resolveFaqDocument(GameInfo game) {
    return _resolveDocument(
      game: game,
      baseName: 'faq',
      fallbackLabel: copy.faq,
    );
  }

  Future<ResolvedDocument?> _resolveDocument({
    required GameInfo game,
    required String baseName,
    required String fallbackLabel,
  }) async {
    if (!_requireLibraryAccess()) return null;
    final revision = _resources.libraryContentRevision;
    for (final path in _documentCandidates(game: game, baseName: baseName)) {
      try {
        final cached = await source.remote.ensureCached(
          sources: source.sources,
          remotePath: path,
        );
        if (!_current(revision)) return null;
        if (cached == null) continue;
        _resources.rememberPath(path, cached.localPath);
        return ResolvedDocument(
          remotePath: path,
          renderType: _documentRenderTypeForPath(path),
          label: fallbackLabel,
        );
      } catch (_) {
        if (!_current(revision)) return null;
        /* Another published format/language may be available. */
      }
    }
    _report(
      ConnectivityStatus(
        state: ConnectivityState.failure,
        message: '文档暂时不可用',
        checkedAt: DateTime.now(),
      ),
    );

    return null;
  }

  DocumentRenderType _documentRenderTypeForPath(String path) {
    final String normalized = path.toLowerCase();
    if (normalized.endsWith('.pdf')) return DocumentRenderType.pdf;
    if (normalized.endsWith('.html') || normalized.endsWith('.htm')) {
      return DocumentRenderType.html;
    }
    if (normalized.endsWith('.txt')) return DocumentRenderType.text;
    if (RegExp(r'\.(png|jpe?g|webp|gif|bmp)$').hasMatch(normalized)) {
      return DocumentRenderType.image;
    }
    return DocumentRenderType.markdown;
  }

  List<String> _documentCandidates({
    required GameInfo game,
    required String baseName,
  }) {
    final Set<String> documentTypes = baseName == 'rulebook'
        ? <String>{'rulebook', 'how_to_play'}
        : <String>{'faq'};
    final List<GameResource> resources = game.resources
        .where(
          (resource) =>
              resource.expansionId == null &&
              documentTypes.contains(resource.documentType) &&
              resource.isAvailable &&
              resource.enabled &&
              !resource.isInOthersDirectory &&
              resource.isRenderableDocument &&
              resource.path.trim().isNotEmpty,
        )
        .toList();
    resources.sort((a, b) {
      if (baseName == 'rulebook') {
        final int documentFormat = _documentFormatRank(
          a,
        ).compareTo(_documentFormatRank(b));
        if (documentFormat != 0) return documentFormat;
      }
      final int language = _documentLanguageRank(
        a.language,
      ).compareTo(_documentLanguageRank(b.language));
      if (language != 0) return language;
      final int priority = a.priority.compareTo(b.priority);
      if (priority != 0) return priority;
      return a.id.compareTo(b.id);
    });

    final List<String> candidates = resources
        .map((resource) => resource.assetPathFor(game.slug))
        .toList();
    final String fallback = baseName == 'rulebook'
        ? game.rulebookAssetPath
        : game.faqAssetPath;
    if (fallback.trim().isNotEmpty &&
        !isOtherStoragePath(fallback) &&
        !candidates.contains(fallback)) {
      candidates.add(fallback);
    }
    return candidates;
  }

  int _documentFormatRank(GameResource resource) {
    if (resource.format == 'pdf' && resource.sourceClass == 'official') {
      return 0;
    }
    if (resource.format == 'pdf') {
      return 1;
    }
    return 2;
  }

  int _documentLanguageRank(String resourceLanguage) {
    final String normalized = resourceLanguage.toLowerCase();
    if (language == AppLanguage.zhHans) {
      if (normalized == 'cn' || normalized == 'zh' || normalized == 'zhhans') {
        return 0;
      }
      if (normalized == 'multi') return 1;
      if (normalized == 'en') return 2;
      return 3;
    }
    if (normalized == 'en') return 0;
    if (normalized == 'multi') return 1;
    if (normalized == 'cn' || normalized == 'zh' || normalized == 'zhhans') {
      return 2;
    }
    return 3;
  }

  Future<ResolvedDocument?> resolveLibraryResource(
    DesktopLibraryResource resource,
  ) async {
    if (!resource.canOpen) {
      return null;
    }
    if (!resource.isRemote) {
      final GameInfo? game = ref
          .read(catalogSnapshotProvider)
          .where((GameInfo item) => item.slug == resource.gameSlug)
          .cast<GameInfo?>()
          .firstWhere((GameInfo? item) => item != null, orElse: () => null);
      if (game != null &&
          resource.type == DesktopLibraryResourceType.rulebook) {
        return resolveRulebookDocument(game);
      }
      if (game != null && resource.type == DesktopLibraryResourceType.faq) {
        return resolveFaqDocument(game);
      }
      return ResolvedDocument(
        remotePath: resource.remotePath,
        renderType: _documentRenderTypeForFormat(resource.format),
        label: resource.title,
      );
    }

    final String? localPath = await cacheDocument(resource.remotePath);
    if (localPath == null) {
      return null;
    }
    return ResolvedDocument(
      remotePath: resource.remotePath,
      renderType: _documentRenderTypeForFormat(resource.format),
      label: resource.title,
    );
  }

  DocumentRenderType _documentRenderTypeForFormat(
    DesktopLibraryResourceFormat format,
  ) {
    switch (format) {
      case DesktopLibraryResourceFormat.pdf:
        return DocumentRenderType.pdf;
      case DesktopLibraryResourceFormat.html:
        return DocumentRenderType.html;
      case DesktopLibraryResourceFormat.text:
        return DocumentRenderType.text;
      case DesktopLibraryResourceFormat.image:
        return DocumentRenderType.image;
      case DesktopLibraryResourceFormat.markdown:
        return DocumentRenderType.markdown;
      case DesktopLibraryResourceFormat.other:
        return DocumentRenderType.text;
    }
  }
}
