import 'package:dio/dio.dart';

import '../../models/nodeloc_tag.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocTagsService {
  const NodeLocTagsService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<bool> setFollowing(
    String name, {
    required bool following,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    final activeSession = session;
    if (activeSession == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    activeSession.requireCurrent(scope);
    if (name.isEmpty) throw ArgumentError.value(name, 'name');
    final response = await _transport.requestJson(
      following ? 'PUT' : 'DELETE',
      'tags/${Uri.encodeComponent(name)}/follow',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    if (response is! Map<String, dynamic> ||
        response['name'] != name ||
        response['following'] is! bool) {
      throw const FormatException('NodeLoc 标签关注响应格式无效');
    }
    return response['following'] as bool;
  }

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
