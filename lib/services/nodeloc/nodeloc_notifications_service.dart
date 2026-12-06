import 'dart:convert';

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

  NodeLocSessionScope _authenticatedScope(NodeLocSessionScope? scope) {
    final active = session;
    final captured = scope ?? active?.scope;
    if (active == null || captured == null || captured.userId == null) {
      throw const NodeLocNotificationLoginRequired();
    }
    active.requireCurrent(captured);
    return captured;
  }

  Future<void> markRead({
    int? id,
    int? upToId,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    final captured = _authenticatedScope(scope);
    if (id != null && upToId != null ||
        id != null && id <= 0 ||
        upToId != null && upToId <= 0) {
      throw ArgumentError('只能指定一个正整数 id 或 up_to_id');
    }
    await _transport.requestJson(
      'POST',
      'notifications/read',
      body: {'id': ?id, 'up_to_id': ?upToId},
      expectedStatus: 204,
      scope: captured,
      cancelToken: cancelToken,
    );
  }

  /// 文档约定仅 unread 事件承载账号总数，其他事件与心跳不更新状态。
  Stream<int> unreadStream({
    required CancelToken cancelToken,
    NodeLocSessionScope? scope,
  }) async* {
    final captured = _authenticatedScope(scope);
    var event = '';
    final data = <String>[];
    var size = 0;
    final lines = _transport
        .eventStream(
          'notifications/stream',
          scope: captured,
          cancelToken: cancelToken,
        )
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.isEmpty) {
        if (event == 'unread' && data.isNotEmpty) {
          final payload = jsonDecode(data.join('\n'));
          final count = payload is Map<String, dynamic>
              ? payload['unread']
              : null;
          if (count is! int || count < 0) {
            throw const FormatException('SSE unread 必须为非负整数');
          }
          session!.requireCurrent(captured);
          yield count;
        }
        event = '';
        data.clear();
        size = 0;
        continue;
      }
      size += line.length;
      if (size > 65536) throw const FormatException('SSE 事件过大');
      if (line.startsWith(':')) continue;
      final colon = line.indexOf(':');
      final field = colon < 0 ? line : line.substring(0, colon);
      var value = colon < 0 ? '' : line.substring(colon + 1);
      if (value.startsWith(' ')) value = value.substring(1);
      if (field == 'event') event = value;
      if (field == 'data') data.add(value);
    }
    // 断线时未以空行结束的事件不完整，等待重连首次快照。
  }

  Future<NodeLocNotificationsPageData> list({
    NodeLocNotificationFilter filter = NodeLocNotificationFilter.all,
    Object? before,
    int limit = 30,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    final requestScope = _authenticatedScope(scope);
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
