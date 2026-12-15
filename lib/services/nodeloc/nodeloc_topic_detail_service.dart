import 'package:dio/dio.dart';

import '../../models/nodeloc_topic_detail.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_bookmarks_service.dart';
import 'nodeloc_session.dart';

final class NodeLocTopicDetailService {
  const NodeLocTopicDetailService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;
  NodeLocBookmarksService get bookmarks => NodeLocBookmarksService(_transport);

  Future<void> reportRead({
    required int topicId,
    required int postNumber,
    required int seconds,
    required bool end,
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
  }) async {
    if (session == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    session!.requireCurrent(scope);
    if (topicId <= 0) throw ArgumentError.value(topicId, 'topicId');
    if (postNumber <= 0) throw ArgumentError.value(postNumber, 'postNumber');
    if (seconds < 0) throw ArgumentError.value(seconds, 'seconds');
    await _transport.requestJson(
      'PUT',
      'topics/$topicId/read',
      body: {'post_number': postNumber, 'seconds': seconds, 'end': end},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 204,
    );
  }

  Future<({NodeLocPostVote vote, NodeLocVoteReputation? reputation})> setVote({
    required int postId,
    required int value,
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
  }) async {
    if (session == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    session!.requireCurrent(scope);
    if (postId <= 0) throw ArgumentError.value(postId, 'postId');
    if (!NodeLocVoteDirection.supports(value)) {
      throw ArgumentError.value(value, 'value');
    }
    final response = await _transport.requestJson(
      'PUT',
      'posts/$postId/vote',
      body: {'value': value, 'from': 'topic'},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    final vote = parseNodeLocPostVote(response);
    if (vote == null) throw const FormatException('NodeLoc 投票响应格式无效');
    NodeLocVoteReputation? reputation;
    if (response case {'reputation': {'counted': bool counted} && final info}) {
      final reason = info['reason'];
      reputation = (counted: counted, reason: reason is String ? reason : null);
    }
    return (vote: vote, reputation: reputation);
  }

  Future<void> setAccepted({
    required int postId,
    required bool accepted,
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
  }) async {
    if (session == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    session!.requireCurrent(scope);
    if (postId <= 0) throw ArgumentError.value(postId, 'postId');
    await _transport.requestJson(
      'PUT',
      'posts/$postId/accepted',
      body: {'accepted': accepted},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 204,
    );
  }

  Future<bool> readBookmark({
    required int topicId,
    required int postId,
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
    int? after,
  }) async {
    while (true) {
      final page = await detail(
        topicId,
        after: after,
        scope: scope,
        cancelToken: cancelToken,
      );
      for (final post in page.posts) {
        if (post.id == postId) {
          return post.viewerBookmarked ??
              (throw const FormatException('NodeLoc 收藏状态缺失'));
        }
      }
      final next = page.nextAfter;
      if (page.posts.isEmpty ||
          next == null ||
          after != null && next <= after) {
        throw const FormatException('NodeLoc 未找到目标帖子');
      }
      after = next;
    }
  }

  Future<NodeLocTopicDetail> detail(
    int topicId, {
    int? after,
    int? limit,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (topicId <= 0) throw ArgumentError.value(topicId, 'topicId');
    if (after != null && after < 0) {
      throw ArgumentError.value(after, 'after');
    }
    if (limit != null && limit <= 0) {
      throw ArgumentError.value(limit, 'limit');
    }
    final query = <String, Object>{};
    if (after != null) query['after'] = after;
    if (limit != null) query['limit'] = limit;
    final response = await _transport.requestJson(
      'GET',
      'topics/$topicId',
      queryParameters: query.isEmpty ? null : query,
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
