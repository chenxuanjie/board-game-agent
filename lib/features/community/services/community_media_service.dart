import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_client/app_client.dart';
import 'package:app_core/http_client.dart';
import 'package:http/http.dart' as http;

import '../models/game_comment.dart';

/// Shared community image upload & URL resolution client.
/// Reused by comments and future multiplayer chat rooms.
final class CommunityMediaService {
  CommunityMediaService({
    required this.client,
    this.token,
    http.Client Function()? httpClientFactory,
    this.maxConcurrentUploads = 3,
    this.uploadTimeout = const Duration(seconds: 30),
  }) : _httpClientFactory = httpClientFactory ?? createAppHttpClient;

  static const int maxUploadBytes = 10 * 1024 * 1024;
  static const int maxPhotosPerMessage = 9;

  final AppJsonClient client;
  final Future<String> Function()? token;
  final http.Client Function() _httpClientFactory;
  final int maxConcurrentUploads;
  final Duration uploadTimeout;

  int _activeUploads = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  final Set<Completer<void>> _inFlightAborts = <Completer<void>>{};
  bool _disposed = false;

  /// Resolves a server-relative media path while preserving Web `/api/` proxy prefix.
  Uri resolveMediaUri(String pathOrUrl) {
    final parsed = Uri.tryParse(pathOrUrl);
    if (parsed != null && parsed.hasScheme) return parsed;
    final relative = pathOrUrl.startsWith('/')
        ? pathOrUrl.substring(1)
        : pathOrUrl;
    return client.baseUri.resolve(relative);
  }

  /// Resolves the upload endpoint path for `board_game_agent`.
  Uri get uploadUri {
    final appId = client.applicationId ?? 'board_game_agent';
    return client.baseUri.resolve('v1/apps/$appId/community/media');
  }

  Map<String, String> imageHeaders({String? accessToken}) => {
    if (client.applicationId != null) 'X-App-ID': client.applicationId!,
    if (accessToken != null && accessToken.isNotEmpty)
      'Authorization': 'Bearer $accessToken',
    ...client.defaultHeaders,
  };

