import 'package:dio/dio.dart';

import '../../models/nodeloc_invites.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocInvitesService {
  NodeLocInvitesService(this._transport) {
    if (_transport.session == null) throw ArgumentError('邀请读取需要账号会话');
  }
  final NodeLocApiTransport _transport;
  NodeLocSession get session => _transport.session!;

  Future<Object?> _get(
    String path,
    NodeLocSessionScope scope,
    CancelToken? cancelToken, {
    Map<String, dynamic>? query,
  }) async {
    session.requireCurrent(scope);
    if (scope.userId == null) throw const NodeLocStaleSessionException();
    final result = await _transport.requestJson(
      'GET',
      path,
      scope: scope,
      cancelToken: cancelToken,
      queryParameters: query,
      expectedStatus: 200,
    );
    session.requireCurrent(scope);
    return result;
  }

  Future<NodeLocInvites> list({
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async => NodeLocInvites.fromJson(
    await _get('invites', scope, cancelToken, query: {'limit': 10}),
  );

  Future<NodeLocPersonalInvites> me({
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async => NodeLocPersonalInvites.fromJson(
    await _get('invites/me', scope, cancelToken),
  );

  Future<bool> checkCode({
    required String code,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    final result = await _get(
      'invites/code/check',
      scope,
      cancelToken,
      query: {'code': code},
    );
    if (result is! Map<String, dynamic> || result['available'] is! bool) {
      throw const FormatException('NodeLoc 邀请码检查响应无效');
    }
    return result['available'] as bool;
  }

  Future<NodeLocInviteCode> updateCode({
    required String code,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    session.requireCurrent(scope);
    if (scope.userId == null) throw const NodeLocStaleSessionException();
    final result = await _transport.requestJson(
      'PUT',
      'invites/code',
      scope: scope,
      cancelToken: cancelToken,
      body: {'code': code},
      expectedStatus: 200,
    );
    session.requireCurrent(scope);
    if (result is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 邀请码保存响应无效');
    }
    final updated = NodeLocInviteCode.fromJson(result['invite_code']);
    if (updated.code?.isNotEmpty != true) {
      throw const FormatException('NodeLoc 保存响应缺少邀请码');
    }
    return updated;
  }
}
