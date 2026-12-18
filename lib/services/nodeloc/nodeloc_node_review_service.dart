import 'package:dio/dio.dart';

import '../../models/nodeloc_node_review.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

/// 读取当前账号有权管理的节点审核队列。
final class NodeLocNodeReviewService {
  const NodeLocNodeReviewService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocNodeReviewQueue> list(
    String slug, {
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    final session = _transport.session;
    if (session == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    session.requireCurrent(scope);
    if (slug.isEmpty) throw ArgumentError.value(slug, 'slug');
    final response = await _transport.requestJson(
      'GET',
      'nodes/${Uri.encodeComponent(slug)}/review',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    session.requireCurrent(scope);
    return NodeLocNodeReviewQueue.fromJson(response);
  }
}
