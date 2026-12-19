import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/library/models/structured_faq.dart';
import '../../../features/library/state/document_resolver_provider.dart';

typedef FaqPictureLoader =
    Future<List<int>> Function(FaqPicture, int, Completer<void>);

final faqPictureLoaderProvider = Provider<FaqPictureLoader>((ref) {
  final remote = ref.watch(documentResolverProvider).source.remote;
  return (picture, revision, abort) => remote.publishedBytes(
    picture.resourceId,
    revision,
    picture.digest,
    abort: abort,
  );
});

class FaqMarkdownBody extends StatelessWidget {
  const FaqMarkdownBody({
    super.key,
    required this.markdown,
    required this.images,
    required this.revision,
    required this.bodyColor,
    required this.codeBackground,
    required this.zh,
  });
  final String markdown;
  final List<FaqPicture> images;
  final int? revision;
  final Color bodyColor, codeBackground;
  final bool zh;
  @override
  Widget build(BuildContext context) {
    return MarkdownBody(
      data: markdown,
      shrinkWrap: true,
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: TextStyle(color: bodyColor, fontSize: 16, height: 1.65),
        code: TextStyle(color: bodyColor, backgroundColor: codeBackground),
      ),
      imageBuilder: (uri, title, alt) {
        final picture = images
            .where((x) => uri.toString() == 'faq-image:${x.id}' && alt == x.alt)
            .firstOrNull;
        if (picture == null) return const SizedBox.shrink();
        return _InlinePicture(
          key: ValueKey((picture.resourceId, picture.digest, revision)),
          picture: picture,
          revision: revision,
          zh: zh,
        );
      },
    );
  }
}

class _InlinePicture extends ConsumerStatefulWidget {
  const _InlinePicture({
    super.key,
    required this.picture,
    required this.revision,
    required this.zh,
  });
  final FaqPicture picture;
  final int? revision;
  final bool zh;
  @override
  ConsumerState<_InlinePicture> createState() => _PictureState();
}

class _PictureState extends ConsumerState<_InlinePicture> {
  final _abort = Completer<void>();
  late Future<Uint8List> _result;
  @override
  void initState() {
    super.initState();
    _result = _fetch();
  }

  Future<Uint8List> _fetch() async {
    final revision = widget.revision;
    if (revision == null || revision < 1) {
      throw const FormatException('Missing publication');
    }
    final bytes = await ref.read(faqPictureLoaderProvider)(
      widget.picture,
      revision,
      _abort,
    );
    return Uint8List.fromList(bytes);
  }

  @override
  void dispose() {
    _abort.complete();
    super.dispose();
  }

  void _preview(Uint8List bytes) {
    showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                maxScale: 6,
                child: Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                  semanticLabel: widget.picture.alt,
                ),
              ),
              Align(
                alignment: Alignment.topRight,
                child: CloseButton(
                  color: Colors.white,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _failure() => Center(
    child: SingleChildScrollView(
      child: TextButton.icon(
        icon: const Icon(Icons.refresh),
        onPressed: () => setState(() {
          _result = _fetch();
        }),
        label: Text(
          widget.zh
              ? '配图加载失败，回答不完整。点击重试'
              : 'Missing image. Answer incomplete. Retry',
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final p = widget.picture;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: p.width.toDouble().clamp(180, 720),
        ),
        child: AspectRatio(
          aspectRatio: p.width / p.height,
          child: FutureBuilder<Uint8List>(
            future: _result,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final bytes = snapshot.data;
              if (bytes == null) return _failure();
              return InkWell(
                onTap: () => _preview(bytes),
                child: Image.memory(
                  bytes,
                  semanticLabel: p.alt,
                  fit: BoxFit.contain,
                  errorBuilder: (_, error, stack) => _failure(),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
