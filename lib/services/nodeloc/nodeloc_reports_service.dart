import 'package:dio/dio.dart';

import '../../models/nodeloc_report.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

/// NodeLoc 帖子举报接口。
final class NodeLocReportsService {
  const NodeLocReportsService(this._transport);

  final NodeLocApiTransport _transport;

  Future<List<NodeLocReportReason>> getReasons({
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
    required String languageTag,
  }) async {
    _requireSignedIn(scope);
    final response = await _transport.requestJson(
      'GET',
      'report-reasons',
      queryParameters: {'lang': languageTag},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    return NodeLocReportReason.listFromJson(response);
  }

  Future<void> report({
    required int postId,
    required String reason,
    String? note,
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
  }) async {
    _requireSignedIn(scope);
    if (postId <= 0) throw ArgumentError.value(postId, 'postId');
    final normalizedReason = reason.trim();
    if (normalizedReason.isEmpty) {
      throw ArgumentError.value(reason, 'reason');
    }
    final normalizedNote = note?.trim();
    final body = <String, dynamic>{'reason': normalizedReason};
    if (normalizedNote != null && normalizedNote.isNotEmpty) {
      body['note'] = normalizedNote;
    }
    // 204 或带 JSON 的 2xx 都是成功响应；响应内容不交给界面，避免暴露审核队列。
    await _transport.requestJson(
      'POST',
      'posts/$postId/reports',
      body: body,
      scope: scope,
      cancelToken: cancelToken,
    );
  }

  void _requireSignedIn(NodeLocSessionScope scope) {
    final session = _transport.session;
    if (session == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    session.requireCurrent(scope);
  }
}
