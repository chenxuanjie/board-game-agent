import 'package:flutter/material.dart';

import '../../../features/library/models/resolved_document.dart';
import 'document_highlight_target.dart';
import 'library_resource_document_screen.dart';

export 'document_highlight_target.dart';
import 'markdown_document_screen.dart';
import 'pdf_document_screen.dart';

/// Opens a resolved resource with the viewer for its actual format.
abstract final class DocumentViewerLauncher {
  static Future<void> open(
    BuildContext context, {
    required ResolvedDocument document,
    required String title,
    int page = 1,
    DocumentHighlightTarget? target,
  }) {
    final Widget screen = switch (document.renderType) {
      DocumentRenderType.pdf => PdfDocumentScreen(
        remotePath: document.remotePath,
        verifiedBytes: document.verifiedBytes,
        title: title,
        initialPage: (target?.page ?? page).clamp(1, 0x7fffffff),
      ),
      DocumentRenderType.markdown => MarkdownDocumentScreen(
        remotePath: document.remotePath,
        verifiedBytes: document.verifiedBytes,
        title: title,
        target: target,
      ),
      _ => LibraryResourceDocumentScreen(document: document, title: title),
    };
    return Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
  }
}
