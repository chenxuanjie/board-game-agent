import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:url_launcher/url_launcher.dart';
import 'package:web/web.dart' as web;

String sanitizeExportFileName(String raw, {String extension = 'pdf'}) {
  final String cleaned = raw
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
      .trim();
  final String base = cleaned.isEmpty ? 'document' : cleaned;
  final String suffix = '.$extension';
  return base.toLowerCase().endsWith(suffix) ? base : '$base$suffix';
}

Future<bool> savePdfDocument({
  required String title,
  required String dialogTitle,
  Uint8List? bytes,
  String? localPath,
}) async {
  if (bytes == null || bytes.isEmpty) return false;
  final web.Blob blob = web.Blob(
    <JSUint8Array>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'application/pdf'),
  );
  final String url = web.URL.createObjectURL(blob);
  final web.HTMLAnchorElement anchor =
      web.document.createElement('a') as web.HTMLAnchorElement
        ..href = url
        ..download = sanitizeExportFileName(title)
        ..style.display = 'none';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  unawaited(
    Future<void>.delayed(
      const Duration(seconds: 2),
      () => web.URL.revokeObjectURL(url),
    ),
  );
  return true;
}

Future<bool> openPdfExternally({
  required String title,
  Uint8List? bytes,
  String? localPath,
  Uri? remoteUri,
}) async {
  if (remoteUri != null) {
    return launchUrl(remoteUri, mode: LaunchMode.externalApplication);
  }
  if (bytes != null && bytes.isNotEmpty) {
    final web.Blob blob = web.Blob(
      <JSUint8Array>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'application/pdf'),
    );
    final String url = web.URL.createObjectURL(blob);
    web.window.open(url, '_blank', 'noopener,noreferrer');
    unawaited(
      Future<void>.delayed(
        const Duration(seconds: 30),
        () => web.URL.revokeObjectURL(url),
      ),
    );
    return true;
  }
  return false;
}
