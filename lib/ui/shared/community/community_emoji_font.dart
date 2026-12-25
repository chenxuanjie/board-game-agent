import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Font family name registered dynamically on Web from `/fonts/BoardEmoji.ttf`.
/// Not listed in `pubspec.yaml` `fonts:` so native APK/EXE bundles stay at 0 extra bytes.
const String kCommunityEmojiFontFamily = 'BoardEmoji';

/// Unified emoji fallback stack: Web uses the same-origin COLRv1 subset font first;
/// Android/Windows/macOS/iOS fall straight through to their native OS color emoji font.
const List<String> kCommunityEmojiFontFallback = <String>[
  kCommunityEmojiFontFamily,
  'Segoe UI Emoji',
  'Apple Color Emoji',
  'Noto Color Emoji',
];

enum CommunityEmojiFontState { idle, loading, ready, failed }

typedef EmojiFontBytesFetcher = Future<Uint8List> Function();
typedef EmojiFontBytesRegistrar = Future<void> Function(Uint8List bytes);

/// Lazy same-origin loader for the Web COLRv1 emoji subset font.
///
/// - On native platforms (`!kIsWeb`), starts immediately in [CommunityEmojiFontState.ready].
/// - On Web (`kIsWeb`), fetches `/fonts/BoardEmoji.ttf` once via [FontLoader],
///   giving widgets an exact readiness signal so skeleton placeholders never flash `☒`.
class CommunityEmojiFontLoader {
  CommunityEmojiFontLoader._();

  static final ValueNotifier<CommunityEmojiFontState> state = ValueNotifier(
    kIsWeb ? CommunityEmojiFontState.idle : CommunityEmojiFontState.ready,
  );

  static Future<bool>? _inFlight;
  static EmojiFontBytesFetcher? _testFetcher;
  static EmojiFontBytesRegistrar? _testRegistrar;
  static bool _forceWebFlowInTests = false;

  static bool get isReady => state.value == CommunityEmojiFontState.ready;

  /// Triggers (or awaits) Web emoji font loading. Idempotent and safe to call
  /// silently when entering game detail / comment screens.
  static Future<bool> ensureLoaded() {
    if (!kIsWeb && !_forceWebFlowInTests) {
      if (state.value != CommunityEmojiFontState.ready) {
        state.value = CommunityEmojiFontState.ready;
      }
      return Future<bool>.value(true);
    }
    if (state.value == CommunityEmojiFontState.ready) {
      return Future<bool>.value(true);
    }
    return _inFlight ??= _load().whenComplete(() => _inFlight = null);
  }

  static Future<bool> _load() async {
    // Defer notification to a microtask so callers in initState() never
    // trigger ValueListenableBuilder rebuilds synchronously during build().
    await Future<void>.microtask(() {});
    if (state.value == CommunityEmojiFontState.ready) return true;
    state.value = CommunityEmojiFontState.loading;
    try {
      final bytes = await (_testFetcher ?? _fetchSameOriginFont)();
      if (bytes.isEmpty) {
        state.value = CommunityEmojiFontState.failed;
        return false;
      }
      await (_testRegistrar ?? _registerFont)(bytes);
      state.value = CommunityEmojiFontState.ready;
      return true;
    } catch (_) {
      state.value = CommunityEmojiFontState.failed;
      return false;
    }
  }

  static Future<Uint8List> _fetchSameOriginFont() async {
    final uri = Uri.base.resolve('fonts/BoardEmoji.ttf');
    final response = await http.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw StateError('Emoji font HTTP ${response.statusCode}');
    }
    return response.bodyBytes;
  }

  static Future<void> _registerFont(Uint8List bytes) async {
    final loader = FontLoader(kCommunityEmojiFontFamily);
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  @visibleForTesting
  static void debugConfigureForTesting({
    CommunityEmojiFontState initialState = CommunityEmojiFontState.idle,
    EmojiFontBytesFetcher? fetcher,
    EmojiFontBytesRegistrar? registrar,
    bool simulateWeb = true,
  }) {
    _inFlight = null;
    _forceWebFlowInTests = simulateWeb;
    _testFetcher = fetcher;
    _testRegistrar = registrar;
    state.value = initialState;
  }

  @visibleForTesting
  static void debugResetForTesting() {
    _inFlight = null;
    _forceWebFlowInTests = false;
    _testFetcher = null;
    _testRegistrar = null;
    state.value = kIsWeb
        ? CommunityEmojiFontState.idle
        : CommunityEmojiFontState.ready;
  }
}
