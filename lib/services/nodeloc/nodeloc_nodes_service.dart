import 'package:dio/dio.dart';

import '../../models/nodeloc_node.dart';
import '../../models/nodeloc_node_detail.dart';
import '../../models/nodeloc_node_notification.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocNodesService {
  const NodeLocNodesService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocNodeNotification> setNotification(
    String slug, {
    required NodeLocNodeNotificationLevel level,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    final activeSession = session;
    if (activeSession == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    activeSession.requireCurrent(scope);
    if (slug.isEmpty) throw ArgumentError.value(slug, 'slug');
    final response = await _transport.requestJson(
      'PUT',
      'nodes/${Uri.encodeComponent(slug)}/notification',
      body: {'level': level.name},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    final result = NodeLocNodeNotification.fromJson(response);
    if (result.level != level) {
      throw const FormatException('NodeLoc 节点通知响应等级与请求不一致');
    }
    return result;
  }

  Future<NodeLocNodeDetail> detail(
    String slug, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (slug.isEmpty) throw ArgumentError.value(slug, 'slug');
    final response = await _transport.requestJson(
      'GET',
      'nodes/${Uri.encodeComponent(slug)}',
      scope: scope,
      cancelToken: cancelToken,
    );
    final detail = NodeLocNodeDetail.fromJson(response);
    if (detail.node.slug != slug) {
      throw const FormatException('NodeLoc 节点详情与请求的 slug 不一致');
    }
    return detail;
  }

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
