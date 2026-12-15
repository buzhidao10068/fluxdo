import 'package:dio/dio.dart';

import '../../models/nodeloc_history.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocHistoryService {
  const NodeLocHistoryService(this._transport);

  final NodeLocApiTransport _transport;
  NodeLocSession? get session => _transport.session;

  void _requireLogin(NodeLocSessionScope scope) {
    if (session == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    session!.requireCurrent(scope);
  }

  Future<NodeLocHistoryPageData> list({
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
    String? cursor,
  }) async {
    _requireLogin(scope);
    final response = await _transport.requestJson(
      'GET',
      'history',
      queryParameters: {'cursor': ?cursor, 'limit': 30},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    return NodeLocHistoryPageData.fromJson(response);
  }

  Future<String?> remove({
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
    required int? recordId,
  }) async {
    _requireLogin(scope);
    if (recordId != null && recordId <= 0) {
      throw ArgumentError.value(recordId, 'recordId');
    }
    final response = await _transport.requestJson(
      recordId == null ? 'POST' : 'DELETE',
      recordId == null ? 'history/clear' : 'history/$recordId',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    if (response case {'removed': int removed && >= 0}) {
      if (removed == 0) return null;
      final undo = response['undo'];
      return undo is String && undo.isNotEmpty ? undo : null;
    }
    throw const FormatException('删除浏览历史响应无效');
  }

  Future<void> restore({
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
    required String undo,
  }) async {
    _requireLogin(scope);
    final response = await _transport.requestJson(
      'POST',
      'history/restore',
      body: {'undo': undo},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    if (response case {'restored': int _ && > 0}) return;
    throw const FormatException('恢复浏览历史失败');
  }
}
