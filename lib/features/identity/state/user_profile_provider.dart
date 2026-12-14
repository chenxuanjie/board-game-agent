import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/state/workspace_lifecycle.dart';
import '../../../app/state/personal_projection.dart';

final userProfileProvider = NotifierProvider<UserProfile, String>(
  UserProfile.new,
);

final class UserProfile extends PersonalProjection<String> {
  @override
  String get participantId => 'user-profile';
  @override
  String initial() => '';
  Future<void>? _tail;
  @override
  Future<void> drainLocalWrites() async {
    await _tail;
  }

  String get nickname => state;
  String get nicknameKey => keyFor(scope.scopeKey);
  static String keyFor(String? scopeKey) => scopeKey == null
      ? 'mobile_profile_nickname'
      : 'app_service.profile.$scopeKey.nickname';
  @override
  Future<VoidCallback> readForReload(
    ActiveAccountScope scope,
    ScopeReloadHint hint,
  ) async {
    final row = await scope.personalStore?.preferences();
    final next = row?['nickname'] as String? ?? '';
    return () {
      state = next;
    };
  }

  Future<void> saveNickname(String value) async {
    if (!allowed) throw StateError('工作区正在切换，请稍后重试');
    final current = scope;
    final store = current.personalStore;
    if (store == null) throw StateError('个人数据尚未准备好');
    if (value.trim().length > 80) return;
    final next = (_tail ?? Future<void>.value()).then((_) async {
      await store.setPreference('nickname', value.trim());
      if (ref.mounted && current == scope) state = value.trim();
    });
    _tail = next.catchError((Object _) {});
    await next;
  }
}
