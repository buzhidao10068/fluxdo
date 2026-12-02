import 'package:dio/dio.dart';

import '../../models/nodeloc_node.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocNodesService {
  const NodeLocNodesService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocNodePage> list({
    String? query,
    String? cursor,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    final normalizedQuery = query?.trim();
    final response = await _transport.requestJson(
      'GET',
      'nodes',
      queryParameters: {
        if (normalizedQuery != null && normalizedQuery.isNotEmpty)
          'q': normalizedQuery,
        'cursor': cursor ?? '',
      },
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocNodePage.fromJson(response);
  }
}
