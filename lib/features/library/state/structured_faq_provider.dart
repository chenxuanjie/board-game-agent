import 'dart:async';
import 'package:crypto/crypto.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/structured_faq.dart';
import 'document_resolver_provider.dart';
import 'library_resources_provider.dart';

typedef StructuredFaqCacheKey = ({String remotePath, String? sha256});

enum StructuredFaqLoadError { unavailable, empty, invalidFormat }

class StructuredFaqLoadException implements Exception {
  const StructuredFaqLoadException(this.kind);

  final StructuredFaqLoadError kind;
}

final structuredFaqRepositoryProvider = Provider<StructuredFaqRepository>((
  Ref ref,
) {
  final int revision = ref.watch(
    libraryResourcesProvider.select((state) => state.revision),
  );
  final DocumentResolver resolver = ref.watch(documentResolverProvider);
  final StructuredFaqRepository repository = StructuredFaqRepository(
    resolver: resolver,
    contentRevision: revision,
  );
  ref.onDispose(repository.dispose);
  return repository;
});

/// Deduplicated in-memory cache of parsed [StructuredFaqDocument] instances for
/// the active catalog revision. Historical AI citations bypass this cache and
/// decode immutable [verifiedBytes] directly.
final class StructuredFaqRepository {
  StructuredFaqRepository({
    required DocumentResolver resolver,
    required int contentRevision,
  }) : _resolver = resolver,
       _contentRevision = contentRevision;

  final DocumentResolver _resolver;
  final int _contentRevision;
  final Map<StructuredFaqCacheKey, StructuredFaqDocument> _parsed =
      <StructuredFaqCacheKey, StructuredFaqDocument>{};
  final Map<StructuredFaqCacheKey, Future<StructuredFaqDocument>> _inFlight =
      <StructuredFaqCacheKey, Future<StructuredFaqDocument>>{};
  bool _disposed = false;

  int get contentRevision => _contentRevision;

  StructuredFaqDocument? peek(StructuredFaqCacheKey key) => _parsed[key];

  void invalidate(StructuredFaqCacheKey key) {
    _parsed.remove(key);
    _inFlight.remove(key);
  }

  void dispose() {
    _disposed = true;
    _parsed.clear();
    _inFlight.clear();
  }

  /// Loads and validates a catalog FAQ JSON document.
  ///
  /// Concurrent calls with the same [(remotePath, sha256)] share one network /
  /// disk fetch. When cached bytes fail validation, the cache entry is evicted
  /// so retries can re-fetch cleanly.
  Future<StructuredFaqDocument> load(
    StructuredFaqCacheKey key, {
    bool forceReload = false,
  }) {
    if (forceReload) {
      _parsed.remove(key);
      _inFlight.remove(key);
    } else {
      final StructuredFaqDocument? cached = _parsed[key];
      if (cached != null) {
        return Future<StructuredFaqDocument>.value(cached);
      }
      final Future<StructuredFaqDocument>? running = _inFlight[key];
      if (running != null) return running;
    }

    late final Future<StructuredFaqDocument> future;
    future = _fetchAndParse(key, () => identical(_inFlight[key], future));
    _inFlight[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
  }

  Future<StructuredFaqDocument> _fetchAndParse(
    StructuredFaqCacheKey key,
    bool Function() isCurrent,
  ) async {
    final List<int>? bytes = await _resolver.loadDocumentBytes(key.remotePath);
    if (_disposed || !isCurrent()) {
      throw const StructuredFaqLoadException(
        StructuredFaqLoadError.unavailable,
      );
    }
    if (bytes == null) {
      throw const StructuredFaqLoadException(
        StructuredFaqLoadError.unavailable,
      );
    }
    if (bytes.isEmpty) {
      throw const StructuredFaqLoadException(StructuredFaqLoadError.empty);
    }
    final StructuredFaqDocument? parsed =
        key.sha256 != null && sha256.convert(bytes).toString() != key.sha256
        ? null
        : StructuredFaqDocument.tryParseBytes(bytes);
    if (parsed == null ||
        (key.remotePath.startsWith('assets/games/') &&
            !key.remotePath.startsWith('assets/games/${parsed.gameSlug}/'))) {
      _parsed.remove(key);
      await _resolver.evictCorruptCachedDocument(key.remotePath);
      throw const StructuredFaqLoadException(
        StructuredFaqLoadError.invalidFormat,
      );
    }
    if (!_disposed) {
      _parsed[key] = parsed;
    }
    return parsed;
  }
}

/// Async preview/document provider keyed by [(remotePath, sha256)] so desktop
/// detail preview cards and the FAQ reader screen share one parsed result.
final structuredFaqProvider = FutureProvider.autoDispose
    .family<StructuredFaqDocument, StructuredFaqCacheKey>((
      Ref ref,
      StructuredFaqCacheKey key,
    ) {
      final StructuredFaqRepository repository = ref.watch(
        structuredFaqRepositoryProvider,
      );
      return repository.load(key);
    });
