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
import '../models/resource_language.dart';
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

  Future<void> evictCorruptCachedDocument(String remotePath) async {
    if (remotePath.trim().isEmpty || isOtherStoragePath(remotePath)) return;
    await source.remote.evictCachedAsset(remotePath);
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
    for (final candidate in _documentCandidates(
      game: game,
      baseName: baseName,
    )) {
      try {
        final cached = await source.remote.ensureCached(
          sources: source.sources,
          remotePath: candidate.path,
        );
        if (!_current(revision)) return null;
        if (cached == null) continue;
        _resources.rememberPath(candidate.path, cached.localPath);
        return ResolvedDocument(
          remotePath: candidate.path,
          renderType: _documentRenderTypeForPath(
            candidate.path,
            isFaq: baseName == 'faq',
          ),
          label: fallbackLabel,
          sha256: candidate.sha256,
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

  DocumentRenderType _documentRenderTypeForPath(
    String path, {
    bool isFaq = false,
  }) {
    final String normalized = path.toLowerCase();
    if (normalized.endsWith('.pdf')) return DocumentRenderType.pdf;
    if (normalized.endsWith('.json') &&
        (isFaq ||
            normalized.endsWith('/faq.json') ||
            normalized == 'faq.json')) {
      return DocumentRenderType.faqJson;
    }
    if (normalized.endsWith('.html') || normalized.endsWith('.htm')) {
      return DocumentRenderType.html;
    }
    if (normalized.endsWith('.txt')) return DocumentRenderType.text;
    if (RegExp(r'\.(png|jpe?g|webp|gif|bmp)$').hasMatch(normalized)) {
      return DocumentRenderType.image;
    }
    return DocumentRenderType.markdown;
  }

  List<({String path, String? sha256})> _documentCandidates({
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
      if (baseName == 'faq') {
        final int structured = (a.isStructuredFaq ? 0 : 1).compareTo(
          b.isStructuredFaq ? 0 : 1,
        );
        if (structured != 0) return structured;
      }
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

    final List<({String path, String? sha256})> candidates = resources
        .map(
          (resource) =>
              (path: resource.assetPathFor(game.slug), sha256: resource.sha256),
        )
        .toList();
    final String fallback = baseName == 'rulebook'
        ? game.rulebookAssetPath
        : game.faqAssetPath;
    if ((baseName != 'faq' ||
            !RegExp(
              r'\.(?:md|markdown)$',
              caseSensitive: false,
            ).hasMatch(fallback)) &&
        fallback.trim().isNotEmpty &&
        !isOtherStoragePath(fallback) &&
        !candidates.any((entry) => entry.path == fallback)) {
      candidates.add((path: fallback, sha256: null));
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

  int _documentLanguageRank(String resourceLanguage) => resourceLanguageRank(
    resourceLanguage,
    preferChinese: language == AppLanguage.zhHans,
  );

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
        renderType: _documentRenderTypeForFormat(
          resource.format,
          type: resource.type,
        ),
        label: resource.title,
        sha256: resource.sha256,
      );
    }

    final String? localPath = await cacheDocument(resource.remotePath);
    if (localPath == null) {
      return null;
    }
    return ResolvedDocument(
      remotePath: resource.remotePath,
      renderType: _documentRenderTypeForFormat(
        resource.format,
        type: resource.type,
      ),
      label: resource.title,
      sha256: resource.sha256,
    );
  }

  DocumentRenderType _documentRenderTypeForFormat(
    DesktopLibraryResourceFormat format, {
    DesktopLibraryResourceType? type,
  }) {
    switch (format) {
      case DesktopLibraryResourceFormat.pdf:
        return DocumentRenderType.pdf;
      case DesktopLibraryResourceFormat.json:
        return type == DesktopLibraryResourceType.faq
            ? DocumentRenderType.faqJson
            : DocumentRenderType.text;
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
