import 'structured_faq.dart';

enum DocumentRenderType { pdf, markdown, faqJson, html, text, image }

typedef DocumentReadingPosition = ({int? page, double? offset});

class ResolvedDocument {
  const ResolvedDocument({
    required this.remotePath,
    required this.renderType,
    required this.label,
    this.verifiedBytes,
    this.verifiedFaq,
    this.sha256,
  });

  final String remotePath;
  final DocumentRenderType renderType;
  final String label;
  final List<int>? verifiedBytes;
  final StructuredFaqDocument? verifiedFaq;
  final String? sha256;
}
