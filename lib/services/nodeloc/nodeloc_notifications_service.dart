import 'package:dio/dio.dart';

import '../../models/nodeloc_notification.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocNotificationLoginRequired implements Exception {
  const NodeLocNotificationLoginRequired();
}

final class NodeLocNotificationsService {
  const NodeLocNotificationsService(this._transport);

  final NodeLocApiTransport _transport;
  NodeLocSession? get session => _transport.session;

  Future<NodeLocNotificationsPageData> list({
    NodeLocNotificationFilter filter = NodeLocNotificationFilter.all,
    Object? before,
    int limit = 30,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    final currentSession = session;
    final requestScope = scope ?? currentSession?.scope;
    if (currentSession == null || requestScope == null) {
      throw const NodeLocNotificationLoginRequired();
    }
    currentSession.requireCurrent(requestScope);
    if (requestScope.userId == null) {
      throw const NodeLocNotificationLoginRequired();
    }
    if (limit < 1 || limit > 50) throw ArgumentError.value(limit, 'limit');
    if (before != null &&
        !(before is int && before > 0) &&
        !(before is String && before.trim().isNotEmpty)) {
      throw ArgumentError.value(before, 'before');
    }
    final response = await _transport.requestJson(
      'GET',
      'notifications',
      queryParameters: {
        'filter': ?filter.queryValue,
        'before': ?before,
        'limit': limit,
      },
      scope: requestScope,
      cancelToken: cancelToken,
    );
    return NodeLocNotificationsPageData.fromJson(response);
  }
}
