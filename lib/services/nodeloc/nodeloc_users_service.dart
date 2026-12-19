import 'package:dio/dio.dart';

import '../../models/nodeloc_user_profile.dart';
import '../../models/nodeloc_user_follows.dart';
import '../../models/nodeloc_user_records.dart';
import '../../models/nodeloc_achievement.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocUsersService {
  const NodeLocUsersService(this._transport);

  final NodeLocApiTransport _transport;
  NodeLocSession? get session => _transport.session;

  Future<NodeLocAchievements> achievements({
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (scope.userId == null) throw StateError('成就需要登录');
    final response = await _transport.requestJson(
      'GET',
      'achievements',
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocAchievements.fromJson(response);
  }

  Future<NodeLocUserAchievements> userAchievements(
    String username, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    final response = await _transport.requestJson(
      'GET',
      'users/${Uri.encodeComponent(username)}/achievements',
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocUserAchievements.fromJson(response);
  }

  Future<void> setAchievementPinned(
    String key,
    bool pinned, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (key.trim().isEmpty) throw ArgumentError.value(key, 'key');
    if (scope.userId == null) throw StateError('固定成就需要登录');
    await _transport.requestJson(
      pinned ? 'PUT' : 'DELETE',
      'achievements/${Uri.encodeComponent(key)}/pin',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 204,
    );
  }

  Future<void> setBlocked(
    String username,
    bool blocked, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    if (scope.userId == null) throw StateError('屏蔽操作需要登录');
    await _transport.requestJson(
      blocked ? 'PUT' : 'DELETE',
      'users/${Uri.encodeComponent(username)}/block',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 204,
    );
    // 内容是否折叠、列表如何过滤，均由各自接口的最新响应决定。
    session?.notifyUserBlockChanged(scope);
  }

  Future<void> setFollowing(
    String username,
    bool following, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    if (scope.userId == null) throw StateError('关注操作需要登录');
    await _transport.requestJson(
      following ? 'PUT' : 'DELETE',
      'users/${Uri.encodeComponent(username)}/follow',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 204,
    );
  }

  Future<NodeLocUserFollowsPage> follows(
    String username,
    NodeLocUserFollowKind kind, {
    String? before,
    int limit = 20,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    if (limit <= 0) throw ArgumentError.value(limit, 'limit');
    final response = await _transport.requestJson(
      'GET',
      'users/${Uri.encodeComponent(username)}/${kind.name}',
      queryParameters: {'before': ?before, 'limit': limit},
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocUserFollowsPage.fromJson(response);
  }

  Future<NodeLocUserRecordsPage> records(
    String username,
    NodeLocUserRecordKind kind, {
    int? offset,
    String? cursor,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    final query = switch (kind) {
      NodeLocUserRecordKind.activity ||
      NodeLocUserRecordKind.voted => <String, dynamic>{'offset': ?offset},
      NodeLocUserRecordKind.posts || NodeLocUserRecordKind.topics =>
        <String, dynamic>{'cursor': ?cursor, 'limit': 20},
    };
    final response = await _transport.requestJson(
      'GET',
      'users/${Uri.encodeComponent(username)}/${kind.name}',
      queryParameters: query,
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocUserRecordsPage.fromJson(response, kind);
  }

  Future<NodeLocUserProfile> detail(
    String username, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    final response = await _transport.requestJson(
      'GET',
      'users/${Uri.encodeComponent(username)}',
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocUserProfile.fromJson(response);
  }
}
