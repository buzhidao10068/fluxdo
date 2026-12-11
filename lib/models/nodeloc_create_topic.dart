/// NodeLoc 创建主题的结果。仅读取已确认的顶层字段，不猜测嵌套响应结构。
final class NodeLocCreateTopicResult {
  const NodeLocCreateTopicResult({required this.held, this.topicId});

  final bool held;
  final int? topicId;

  factory NodeLocCreateTopicResult.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 创建主题响应格式无效');
    }
    final held = json['held'];
    final topicId = json['topic_id'];
    if ((held != null && held is! bool) ||
        (topicId != null && (topicId is! int || topicId <= 0))) {
      throw const FormatException('NodeLoc 创建主题响应字段无效');
    }
    return NodeLocCreateTopicResult(
      held: held == true,
      topicId: topicId as int?,
    );
  }
}
