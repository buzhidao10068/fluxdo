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

  Future<void> setMembership(
    String slug, {
    required bool joined,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    await _setNodeRelation(
      slug,
      relation: 'membership',
      method: joined ? 'PUT' : 'DELETE',
      scope: scope,
      cancelToken: cancelToken,
    );
  }

  Future<bool> setFavorite(
    String slug, {
    required bool favorite,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    final response = await _setNodeRelation(
      slug,
      relation: 'favorite',
      method: favorite ? 'PUT' : 'DELETE',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    if (response is! Map<String, dynamic> || response['favorite'] is! bool) {
      throw const FormatException('NodeLoc 节点收藏响应缺少有效的 favorite 状态');
    }
    final confirmed = response['favorite'] as bool;
    if (confirmed != favorite) {
      throw const FormatException('NodeLoc 节点收藏响应状态与请求不一致');
    }
    return confirmed;
  }

  Future<bool> setBlocked(
    String slug, {
    required bool blocked,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    await _setNodeRelation(
      slug,
      relation: 'block',
      method: blocked ? 'PUT' : 'DELETE',
      scope: scope,
      cancelToken: cancelToken,
    );
    return isNodeBlocked(slug, scope: scope, cancelToken: cancelToken);
  }

  Future<bool> isNodeBlocked(
    String slug, {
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
      'GET',
      'me/node-blocks',
      scope: scope,
      cancelToken: cancelToken,
    );
    if (response is! Map<String, dynamic> || response['nodes'] is! List) {
      throw const FormatException('NodeLoc 节点屏蔽列表响应格式无效');
    }
    final nodes = response['nodes'] as List;
    for (final node in nodes) {
      if (node is! Map<String, dynamic> ||
          node['slug'] is! String ||
          (node['slug'] as String).isEmpty ||
          (node['name'] != null && node['name'] is! String) ||
          (node['blocked_at'] != null && node['blocked_at'] is! String)) {
        throw const FormatException('NodeLoc 节点屏蔽条目格式无效');
      }
    }
    return nodes.any((node) => node['slug'] == slug);
  }

  Future<Object?> _setNodeRelation(
    String slug, {
    required String relation,
    required String method,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
    int? expectedStatus,
  }) async {
    final activeSession = session;
    if (activeSession == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    activeSession.requireCurrent(scope);
    if (slug.isEmpty) throw ArgumentError.value(slug, 'slug');
    return _transport.requestJson(
      method,
      'nodes/${Uri.encodeComponent(slug)}/$relation',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: expectedStatus ?? 204,
    );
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
