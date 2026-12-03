import 'nodeloc_node.dart';

/// 节点详情是后续发帖约束与权限的共同数据来源。
final class NodeLocNodeDetail {
  const NodeLocNodeDetail({
    required this.node,
    required this.posting,
    required this.rules,
    required this.permissions,
  });

  final NodeLocNode node;
  final NodeLocNodePosting? posting;

  /// null 表示服务端未提供规则，空列表表示返回了空规则。
  final List<NodeLocNodeRule>? rules;
  final NodeLocNodePermissions permissions;

  factory NodeLocNodeDetail.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['node'] is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 节点详情响应格式无效');
    }
    final posting = json['posting'];
    final rules = json['rules'];
    final permissions = json['permissions'];
    if ((posting != null && posting is! Map<String, dynamic>) ||
        (rules != null && rules is! List) ||
        (permissions != null && permissions is! Map<String, dynamic>)) {
      throw const FormatException('NodeLoc 节点规则或权限格式无效');
    }
    return NodeLocNodeDetail(
      node: NodeLocNode.fromJson(json['node'] as Map<String, dynamic>),
      posting: posting == null
          ? null
          : NodeLocNodePosting.fromJson(posting as Map<String, dynamic>),
      rules: rules == null
          ? null
          : List.unmodifiable((rules as List).map(NodeLocNodeRule.fromJson)),
      permissions: NodeLocNodePermissions.fromJson(
        permissions as Map<String, dynamic>? ?? const {},
      ),
    );
  }
}

final class NodeLocNodePosting {
  const NodeLocNodePosting({
    this.minTags,
    this.slowModeSeconds,
    this.tagOptions,
    this.tagsRestricted,
  });

  final int? minTags;
  final int? slowModeSeconds;
  final List<String>? tagOptions;
  final bool? tagsRestricted;

  factory NodeLocNodePosting.fromJson(Map<String, dynamic> json) {
    final minTags = json['min_tags'];
    final slowMode = json['slow_mode_seconds'];
    final tags = json['tag_options'];
    final restricted = json['tags_restricted'];
    if ((minTags != null && (minTags is! int || minTags < 0)) ||
        (slowMode != null && (slowMode is! int || slowMode < 0)) ||
        (tags != null &&
            (tags is! List || tags.any((tag) => tag is! String))) ||
        (restricted != null && restricted is! bool)) {
      throw const FormatException('NodeLoc 发帖约束格式无效');
    }
    return NodeLocNodePosting(
      minTags: minTags as int?,
      slowModeSeconds: slowMode as int?,
      tagOptions: tags == null ? null : List<String>.unmodifiable(tags as List),
      tagsRestricted: restricted as bool?,
    );
  }
}

final class NodeLocNodeRule {
  const NodeLocNodeRule({this.title, this.description});

  final String? title;
  final String? description;

  factory NodeLocNodeRule.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        (json['title'] != null && json['title'] is! String) ||
        (json['description'] != null && json['description'] is! String)) {
      throw const FormatException('NodeLoc 节点规则格式无效');
    }
    return NodeLocNodeRule(
      title: json['title'] as String?,
      description: json['description'] as String?,
    );
  }
}

/// 三态权限。只有 true 授权，null 表示服务端没有给出该项权限。
final class NodeLocNodePermissions {
  const NodeLocNodePermissions({this.createTopic, this.reply, this.moderate});

  final bool? createTopic;
  final bool? reply;
  final bool? moderate;

  factory NodeLocNodePermissions.fromJson(Map<String, dynamic> json) =>
      NodeLocNodePermissions(
        createTopic: _permission(json['create_topic']),
        reply: _permission(json['reply']),
        moderate: _permission(json['moderate']),
      );

  static bool? _permission(Object? value) {
    if (value != null && value is! bool) {
      throw const FormatException('NodeLoc 节点权限必须为布尔值');
    }
    return value as bool?;
  }
}
