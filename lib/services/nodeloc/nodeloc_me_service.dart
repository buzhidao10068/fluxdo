import 'package:dio/dio.dart';

import '../../models/nodeloc_auth.dart';
import '../../models/nodeloc_me_profile.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

/// 写请求已返回成功状态，但响应无法确认；后续只能回读，避免重复写入。
final class NodeLocProfileWriteAcceptedException implements Exception {
  const NodeLocProfileWriteAcceptedException(this.cause);
  final Object cause;
}

final class NodeLocMeService {
  NodeLocMeService(this.transport) {
    if (transport.session == null) throw ArgumentError('本人资料需要账号会话');
  }

  final NodeLocApiTransport transport;
  NodeLocSession get session => transport.session!;

  void _requireAccount(NodeLocSessionScope scope) {
    session.requireCurrent(scope);
    if (scope.userId == null) throw const NodeLocStaleSessionException();
  }

  Map<String, dynamic> _user(Object? response, NodeLocSessionScope scope) {
    if (response is! Map<String, dynamic> ||
        response['user'] is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 本人资料响应无效');
    }
    final user = response['user'] as Map<String, dynamic>;
    if (NodeLocAuthUser.fromJson(user).id != scope.userId) {
      throw const FormatException('NodeLoc 本人资料身份不匹配');
    }
    return user;
  }

  Future<NodeLocMeProfile> get({
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    _requireAccount(scope);
    final response = await transport.requestJson(
      'GET',
      '/me',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    _requireAccount(scope);
    return NodeLocMeProfile.fromJson(_user(response, scope));
  }

  Future<void> put(
    Map<String, String> values, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    _requireAccount(scope);
    if (values.length != NodeLocProfileField.values.length ||
        NodeLocProfileField.values.any(
          (field) => !values.containsKey(field.writeKey),
        )) {
      throw ArgumentError('本人资料写入必须且只能包含全部可写字段');
    }
    try {
      final response = await transport.requestJson(
        'PUT',
        '/me',
        body: values,
        scope: scope,
        cancelToken: cancelToken,
        expectedStatus: 200,
      );
      _requireAccount(scope);
      try {
        _user(response, scope);
      } on FormatException catch (failure) {
        throw NodeLocProfileWriteAcceptedException(failure);
      }
    } on NodeLocProtocolException catch (failure) {
      if (failure.statusCode >= 200 && failure.statusCode < 300) {
        throw NodeLocProfileWriteAcceptedException(failure);
      }
      rethrow;
    }
  }
}
