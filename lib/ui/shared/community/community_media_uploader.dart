import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/app_palette.dart';
import '../../../features/community/models/game_comment.dart';
import '../../../features/community/services/community_media_service.dart';

enum MediaUploadStatus { uploading, uploaded, failed }

final class PickedCommunityImage {
  const PickedCommunityImage({
    required this.name,
    required this.bytes,
    this.contentType = 'application/octet-stream',
  });

  final String name;
  final Uint8List bytes;
  final String contentType;
}

typedef CommunityImagePicker =
    Future<List<PickedCommunityImage>> Function(int remaining);

final class CommunityUploadItem {
  CommunityUploadItem({
    required this.localId,
    required this.status,
    this.bytes,
    this.contentType = 'application/octet-stream',
    this.media,
    this.error,
  });

  final String localId;
  final Uint8List? bytes;
  final String contentType;
  MediaUploadStatus status;
  CommentMedia? media;
  String? error;
  Completer<void>? _abort;
  Future<Uint8List>? _preview;
}

/// Picks up to [remaining] images using `image_picker` on mobile and `file_picker` on desktop/web.
Future<List<PickedCommunityImage>> defaultPickCommunityImages(
  int remaining,
) async {
  if (remaining <= 0) return const [];
  final isMobile =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  if (isMobile) {
    final picker = ImagePicker();
    final List<XFile> picked;
    if (remaining == 1) {
      final one = await picker.pickImage(source: ImageSource.gallery);
      picked = one == null ? const [] : [one];
    } else {
      picked = await picker.pickMultiImage(limit: remaining);
    }
    final results = <PickedCommunityImage>[];
    for (final file in picked.take(remaining)) {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) continue;
      results.add(
        PickedCommunityImage(
          name: file.name,
          bytes: bytes,
          contentType: file.mimeType ?? 'application/octet-stream',
        ),
      );
    }
    return results;
  }

  final picked = await FilePicker.platform.pickFiles(
    type: FileType.image,
    allowMultiple: remaining > 1,
    withData: true,
  );
  if (picked == null || picked.files.isEmpty) return const [];
  final results = <PickedCommunityImage>[];
  for (final file in picked.files.take(remaining)) {
    var bytes = file.bytes;
    if (bytes == null && file.path != null && file.path!.isNotEmpty) {
      bytes = await XFile(file.path!).readAsBytes();
    }
    if (bytes == null || bytes.isEmpty) continue;
    results.add(PickedCommunityImage(name: file.name, bytes: bytes));
  }
  return results;
}

/// Manages a 0–9 photo upload queue with immediate server upload, per-item retry, and cancellation.
final class CommunityMediaUploadController extends ChangeNotifier {
  CommunityMediaUploadController({
    required this.mediaService,
    this.imagePicker,
    this.maxPhotos = CommunityMediaService.maxPhotosPerMessage,
  });

  final CommunityMediaService mediaService;
  final CommunityImagePicker? imagePicker;
  final int maxPhotos;

  final List<CommunityUploadItem> _items = <CommunityUploadItem>[];
  bool _disposed = false;

  List<CommunityUploadItem> get items => List.unmodifiable(_items);
  int get count => _items.length;
  int get remaining => (maxPhotos - _items.length).clamp(0, maxPhotos);
  bool get canAddMore => remaining > 0;
  bool get isEmpty => _items.isEmpty;
  bool get hasUploading =>
      _items.any((item) => item.status == MediaUploadStatus.uploading);
  bool get hasFailed =>
      _items.any((item) => item.status == MediaUploadStatus.failed);

  List<CommentMedia> get uploadedMedia => [
    for (final item in _items)
      if (item.status == MediaUploadStatus.uploaded && item.media != null)
        item.media!,
  ];

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Restores already-uploaded media IDs from a local draft.
  void restore(List<CommentMedia> media) {
    _cancelAll();
    _items
      ..clear()
      ..addAll(
        media
            .take(maxPhotos)
            .map(
              (m) => CommunityUploadItem(
                localId: m.id,
                status: MediaUploadStatus.uploaded,
                media: m,
              ),
            ),
      );
    _notify();
  }

  void clear() {
    _cancelAll();
    if (_items.isEmpty) return;
    _items.clear();
    _notify();
  }

  Future<void> pickAndUpload() async {
    if (!canAddMore || _disposed) return;
    final picker = imagePicker ?? defaultPickCommunityImages;
    final picked = await picker(remaining);
    if (_disposed || picked.isEmpty) return;
    addPickedImages(picked);
  }

  void addPickedImages(Iterable<PickedCommunityImage> picked) {
    if (_disposed) return;
    var added = false;
    for (final file in picked) {
      if (!canAddMore) break;
      final item = CommunityUploadItem(
        localId: const Uuid().v4(),
        bytes: file.bytes,
        contentType: file.contentType,
        status: MediaUploadStatus.uploading,
      );
      _items.add(item);
      added = true;
      unawaited(_uploadItem(item));
    }
    if (added) _notify();
  }

  Future<void> retry(String localId) async {
    final item = _items.where((e) => e.localId == localId).firstOrNull;
    if (item == null || item.bytes == null || _disposed) return;
    item.status = MediaUploadStatus.uploading;
    item.error = null;
    _notify();
    await _uploadItem(item);
  }

