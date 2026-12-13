/// A piece of local knowledge supplied to the board-game AI.
class EvidenceChunk {
  const EvidenceChunk({
    required this.sourcePath,
    required this.content,
    this.title,
    this.section,
    this.lineStart,
    this.lineEnd,
    this.excerpt,
  });

  final String sourcePath;
  final String content;
  final String? title, section, excerpt;
  final int? lineStart, lineEnd;

  String get sourceName {
    final String normalized = sourcePath.replaceAll('\\', '/');
    return normalized.split('/').last;
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'sourcePath': sourcePath,
      if (title != null) 'title': title,
      if (excerpt != null) 'excerpt': excerpt,
      if (lineEnd != null) 'lineEnd': lineEnd,
      if (lineStart != null) 'lineStart': lineStart,
      if (section != null) 'section': section,
    };
  }

  factory EvidenceChunk.fromMap(Map<String, dynamic> map) {
    return EvidenceChunk(
      sourcePath: map['sourcePath'] as String? ?? map['path'] as String? ?? '',
      content: map['content'] as String? ?? '',
      title: map['title'] as String?,
      excerpt: map['excerpt'] as String?,
      lineEnd: map['lineEnd'] as int?,
      lineStart: map['lineStart'] as int?,
      section: map['section'] as String?,
    );
  }
}
