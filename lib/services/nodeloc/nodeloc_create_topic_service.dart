import '../../models/nodeloc_create_topic.dart';
import '../../models/nodeloc_node_detail.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocCreateTopicService {
  const NodeLocCreateTopicService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;

  Future<NodeLocCreateTopicResult> create({
    required String node,
    required String title,
    required String raw,
    required List<String> tags,
    required NodeLocNodeDetail detail,
    NodeLocSessionScope? scope,
  }) async {
    final activeSession = _transport.session;
    if (activeSession == null) throw StateError('创建主题需要登录');
    final capturedScope = scope ?? activeSession.scope;
    if (capturedScope.userId == null) throw StateError('创建主题需要登录');
    activeSession.requireCurrent(capturedScope);

    if (detail.node.slug != node) {
      throw ArgumentError.value(node, 'node', '节点详情与提交节点不一致');
    }
    if (detail.permissions.createTopic == false) {
      throw const NodeLocCreateTopicDeniedException();
    }
    final normalizedTags = tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet()
        .toList();
    final posting = detail.posting;
    final minimumTags = posting?.minTags ?? 0;
    if (normalizedTags.length < minimumTags) {
      throw NodeLocCreateTopicTagsException.minimum(minimumTags);
    }
    final options = posting?.tagOptions;
    if (posting?.tagsRestricted == true && options != null) {
      final invalid = normalizedTags.where((tag) => !options.contains(tag));
      if (invalid.isNotEmpty) {
        throw NodeLocCreateTopicTagsException.invalid(invalid.toList());
      }
    }

    final response = await _transport.requestJson(
      'POST',
      'topics',
      scope: capturedScope,
      expectedStatus: 201,
      body: {'node': node, 'title': title, 'raw': raw, 'tags': normalizedTags},
    );
    return NodeLocCreateTopicResult.fromJson(response);
  }
}

sealed class NodeLocCreateTopicException implements Exception {
  const NodeLocCreateTopicException();
}

final class NodeLocCreateTopicDeniedException
    extends NodeLocCreateTopicException {
  const NodeLocCreateTopicDeniedException();
}

final class NodeLocCreateTopicTagsException
    extends NodeLocCreateTopicException {
  const NodeLocCreateTopicTagsException.minimum(this.minimum)
    : invalidTags = const [];
  const NodeLocCreateTopicTagsException.invalid(this.invalidTags) : minimum = 0;

  final int minimum;
  final List<String> invalidTags;
}
