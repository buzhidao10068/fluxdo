import '../../models/nodeloc_post_management.dart';
import '../../models/nodeloc_topic_detail.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocPostManagementService {
  const NodeLocPostManagementService(this.transport);
  final NodeLocApiTransport transport;

  void _signedIn(NodeLocSessionScope scope) {
    transport.session?.requireCurrent(scope);
    if (transport.session == null || scope.userId == null) {
      throw StateError('内容管理需要登录');
    }
  }

  Future<NodeLocPostRaw> raw(int postId, NodeLocSessionScope scope) async {
    _signedIn(scope);
    return NodeLocPostRaw.fromJson(
      await transport.requestJson('GET', 'posts/$postId/raw', scope: scope),
    );
  }

  Future<NodeLocPostRevisions> revisions(
    int postId,
    NodeLocSessionScope? scope,
  ) async {
    final result = NodeLocPostRevisions.fromJson(
      await transport.requestJson(
        'GET',
        'posts/$postId/revisions',
        scope: scope,
      ),
    );
    if (result.postId != postId) throw const FormatException('修订帖子不匹配');
    return result;
  }

  Future<NodeLocTopicPost?> edit({
    required NodeLocTopicPost post,
    required NodeLocPostRaw before,
    required NodeLocPostEdit edit,
    required NodeLocSessionScope scope,
  }) async {
    _signedIn(scope);
    if (!post.canEdit) throw StateError('无权编辑帖子');
    final changes = edit.changesFrom(before, firstPost: post.postNumber == 1);
    if (changes.isEmpty) return null;
    return _writePost(
      'PATCH',
      'posts/${post.id}',
      post.id,
      scope,
      body: changes,
    );
  }

  Future<void> deletePost(
    NodeLocTopicPost post,
    NodeLocSessionScope scope,
  ) async {
    _signedIn(scope);
    if (!post.canDelete || post.postNumber == 1) {
      throw StateError('无权删除回复，首帖需使用主题删除入口');
    }
    await transport.requestJson(
      'DELETE',
      'posts/${post.id}',
      scope: scope,
      expectedStatus: 204,
    );
  }

  /// 主题权限必须单独确认，不能由首帖 can_delete 推导。
  Future<void> deleteTopic(
    int topicId, {
    required bool canDeleteTopic,
    required NodeLocSessionScope scope,
  }) async {
    _signedIn(scope);
    if (!canDeleteTopic) throw StateError('尚未确认主题删除权限');
    await transport.requestJson(
      'DELETE',
      'topics/$topicId',
      scope: scope,
      expectedStatus: 204,
    );
  }

  /// 恢复软删除帖子，与恢复历史修订独立。
  /// 作者可恢复本人删除的帖子；版主仅可恢复版主删除的帖子。
  Future<void> restorePost(
    NodeLocTopicPost post, {
    required int viewerId,
    required NodeLocSessionScope scope,
    bool canModerate = false,
  }) async {
    _signedIn(scope);
    if (post.id <= 0) throw ArgumentError.value(post.id, 'post.id');
    if (viewerId <= 0 || scope.userId != viewerId) {
      throw StateError('恢复帖子账号与会话不匹配');
    }
    final canRestore = switch (post.deletedBy) {
      'author' => post.authorId == viewerId,
      'moderator' => canModerate,
      _ => false,
    };
    if (!post.deleted || !canRestore) {
      throw StateError('无权恢复此帖');
    }
    await transport.requestJson(
      'POST',
      'posts/${post.id}/restore',
      scope: scope,
      expectedStatus: 204,
    );
  }

  Future<NodeLocTopicPost> restore(
    NodeLocPostRevisions history,
    int number,
    NodeLocSessionScope scope,
  ) {
    _signedIn(scope);
    if (!history.canRestore ||
        !history.revisions.any((r) => r.number == number)) {
      throw StateError('无权恢复此修订');
    }
    return _writePost(
      'POST',
      'posts/${history.postId}/revisions/$number/restore',
      history.postId,
      scope,
    );
  }

  Future<NodeLocTopicPost> _writePost(
    String method,
    String path,
    int postId,
    NodeLocSessionScope scope, {
    Map<String, dynamic>? body,
  }) async {
    final response = await transport.requestJson(
      method,
      path,
      scope: scope,
      body: body,
      expectedStatus: 200,
    );
    try {
      if (response is! Map<String, dynamic>) {
        throw const FormatException('帖子响应格式无效');
      }
      final post = NodeLocTopicPost.fromJson(response['post']);
      if (post.id != postId) throw const FormatException('帖子响应身份不匹配');
      return post;
    } on FormatException catch (error) {
      throw NodeLocProtocolException(
        statusCode: 200,
        body: response.toString(),
        cause: error,
      );
    }
  }
}
