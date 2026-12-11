import '../../../features/library/models/desktop_library_resource.dart';

DesktopLibraryResource? findAssistantReferenceResource(
  Iterable<DesktopLibraryResource> resources, {
  String? path,
  String? sourceId,
}) {
  String normalize(String? value) => (value ?? '')
      .trim()
      .replaceAll('\\', '/')
      .replaceFirst(RegExp(r'^/+'), '');
  final normalizedPath = normalize(path);
  final normalizedId = normalize(sourceId);
  return resources.where((resource) {
    if (!resource.enabled || !resource.canOpen) return false;
    final remote = normalize(resource.remotePath);
    return (normalizedPath.isNotEmpty && remote == normalizedPath) ||
        (normalizedId.isNotEmpty &&
            (remote == normalizedId || resource.id == sourceId));
  }).firstOrNull;
}
