import 'package:dio/dio.dart';

import '../../models/nodeloc_topic.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocTopicsService {
  const NodeLocTopicsService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocTopicPage> list({
    NodeLocTopicSort sort = NodeLocTopicSort.activity,
    String? node,
    String? tag,
    String? cursor,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    final response = await _transport.requestJson(
      'GET',
      'topics',
      queryParameters: {
        'sort': ?sort.queryValue,
        'node': ?node,
        'tag': ?tag,
        'cursor': ?cursor,
      },
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocTopicPage.fromJson(response);
  }
}