  void remove(String localId) {
    final index = _items.indexWhere((e) => e.localId == localId);
    if (index < 0) return;
    final item = _items.removeAt(index);
    final abort = item._abort;
    if (abort != null && !abort.isCompleted) abort.complete();
    _notify();
  }

  Future<void> _uploadItem(CommunityUploadItem item) async {
    final bytes = item.bytes;
    if (bytes == null) return;
    final abort = Completer<void>();
    item._abort = abort;
    try {
      final uploaded = await mediaService.uploadBytes(
        bytes,
        contentType: item.contentType,
        abort: abort.future,
      );
      if (_disposed || !_items.contains(item)) return;
      item.media = uploaded;
      item.status = MediaUploadStatus.uploaded;
      item.error = null;
    } on AppClientFailure catch (failure) {
      if (_disposed || !_items.contains(item)) return;
      item.status = MediaUploadStatus.failed;
      item.error = failure.message;
    } catch (_) {
      if (_disposed || !_items.contains(item)) return;
      item.status = MediaUploadStatus.failed;
      item.error = '上传失败';
    } finally {
      item._abort = null;
      _notify();
    }
  }

  void _cancelAll() {
    for (final item in _items) {
      final abort = item._abort;
      if (abort != null && !abort.isCompleted) abort.complete();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelAll();
    super.dispose();
  }
}

/// Visual preview strip / 3-column grid for [CommunityMediaUploadController].
class CommunityMediaUploadStrip extends StatelessWidget {
  const CommunityMediaUploadStrip({
    super.key,
    required this.controller,
    this.enabled = true,
    this.gridMode = false,
    this.showAddTile = false,
    this.tileSize = 72,
  });

  final CommunityMediaUploadController controller;
  final bool enabled;
  final bool gridMode;
  final bool showAddTile;
  final double tileSize;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final items = controller.items;
        if (items.isEmpty && !showAddTile) return const SizedBox.shrink();
        if (gridMode) {
          final total =
              items.length + (showAddTile && controller.canAddMore ? 1 : 0);
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: total,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1,
            ),
            itemBuilder: (context, index) {
              if (index == items.length) {
                return _addTile(context);
              }
              return _itemTile(context, items[index]);
            },
          );
        }
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in items)
              SizedBox(
                width: tileSize,
                height: tileSize,
                child: _itemTile(context, item),
              ),
            if (showAddTile && controller.canAddMore)
              SizedBox(
                width: tileSize,
                height: tileSize,
                child: _addTile(context),
              ),
          ],
        );
      },
    );
  }

  Widget _addTile(BuildContext context) {
    final palette = AppPalette.of(context);
    return InkWell(
      key: const ValueKey('community-media-add-tile'),
      onTap: enabled ? () => unawaited(controller.pickAndUpload()) : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: palette.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.outline.withValues(alpha: 0.72)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.add_rounded, size: 22, color: palette.textSecondary),
                const SizedBox(height: 2),
                Text(
                  '配图 ${controller.count}/${controller.maxPhotos}',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _itemTile(BuildContext context, CommunityUploadItem item) {
    final palette = AppPalette.of(context);
    Widget preview;
    if (item.bytes != null) {
      preview = Image.memory(
        item.bytes!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            Icon(Icons.image_outlined, color: palette.textSecondary, size: 20),
      );
    } else if (item.media != null) {
      // Unpublished media is private. Do not put authenticated draft URLs
      // into the global network image cache.
      preview = FutureBuilder<Uint8List>(
        future: item._preview ??= controller.mediaService.draftThumbnail(
          item.media!.id,
        ),
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (data == null) {
            return Icon(
              snapshot.hasError
                  ? Icons.broken_image_outlined
                  : Icons.image_outlined,
              color: palette.textSecondary,
              size: 20,
            );
          }
          return Image.memory(
            data,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Icon(
              Icons.broken_image_outlined,
              color: palette.textSecondary,
              size: 20,
            ),
          );
        },
      );
    } else {
      preview = Center(
        child: Icon(Icons.image_outlined, color: palette.textSecondary),
      );
    }

    return Stack(
      key: ValueKey('community-upload-tile-${item.localId}'),
      fit: StackFit.expand,
      children: [
        Container(
          decoration: BoxDecoration(
            color: palette.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: item.status == MediaUploadStatus.failed
                  ? palette.error
                  : palette.outline.withValues(alpha: 0.45),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: preview,
        ),
        if (item.status == MediaUploadStatus.uploading)
          Container(
            decoration: BoxDecoration(
              color: Colors.black45,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        if (item.status == MediaUploadStatus.failed)
          Material(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              key: ValueKey('community-upload-retry-${item.localId}'),
              borderRadius: BorderRadius.circular(10),
              onTap: enabled
                  ? () => unawaited(controller.retry(item.localId))
                  : null,
              child: Tooltip(
                message: item.error ?? '上传失败，点击重试',
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                    SizedBox(height: 2),
                    Text(
                      '重试',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (enabled)
          Positioned(
            top: 2,
            right: 2,
            child: Tooltip(
              message: '移除图片',
              child: Material(
                color: Colors.black.withValues(alpha: 0.68),
                shape: const CircleBorder(),
                child: InkWell(
                  key: ValueKey('community-upload-remove-${item.localId}'),
                  customBorder: const CircleBorder(),
                  onTap: () => controller.remove(item.localId),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
