import 'dart:convert';
import 'package:app_client/app_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../identity/state/service_connection_provider.dart';
import '../models/game_comment.dart';
import '../services/game_comments_service.dart';

/// This registry contains public rows only. A new origin discards all pages.
final publicCommentFeedsProvider = Provider((ref) {
  ref.watch(serviceConnectionProvider.select((c) => c?.origin));
  final feeds = PublicCommentFeeds();
  ref.onDispose(feeds.dispose);
  return feeds;
});

final class PublicCommentFeeds {
  GameCommentsService? _source;
  final _pages = <String, ValueNotifier<List<GameComment>>>{};
  void attach(GameCommentsService? next) {
    if (identical(next, _source)) return;
    for (final slug in _pages.keys) {
      _source?.unwatchGame(slug);
      next?.watchGame(slug);
    }
    _source = next;
  }

  ValueNotifier<List<GameComment>> watchGame(String slug) {
    _source?.watchGame(slug);
    return _pages[slug] = ValueNotifier(
      _source?.publicComments(slug) ?? const [],
    );
  }

  void unwatchGame(String slug) {
    _source?.unwatchGame(slug);
    _pages.remove(slug)?.dispose();
  }

  void publish(String slug) {
    final page = _pages[slug];
    if (page != null && _source != null) {
      page.value = _source!.publicComments(slug);
    }
  }

  void dispose() {
    for (final key in _pages.keys.toList()) {
      unwatchGame(key);
    }
    _source = null;
  }
}

final gameCommentsProvider = Provider.autoDispose
    .family<ValueListenable<List<GameComment>>, String>((ref, slug) {
      final feeds = ref.watch(publicCommentFeedsProvider);
      final page = feeds.watchGame(slug);
      ref.onDispose(() => feeds.unwatchGame(slug));
      return page;
    });

final commentsControllerProvider =
    NotifierProvider<CommentsController, GameCommentsService?>(
      CommentsController.new,
    );

/// The queue survives the last page and is released only after a successful drain.
final class CommentsController extends Notifier<GameCommentsService?>
    implements ScopedWorkParticipant {
  @override
  GameCommentsService? build() {
    ref.onDispose(
      ref.read(workspaceLifecycleProvider.notifier).registerParticipant(this),
    );
    return null;
  }

  GameCommentsService? get service => state;
  void bind({
    required AppJsonClient client,
    required String scope,
    required String? userId,
    required Future<String> Function()? token,
    required bool Function() active,
    required String Function() displayName,
  }) {
    final feeds = ref.read(publicCommentFeedsProvider);
    final previous = state;
    final next = GameCommentsService(
      client: client,
      scope: scope,
      token: token,
      uid: userId == null
          ? ''
          : sha256
                .convert(utf8.encode('board_game_agent.public.v1|$userId'))
                .toString(),
      isActive: active,
      // Comments have no personal projection to replace on a sync reload.
      // Keep the account switch and installer barriers intact.
      writesBlocked: () {
        if (!ref.mounted) return true;
        final workspace = ref.read(workspaceLifecycleProvider);
        return workspace.mutationsBlocked && !workspace.isReloading;
      },
      onPublicRows: feeds.publish,
      displayName: displayName,
    );
    feeds.attach(next);
    state = next;
    previous?.dispose();
    // A restored command queue must resume even when no page is open.
    if (token != null) {
      next
          .initialize()
          .then((_) async {
            if (active() && next.pending) await next.synchronize();
          })
          .catchError((Object _) {
            debugPrint('[comments] recovery unavailable');
          });
    }
  }

  Future<void> disconnect() async {
    final previous = state;
    await previous?.drain();
    if (ref.mounted && identical(state, previous)) {
      ref.read(publicCommentFeedsProvider).attach(null);
      state = null;
    }
    previous?.dispose();
  }

  @override
  String get participantId => 'comments';
  @override
  bool get isIdle => true;
  @override
  String? get updateBlockingReason => null;
  @override
  Future<void> abortTransientWork() async {}
  @override
  Future<void> drainLocalWrites() async {
    await state?.drain();
  }

  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async => () {};
}
