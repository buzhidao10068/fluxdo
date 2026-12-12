import 'nodeloc_topic_detail.dart';

final class NodeLocReplyResult {
  const NodeLocReplyResult({required this.held, this.post});

  final bool held;
  final NodeLocTopicPost? post;

  factory NodeLocReplyResult.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        (json['held'] != null && json['held'] is! bool)) {
      throw const FormatException('NodeLoc 回复响应格式无效');
    }
    final held = json['held'] as bool? ?? false;
    final postValue = json['post'];
    if (held) {
      return const NodeLocReplyResult(held: true);
    }
    if (postValue == null) {
      throw const FormatException('NodeLoc 回复响应缺少帖子');
    }
    return NodeLocReplyResult(
      held: false,
      post: NodeLocTopicPost.fromJson(postValue),
    );
  }
}
