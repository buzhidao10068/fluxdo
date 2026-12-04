import 'package:dio/dio.dart';

import '../../models/nodeloc_tag.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocTagsService {
  const NodeLocTagsService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<List<NodeLocTag>> list({
    String? query,
    String? node,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    final normalizedQuery = query?.trim();
    final response = await _transport.requestJson(
      'GET',
      'tags',
      queryParameters: {
        if (normalizedQuery != null && normalizedQuery.isNotEmpty)
          'q': normalizedQuery,
        'node': ?node,
      },
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocTag.listFromJson(response);
  }

  Future<List<NodeLocTag>> forNode(
    String slug, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (slug.isEmpty) throw ArgumentError.value(slug, 'slug');
    final response = await _transport.requestJson(
      'GET',
      'nodes/${Uri.encodeComponent(slug)}/tags',
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocTag.listFromJson(response);
  }
}
