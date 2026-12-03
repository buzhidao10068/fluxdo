/// NodeLoc 节点目录中的公开节点。
final class NodeLocNode {
  const NodeLocNode({
    required this.id,
    required this.slug,
    required this.name,
    this.parentId,
    this.visibility,
    this.joined,
    this.description,
  });

  final int id;
  final int? parentId;
  final String slug;
  final String name;
  final String? visibility;
  final bool? joined;
  final String? description;

  factory NodeLocNode.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final parentId = json['parent_id'];
    final slug = json['slug'];
    final name = json['name'];
    if (id is! int ||
        id <= 0 ||
        (parentId != null && parentId is! int) ||
        slug is! String ||
        slug.isEmpty ||
        name is! String ||
        name.isEmpty) {
      throw const FormatException('NodeLoc 节点缺少有效的 id、slug 或 name');
    }
    return NodeLocNode(
      id: id,
      parentId: parentId as int?,
      slug: slug,
      name: name,
      visibility: json['visibility'] is String
          ? json['visibility'] as String
          : null,
      joined: json['joined'] is bool ? json['joined'] as bool : null,
      description: json['description'] is String
          ? json['description'] as String
          : null,
    );
  }
}

final class NodeLocNodePage {
  const NodeLocNodePage({required this.nodes, required this.nextCursor});

  final List<NodeLocNode> nodes;
  final String? nextCursor;

  factory NodeLocNodePage.fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['nodes'] is! List) {
      throw const FormatException('NodeLoc 节点列表响应格式无效');
    }
    final rawNodes = json['nodes'] as List;
    final nodes = <NodeLocNode>[];
    for (final rawNode in rawNodes) {
      if (rawNode is! Map<String, dynamic>) {
        throw const FormatException('NodeLoc 节点响应格式无效');
      }
      nodes.add(NodeLocNode.fromJson(rawNode));
    }
    final cursor = json['next_cursor'];
    if (cursor != null && cursor is! String) {
      throw const FormatException('NodeLoc next_cursor 格式无效');
    }
    return NodeLocNodePage(
      nodes: List.unmodifiable(nodes),
      nextCursor: cursor as String?,
    );
  }
}
