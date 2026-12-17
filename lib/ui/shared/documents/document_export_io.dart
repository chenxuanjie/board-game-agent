import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

String sanitizeExportFileName(String raw, {String extension = 'pdf'}) {
  final String cleaned = raw
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
      .trim();
  final String base = cleaned.isEmpty ? 'document' : cleaned;
  final String suffix = '.$extension';
  return base.toLowerCase().endsWith(suffix) ? base : '$base$suffix';
}

Future<Uint8List?> _readBytes(Uint8List? bytes, String? localPath) async {
  if (bytes != null && bytes.isNotEmpty) return bytes;
  if (localPath == null || localPath.isEmpty) return null;
  final File file = File(localPath);
  if (!await file.exists()) return null;
  return file.readAsBytes();
}

/// Saves a PDF to a user-selected location. Returns `true` when saved,
/// `false` when cancelled, or throws when unavailable.
Future<bool> savePdfDocument({
  required String title,
  required String dialogTitle,
  Uint8List? bytes,
  String? localPath,
}) async {
  final Uint8List? data = await _readBytes(bytes, localPath);
  if (data == null || data.isEmpty) {
    throw StateError('Document bytes unavailable');
  }
  final String fileName = sanitizeExportFileName(title);
  final bool mobile = Platform.isAndroid || Platform.isIOS;
  final String? chosen = await FilePicker.platform.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: const <String>['pdf'],
    bytes: mobile ? data : null,
  );
  if (chosen == null || chosen.trim().isEmpty) return false;
  if (!mobile) {
    final File destination = File(chosen);
    await destination.parent.create(recursive: true);
    await destination.writeAsBytes(data, flush: true);
  }
  return true;
}

/// Opens a PDF using the platform default external handler.
Future<bool> openPdfExternally({
  required String title,
  Uint8List? bytes,
  String? localPath,
  Uri? remoteUri,
}) async {
  if (localPath != null && localPath.isNotEmpty) {
    final File file = File(localPath);
    if (await file.exists()) {
      return launchUrl(
        Uri.file(file.absolute.path),
        mode: LaunchMode.externalApplication,
      );
    }
  }
  if (bytes != null && bytes.isNotEmpty) {
    final Directory dir = await getTemporaryDirectory();
    final String fileName = sanitizeExportFileName(title);
    final File temp = File('${dir.path}${Platform.pathSeparator}$fileName');
    await temp.writeAsBytes(bytes, flush: true);
    return launchUrl(
      Uri.file(temp.absolute.path),
      mode: LaunchMode.externalApplication,
    );
  }
  if (remoteUri != null) {
    return launchUrl(remoteUri, mode: LaunchMode.externalApplication);
  }
  return false;
}
