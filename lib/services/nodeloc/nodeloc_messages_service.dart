import 'package:dio/dio.dart';

import '../../models/nodeloc_message.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocMessagesService {
  NodeLocMessagesService(this._transport) {
    if (_transport.session == null) throw ArgumentError('私信需要账号会话');
  }
  final NodeLocApiTransport _transport;
  NodeLocSession get session => _transport.session!;

  Future<Object?> _request(
    String method,
    String path, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
    Map<String, dynamic>? query,
    Object? body,
  }) async {
    session.requireCurrent(scope);
    if (scope.userId == null) throw const NodeLocStaleSessionException();
    return session.runScoped(
      scope,
      () => _transport.requestJson(
        method,
        path,
        scope: scope,
        cancelToken: cancelToken,
        queryParameters: query,
        body: body,
        expectedStatus: method == 'POST' ? 201 : 200,
      ),
    );
  }

  Future<NodeLocDirectPage> overview({
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async => NodeLocDirectPage.fromJson(
    await _request('GET', 'chat', scope: scope, cancelToken: cancelToken),
    overview: true,
  );

  Future<NodeLocDirectPage> more(
    NodeLocDirectCursor cursor, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async => NodeLocDirectPage.fromJson(
    await _request(
      'GET',
      'messages',
      scope: scope,
      cancelToken: cancelToken,
      query: {'limit': 30, ...cursor.query},
    ),
  );

  String _path(String username) {
    if (username.trim().isEmpty) throw ArgumentError('用户名不能为空');
    return 'messages/${Uri.encodeComponent(username)}';
  }

  Future<NodeLocMessagePage> read(
    String username, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async => NodeLocMessagePage.fromJson(
    await _request(
      'GET',
      _path(username),
      scope: scope,
      cancelToken: cancelToken,
      query: {'limit': 30, 'read': 0},
    ),
  );

  Future<NodeLocMessage> send(
    String username,
    String raw, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (raw.trim().isEmpty || raw.runes.length > 10000) {
      throw ArgumentError('私信正文须为 1–10000 字符');
    }
    final result = await _request(
      'POST',
      _path(username),
      scope: scope,
      cancelToken: cancelToken,
      body: {'raw': raw},
    );
    if (result is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 私信发送响应无效');
    }
    return NodeLocMessage.fromJson(result['message']);
  }
}
