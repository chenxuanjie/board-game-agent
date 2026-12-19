// Isolated P0 probe. No imports from production UI.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final doc =
      jsonDecode(
            File(
              'docs/board-game-collection/p0/fixture.json',
            ).readAsStringSync(),
          )
          as Map;
  final item = doc['items'][0] as Map;
  final pic = item['images'][0] as Map;
  final bytes = File('.local/faq-p0/defuse.png').readAsBytesSync();
  test('PNG identity and size', () async {
    expect(sha256.convert(bytes).toString(), pic['file_sha256']);
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    expect(
      [frame.image.width, frame.image.height],
      [pic['width'], pic['height']],
    );
    frame.image.dispose();
    codec.dispose();
  });
  for (final width in [320.0, 900.0]) {
    for (final theme in Brightness.values) {
      testWidgets('P0 $width $theme', (t) async {
        await t.binding.setSurfaceSize(Size(width, 1200));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final body = item['body_markdown'] as String;
        final repeat = body.split('\n').last;
        final requests = <String>[];
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: theme),
            home: Scaffold(
              body: Builder(
                builder: (context) => SingleChildScrollView(
                  child: MarkdownBody(
                    data:
                        '$body\n\n第二处\n\n$repeat\n\n[禁用链接](https://example.com)\n\n![拒绝](https://example.com/a)',
                    imageBuilder: (uri, title, alt) {
                      if (uri.toString() != 'faq-image:${pic['id']}') {
                        return const Text('阻止外图');
                      }
                      requests.add(uri.path);
                      return GestureDetector(
                        key: ValueKey('p${requests.length}'),
                        onTap: () => showGeneralDialog<void>(
                          context: context,
                          pageBuilder: (ctx, _, _) => Material(
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: InteractiveViewer(
                                    child: Image.memory(
                                      bytes,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                                CloseButton(
                                  onPressed: () => Navigator.pop(ctx),
                                ),
                              ],
                            ),
                          ),
                        ),
                        child: SizedBox(
                          width: 200,
                          child: AspectRatio(
                            aspectRatio: pic['width'] / pic['height'],
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              semanticLabel: alt,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(requests, [pic['id'], pic['id']]);
        expect(find.byType(Image), findsNWidgets(2));
        expect(find.text('阻止外图'), findsOneWidget);
        final one = find.byKey(const ValueKey('p1'));
        final two = find.byKey(const ValueKey('p2'));
        expect(t.getTopLeft(one).dy, lessThan(t.getTopLeft(two).dy));
        expect(t.getSize(one).aspectRatio, closeTo(349 / 409, 0.001));
        expect(
          t.widget<MarkdownBody>(find.byType(MarkdownBody)).onTapLink,
          isNull,
        );
        await t.tap(one);
        await t.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsOneWidget);
        await t.tap(find.byType(CloseButton));
        await t.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsNothing);
        expect(t.takeException(), isNull);
      });
    }
  }
}
