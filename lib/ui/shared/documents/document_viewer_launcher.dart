import 'package:flutter/material.dart';

import '../../../features/library/models/resolved_document.dart';
import 'document_highlight_target.dart';
import 'library_resource_document_screen.dart';

export 'document_highlight_target.dart';
import 'markdown_document_screen.dart';
import 'pdf_document_screen.dart';
import 'structured_faq_screen.dart';

/// How a full-screen document viewer closed when launched from an inline preview.
enum DocumentViewerExit { back, collapse }

/// Opens a resolved resource with the viewer for its actual format.
abstract final class DocumentViewerLauncher {
  static Future<DocumentViewerExit> open(
    BuildContext context, {
    required ResolvedDocument document,
    required String title,
    int page = 1,
    DocumentHighlightTarget? target,
    bool canCollapse = false,
  }) async {
    final DocumentViewerExit? result = await Navigator.of(context)
        .push<DocumentViewerExit>(
          MaterialPageRoute<DocumentViewerExit>(
            builder: (BuildContext routeContext) {
              final VoidCallback? onCollapse = canCollapse
                  ? () => Navigator.of(
                      routeContext,
                    ).pop(DocumentViewerExit.collapse)
                  : null;
              return switch (document.renderType) {
                DocumentRenderType.pdf => PdfDocumentScreen(
                  remotePath: document.remotePath,
                  verifiedBytes: document.verifiedBytes,
                  title: title,
                  initialPage: (target?.page ?? page).clamp(1, 0x7fffffff),
                  target: target,
                  onCollapse: onCollapse,
                ),
                DocumentRenderType.markdown => MarkdownDocumentScreen(
                  remotePath: document.remotePath,
                  verifiedBytes: document.verifiedBytes,
                  title: title,
                  target: target,
                  onCollapse: onCollapse,
                ),
                DocumentRenderType.faqJson => StructuredFaqScreen(
                  remotePath: document.remotePath,
                  verifiedFaq: document.verifiedFaq,
                  verifiedBytes: document.verifiedBytes,
                  sha256: document.sha256,
                  title: title,
                  target: target,
                  onCollapse: onCollapse,
                ),
                _ => LibraryResourceDocumentScreen(
                  document: document,
                  title: title,
                ),
              };
            },
          ),
        );
    return result ?? DocumentViewerExit.back;
  }
}
