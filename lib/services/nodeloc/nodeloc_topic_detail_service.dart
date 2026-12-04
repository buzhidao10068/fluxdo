import 'package:dio/dio.dart';

import '../../models/nodeloc_topic_detail.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocTopicDetailService {
  const NodeLocTopicDetailService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocTopicDetail> detail(
    int topicId, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (topicId <= 0) throw ArgumentError.value(topicId, 'topicId');
    final response = await _transport.requestJson(
      'GET',
      'topics/$topicId',
      scope: scope,
      cancelToken: cancelToken,
    );
    final detail = NodeLocTopicDetail.fromJson(response);
    if (detail.topic.id != topicId) {
      throw const FormatException('NodeLoc 主题详情与请求的 id 不一致');
    }
    return detail;
  }
}
