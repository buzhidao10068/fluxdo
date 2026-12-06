import 'package:dio/dio.dart';

import '../../models/nodeloc_search.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocSearchService {
  const NodeLocSearchService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocSearchResultPage> search({
    required String query,
    NodeLocSearchType type = NodeLocSearchType.all,
    String? node,
    int page = 1,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (query.trim().isEmpty) throw ArgumentError.value(query, 'query');
    if (page < 1 || page > 10) throw ArgumentError.value(page, 'page');
    final response = await _transport.requestJson(
      'GET',
      'search',
      queryParameters: {
        'q': query.trim(),
        'type': type.name,
        'page': page,
        if (node != null && node.trim().isNotEmpty) 'node': node.trim(),
      },
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocSearchResultPage.fromJson(response, type: type, page: page);
  }

  Future<NodeLocSearchSuggestions> suggest({
    required String query,
    String? node,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (query.trim().isEmpty) throw ArgumentError.value(query, 'query');
    final response = await _transport.requestJson(
      'GET',
      'search/suggest',
      queryParameters: {
        'q': query.trim(),
        if (node != null && node.trim().isNotEmpty) 'node': node.trim(),
      },
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocSearchSuggestions.fromJson(response);
  }
}
