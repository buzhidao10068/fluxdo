import '../../models/nodeloc_reply.dart';
import '../../models/nodeloc_topic_detail.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocReplyService {
  const NodeLocReplyService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocReplyResult> create({
    required NodeLocTopicDetail detail,
    required String raw,
    int? replyToPostNumber,
    NodeLocSessionScope? scope,
  }) async {
    final activeSession = _transport.session;
    if (activeSession == null) throw StateError('回复主题需要登录');
    final capturedScope = scope ?? activeSession.scope;
    if (capturedScope.userId == null) throw StateError('回复主题需要登录');
    activeSession.requireCurrent(capturedScope);
    if (!detail.permissions.canReply || detail.topic.closed) {
      throw const NodeLocReplyDeniedException();
    }
    if (raw.trim().isEmpty) throw ArgumentError.value(raw, 'raw');
    if (replyToPostNumber != null && replyToPostNumber <= 0) {
      throw ArgumentError.value(replyToPostNumber, 'replyToPostNumber');
    }
    final response = await _transport.requestJson(
      'POST',
      'topics/${detail.topic.id}/posts',
      scope: capturedScope,
      expectedStatus: 201,
      body: {'raw': raw, 'reply_to_post_number': ?replyToPostNumber},
    );
    try {
      return NodeLocReplyResult.fromJson(response);
    } on FormatException catch (error) {
      throw NodeLocProtocolException(
        statusCode: 201,
        body: response.toString(),
        cause: error,
      );
    }
  }
}

final class NodeLocReplyDeniedException implements Exception {
  const NodeLocReplyDeniedException();
}
