enum DocumentRenderType { pdf, markdown, faqJson, html, text, image }

class ResolvedDocument {
  const ResolvedDocument({
    required this.remotePath,
    required this.renderType,
    required this.label,
    this.verifiedBytes,
    this.sha256,
  });

  final String remotePath;
  final DocumentRenderType renderType;
  final String label;
  final List<int>? verifiedBytes;
  final String? sha256;
}
