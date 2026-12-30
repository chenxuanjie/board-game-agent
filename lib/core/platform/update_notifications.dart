import 'dart:convert';

enum NotificationTarget { catalog, update, library, interaction }

class UpdateTap {
  const UpdateTap(this.target, this.origin, this.revision, {this.editionId})
    : interaction = null;
  const UpdateTap.interaction(this.interaction)
    : target = NotificationTarget.interaction,
      origin = null,
      revision = null,
      editionId = null;
  final String? editionId;
  final Map<String, String>? interaction;
  final NotificationTarget target;
  final String? origin;
  final int? revision;
  static UpdateTap? parse(String payload) {
    if (payload.length > 2048) return null;
    try {
      final data = jsonDecode(payload) as Map;
      final target = NotificationTarget.values.byName(data['target'] as String);
      // Account-specific targets are accepted only via the scoped inbox.
      if (target == NotificationTarget.interaction) return null;
      final origin = data['origin'] as String?;
      final revision = data['revision'] as int?;
      if (target == NotificationTarget.catalog &&
          (origin == null || revision == null || revision < 1)) {
        return null;
      }
      final id = data['editionId'] as String?;
      if (id != null &&
          (target != NotificationTarget.catalog ||
              id.isEmpty ||
              id.length > 256 ||
              id.contains('/'))) {
        return null;
      }
      return UpdateTap(target, origin, revision, editionId: id);
    } catch (_) {
      return null;
    }
  }
}
