/// 标签名称原样用于主题筛选，计数缺失时不推断为零。
final class NodeLocTag {
  const NodeLocTag({required this.name, this.topicCount});

  final String name;
  final int? topicCount;

  factory NodeLocTag.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    if (name is! String || name.isEmpty) {
      throw const FormatException('NodeLoc 标签缺少有效的名称');
    }
    final count = json['topic_count'];
    return NodeLocTag(
      name: name,
      topicCount: count is int && count >= 0 ? count : null,
    );
  }

  static List<NodeLocTag> listFromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['tags'] is! List) {
      throw const FormatException('NodeLoc 标签列表响应格式无效');
    }
    final tags = <String, NodeLocTag>{};
    for (final raw in json['tags'] as List) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('NodeLoc 标签响应格式无效');
      }
      final tag = NodeLocTag.fromJson(raw);
      tags[tag.name] = tag;
    }
    return List.unmodifiable(tags.values);
  }
}