  Future<void> _acquireSlot(Future<void>? abort) async {
    if (_disposed) {
      throw const AppClientFailure('上传服务已关闭', code: 'cancelled');
    }
    if (_activeUploads < maxConcurrentUploads) {
      _activeUploads++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.addLast(waiter);
    var aborted = false;
    unawaited(
      abort?.then((_) {
        if (!waiter.isCompleted) {
          aborted = true;
          _waiters.remove(waiter);
          waiter.completeError(
            const AppClientFailure('图片上传已取消', code: 'cancelled'),
          );
        }
      }),
    );
    await waiter.future;
    if (aborted || _disposed) {
      throw const AppClientFailure('图片上传已取消', code: 'cancelled');
    }
  }

  void _releaseSlot() {
    while (_waiters.isNotEmpty) {
      final next = _waiters.removeFirst();
      if (!next.isCompleted) {
        next.complete();
        return;
      }
    }
    if (_activeUploads > 0) _activeUploads--;
  }

  Future<Uint8List> draftThumbnail(String id) async {
    if (!RegExp(r'^m[a-f0-9]{32}$').hasMatch(id) || token == null) {
      throw StateError('无法读取草稿配图');
    }
    await _acquireSlot(null);
    final httpClient = _httpClientFactory();
    final abort = Completer<void>();
    _inFlightAborts.add(abort);
    try {
      final access = await token!().timeout(uploadTimeout);
      if (_disposed) throw StateError('上传服务已关闭');
      final request =
          http.AbortableRequest(
              'GET',
              Uri.parse('$uploadUri/$id?variant=thumb'),
              abortTrigger: abort.future,
            )
            ..followRedirects = false
            ..headers.addAll(imageHeaders(accessToken: access));
      final response = await httpClient.send(request).timeout(uploadTimeout);
      final bytes = BytesBuilder(copy: false);
      await response.stream
          .forEach((chunk) {
            if (response.statusCode != 200 ||
                bytes.length + chunk.length > maxUploadBytes) {
              throw StateError('草稿配图不可用');
            }
            bytes.add(chunk);
          })
          .timeout(uploadTimeout);
      if (bytes.isEmpty) throw StateError('草稿配图不可用');
      return bytes.takeBytes();
    } finally {
      _inFlightAborts.remove(abort);
      if (!abort.isCompleted) abort.complete();
      httpClient.close();
      _releaseSlot();
    }
  }

  Future<CommentMedia> uploadBytes(
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
    Future<void>? abort,
  }) async {
    if (bytes.isEmpty) {
      throw const AppClientFailure('请选择有效的图片文件', code: 'media_empty');
    }
    if (bytes.length > maxUploadBytes) {
      throw const AppClientFailure('单张图片不能超过 10 MB', code: 'media_too_large');
    }
    final tokenProvider = token;
    if (tokenProvider == null) {
      throw const AppClientFailure('请先登录后上传图片', code: 'unauthorized');
    }
    await _acquireSlot(abort);
    final httpClient = _httpClientFactory();
    final cancelTrigger = Completer<void>();
    _inFlightAborts.add(cancelTrigger);
    final timer = Timer(uploadTimeout, () {
      if (!cancelTrigger.isCompleted) cancelTrigger.complete();
    });
    var userCancelled = false;
    unawaited(
      abort?.then((_) {
        userCancelled = true;
        if (!cancelTrigger.isCompleted) cancelTrigger.complete();
      }),
    );
    try {
      final accessToken = await tokenProvider();
      if (_disposed || userCancelled) {
        throw const AppClientFailure('图片上传已取消', code: 'cancelled');
      }
      final request =
          http.AbortableRequest(
              'POST',
              uploadUri,
              abortTrigger: cancelTrigger.future,
            )
            ..followRedirects = false
            ..headers.addAll({
              'Content-Type': contentType,
              'Authorization': 'Bearer $accessToken',
              if (client.applicationId != null)
                'X-App-ID': client.applicationId!,
              ...client.defaultHeaders,
            })
            ..bodyBytes = bytes;
      final streamed = await httpClient.send(request).timeout(uploadTimeout);
      final responseBytes = await streamed.stream.toBytes().timeout(
        uploadTimeout,
      );
      if (_disposed || userCancelled) {
        throw const AppClientFailure('图片上传已取消', code: 'cancelled');
      }
      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(utf8.decode(responseBytes));
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}
      if (streamed.statusCode != 200) {
        final code = decoded?['detail'] as String? ?? 'http_error';
        throw AppClientFailure(
          _friendlyUploadError(streamed.statusCode, code),
          status: streamed.statusCode,
          code: code,
        );
      }
      if (decoded == null || decoded['id'] is! String) {
        throw const AppClientFailure('图片上传响应无效', code: 'invalid_response');
      }
      return CommentMedia.fromJson(decoded);
    } on AppClientFailure {
      rethrow;
    } on TimeoutException {
      throw const AppClientFailure('图片上传超时，请重试', code: 'timeout');
    } on http.RequestAbortedException {
      throw AppClientFailure(
        userCancelled || _disposed ? '图片上传已取消' : '图片上传超时，请重试',
        code: userCancelled || _disposed ? 'cancelled' : 'timeout',
      );
    } catch (_) {
      throw const AppClientFailure('网络异常，图片上传失败', code: 'network');
    } finally {
      timer.cancel();
      _inFlightAborts.remove(cancelTrigger);
      if (!cancelTrigger.isCompleted) cancelTrigger.complete();
      httpClient.close();
      _releaseSlot();
    }
  }

  static String _friendlyUploadError(int status, String code) => switch (code) {
    'media_too_large' => '图片超过 10 MB 限制',
    'media_unsupported_type' => '仅支持 JPG / PNG / WebP / GIF 图片',
    'media_dimensions_too_large' => '图片分辨率过大，请换一张图',
    'media_upload_rate_limited' => '上传过于频繁，请稍后再试',
    'media_upload_busy' => '服务器繁忙，请稍后重试',
    'community_media_not_configured' ||
    'community_media_unavailable' => '服务端暂未开启图片上传',
    _ => status == 401 || status == 403 ? '登录状态已过期，请重新登录' : '图片上传失败，请重试',
  };

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final abort in _inFlightAborts.toList()) {
      if (!abort.isCompleted) abort.complete();
    }
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.completeError(
          const AppClientFailure('图片上传已取消', code: 'cancelled'),
        );
      }
    }
  }
}
