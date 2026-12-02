import 'dart:async';

import 'package:board_game_agent/app/state/app_controller.dart';
import 'package:board_game_agent/core/theme/app_theme.dart';
import 'package:board_game_agent/features/assistant/services/ai_service.dart';
import 'package:board_game_agent/features/assistant/services/speech_service.dart';
import 'package:board_game_agent/features/assistant/services/tts_service.dart';
import 'package:board_game_agent/features/games/services/game_manifest_service.dart';
import 'package:board_game_agent/features/library/models/asset_source_config.dart';
import 'package:board_game_agent/features/library/models/cached_asset.dart';
import 'package:board_game_agent/features/library/services/remote_asset_service.dart';
import 'package:board_game_agent/features/settings/services/preferences_service.dart';
import 'package:board_game_agent/ui/shared/documents/pdf_document_screen.dart';
import 'package:board_game_agent/ui/shared/documents/document_failure_view.dart';
import 'package:board_game_agent/ui/shared/documents/document_page_intent.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('first downloaded PDF keeps its reference during a rebuild', (
    tester,
  ) async {
    final cache = Completer<CachedAsset?>();
    final pathProvider = Completer<String>();
    Pdfrx.cacheDirectoryPath = null;
    final originalEngine = PdfrxEntryFunctions.instance;
    final engine = _PdfEngine();
    PdfrxEntryFunctions.instance = engine;
    addTearDown(() => PdfrxEntryFunctions.instance = originalEngine);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => pathProvider.future,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
    });
    final controller = AppController(
      preferencesService: PreferencesService(),
      aiService: _NoAi(),
      gameManifestService: GameManifestService(),
      remoteAssetService: _PendingAsset(cache),
      speechService: SpeechService(),
      ttsService: TtsService(),
    );
    addTearDown(controller.dispose);
    Widget screen(String title) => MaterialApp(
      theme: AppTheme.buildTheme(controller.palette),
      home: PdfDocumentScreen(
        controller: controller,
        remotePath: 'rules.pdf',
        title: title,
      ),
    );
    await tester.pumpWidget(screen('规则书'));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    cache.complete(
      const CachedAsset(
        remotePath: 'rules.pdf',
        localPath: 'cached-rules.pdf',
        exists: true,
        fromRemote: true,
      ),
    );
    await tester.pump();
    await tester.pump();
    final before = tester.widget<PdfViewer>(find.byType(PdfViewer));
    expect(before.params.loadingBannerBuilder, isNotNull);
    await tester.pumpWidget(screen('规则书标题'));
    final after = tester.widget<PdfViewer>(find.byType(PdfViewer));
    expect(identical(before.documentRef, after.documentRef), isTrue);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    pathProvider.complete('test-cache-directory');
    for (var attempt = 0; attempt < 15 && engine.openCalls == 0; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(engine.openCalls, 1);
    await tester.pump();
    expect(find.byType(DocumentFailureView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV PDF keeps its viewer and supports remote paging and zoom', (
    tester,
  ) async {
    final originalEngine = PdfrxEntryFunctions.instance;
    final originalCache = Pdfrx.cacheDirectoryPath;
    final engine = _PdfEngine(document: _ViewerDocument());
    PdfrxEntryFunctions.instance = engine;
    Pdfrx.cacheDirectoryPath = 'test-cache-directory';
    addTearDown(() {
      PdfrxEntryFunctions.instance = originalEngine;
      Pdfrx.cacheDirectoryPath = originalCache;
    });
    final controller = AppController(
      preferencesService: PreferencesService(),
      aiService: _NoAi(),
      gameManifestService: GameManifestService(),
      remoteAssetService: _PendingAsset(
        Completer<CachedAsset?>()..complete(
          const CachedAsset(
            remotePath: 'remote-rules.pdf',
            localPath: 'cached-remote-rules.pdf',
            exists: true,
            fromRemote: true,
          ),
        ),
      ),
      speechService: SpeechService(),
      ttsService: TtsService(),
    );
    addTearDown(controller.dispose);
    final reportedPages = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(controller.palette),
        home: PdfDocumentScreen(
          controller: controller,
          remotePath: 'remote-rules.pdf',
          title: '规则书',
          remoteControl: true,
          initialPosition: (page: 2, offset: null),
          onPositionChanged: (position) => reportedPages.add(position.page),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final finder = find.byType(PdfViewer);
    final viewer = tester.state(finder);
    final pdf = tester.widget<PdfViewer>(finder).controller!;
    expect(engine.openCalls, 1);
    expect(pdf.pageNumber, 2);
    expect(reportedPages.first, 2);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    final toolbar = tester.element(find.text('下一页'));
    Actions.maybeInvoke(toolbar, const DocumentPageIntent(-1));
    await tester.pumpAndSettle();
    expect(pdf.pageNumber, 1);
    expect(reportedPages.last, 1);
    await press(LogicalKeyboardKey.select);
    expect(pdf.pageNumber, 2);
    Actions.maybeInvoke(toolbar, const DocumentPageIntent(-1));
    await tester.pumpAndSettle();
    Actions.maybeInvoke(toolbar, const DocumentPageIntent(1));
    await tester.pumpAndSettle();
    expect(pdf.pageNumber, 2);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    final beforeZoom = pdf.currentZoom;
    await press(LogicalKeyboardKey.select);
    expect(pdf.currentZoom, greaterThan(beforeZoom));

    await press(LogicalKeyboardKey.arrowDown);
    expect(find.textContaining('确认键回到工具栏'), findsOneWidget);
    final beforeScroll = pdf.visibleRect.top;
    await press(LogicalKeyboardKey.arrowDown);
    expect(pdf.visibleRect.top, greaterThan(beforeScroll));
    await press(LogicalKeyboardKey.select);
    expect(find.textContaining('确认键回到工具栏'), findsNothing);
    expect(tester.state(finder), same(viewer));

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

class _NoAi extends Fake implements AiService {}

class _PendingAsset extends RemoteAssetService {
  _PendingAsset(this.cache);
  final Completer<CachedAsset?> cache;
  @override
  Future<CachedAsset?> ensureCached({
    required List<AssetSourceConfig> sources,
    required String remotePath,
    bool forceRefresh = false,
    bool allowCachedFallback = true,
  }) => cache.future;
}

class _PdfEngine extends Fake implements PdfrxEntryFunctions {
  _PdfEngine({this.document});

  final PdfDocument? document;
  int openCalls = 0;
  @override
  Future<void> init() async {}
  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async {
    openCalls++;
    return document ?? (throw StateError('Simulated PDF renderer failure'));
  }
}

class _ViewerDocument extends Fake implements PdfDocument {
  @override
  String get sourceName => 'cached-remote-rules.pdf';

  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();

  @override
  final List<PdfPage> pages = [_ViewerPage(1), _ViewerPage(2), _ViewerPage(3)];

  @override
  PdfPermissions? get permissions => null;

  @override
  Future<void> loadPagesProgressively<T>({
    PdfPageLoadingCallback<T>? onPageLoadProgress,
    T? data,
    Duration loadUnitDuration = const Duration(milliseconds: 250),
  }) async {}

  @override
  Future<void> dispose() async {}
}

class _ViewerPage extends Fake implements PdfPage {
  _ViewerPage(this.pageNumber);

  @override
  final int pageNumber;

  @override
  double get width => 480;

  @override
  double get height => 670;

  @override
  bool get isLoaded => true;

  @override
  Future<PdfPageRawText?> loadText() async => null;

  @override
  Future<List<PdfLink>> loadLinks({
    bool compact = false,
    bool enableAutoLinkDetection = true,
  }) async => [];

  @override
  PdfPageRenderCancellationToken createCancellationToken() =>
      _ViewerCancellation();
}

class _ViewerCancellation implements PdfPageRenderCancellationToken {
  @override
  bool isCanceled = false;

  @override
  void cancel() => isCanceled = true;
}
