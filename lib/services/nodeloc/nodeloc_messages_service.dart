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
    int? expectedStatus,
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
        expectedStatus: expectedStatus ?? (method == 'POST' ? 201 : 200),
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

  Future<NodeLocChatOverview> chatOverview({
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async => NodeLocChatOverview.fromJson(
    await _request(
      'GET',
      'chat',
      scope: scope,
      cancelToken: cancelToken,
      query: {'nodes': 1},
    ),
  );

  Future<NodeLocChatConversation> nodeChat(
    String slug, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (slug.trim().isEmpty) throw ArgumentError('节点标识不能为空');
    return NodeLocChatConversation.fromJson(
      await _request(
        'GET',
        'chat/nodes/${Uri.encodeComponent(slug)}',
        scope: scope,
        cancelToken: cancelToken,
      ),
      kind: NodeLocChatKind.node,
    );
  }

  String _chatPath(int id) {
    if (id <= 0) throw ArgumentError('聊天会话标识无效');
    return 'chat/channels/$id/messages';
  }

  Future<NodeLocMessagePage> readChat(
    int id, {
    required NodeLocSessionScope scope,
    int? before,
    int? after,
    int? limit,
    CancelToken? cancelToken,
  }) async {
    final pageSize = limit ?? (after == null ? 30 : 100);
    if ((before != null && after != null) || pageSize < 1) {
      throw ArgumentError('聊天消息分页参数无效');
    }
    return NodeLocMessagePage.fromJson(
      await _request(
        'GET',
        _chatPath(id),
        scope: scope,
        cancelToken: cancelToken,
        query: {
          'limit': pageSize,
          'read': 0,
          'before': ?before,
          'after': ?after,
        },
      ),
    );
  }

  Future<NodeLocMessage> sendChat(
    int id,
    String raw, {
    int? replyTo,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (raw.trim().isEmpty || raw.runes.length > 4000) {
      throw ArgumentError('频道或群聊正文须为 1–4000 字符');
    }
    final result = await _request(
      'POST',
      _chatPath(id),
      scope: scope,
      cancelToken: cancelToken,
      body: {'raw': raw, 'reply_to': ?replyTo},
    );
    if (result is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 聊天发送响应无效');
    }
    return NodeLocMessage.fromJson(result['message']);
  }

  /// 提交用户实际读到的最后一条消息。读取接口始终使用 read=0，只有这里推进已读。
  Future<void> markChatRead(
    int conversationId,
    int messageId, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    if (conversationId <= 0 || messageId <= 0) {
      throw ArgumentError('聊天会话或消息标识无效');
    }
    await _request(
      'PUT',
      'chat/conversations/$conversationId/read',
      scope: scope,
      cancelToken: cancelToken,
      body: {'message_id': messageId},
      expectedStatus: 204,
    );
  }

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
