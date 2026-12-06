enum NodeLocSearchType { all, topics, posts, users, nodes, tags }

/// 搜索与建议共用的展示投影；导航只使用服务端返回的标识。
final class NodeLocSearchHit {
  const NodeLocSearchHit({
    required this.type,
    required this.key,
    required this.title,
    this.subtitle,
    this.topicId,
    this.postNumber,
    this.nodeSlug,
    this.tagName,
    this.username,
  });

  final NodeLocSearchType type;
  final String key;
  final String title;
  final String? subtitle;
  final int? topicId;
  final int? postNumber;
  final String? nodeSlug;
  final String? tagName;
  final String? username;

  factory NodeLocSearchHit.fromJson(
    NodeLocSearchType type,
    Map<String, dynamic> json,
  ) {
    switch (type) {
      case NodeLocSearchType.topics:
      case NodeLocSearchType.posts:
        final id = _positiveInt(json, 'id');
        final isPost = type == NodeLocSearchType.posts;
        final topicId = isPost ? _positiveInt(json, 'topic_id') : id;
        final nestedNode = json['node'];
        return NodeLocSearchHit(
          type: type,
          key: '${type.name}:$id',
          title: _text(json[isPost ? 'topic_title' : 'title']) ?? '#$topicId',
          subtitle: _text(json['excerpt']),
          topicId: topicId,
          postNumber: isPost ? _positiveInt(json, 'post_number') : null,
          nodeSlug:
              _text(json['node_slug']) ??
              (nestedNode is Map<String, dynamic>
                  ? _text(nestedNode['slug'])
                  : null),
        );
      case NodeLocSearchType.users:
        final username = _requiredText(json, 'username');
        return NodeLocSearchHit(
          type: type,
          key: '${type.name}:$username',
          title: _text(json['name']) ?? username,
          subtitle: '@$username',
          username: username,
        );
      case NodeLocSearchType.nodes:
        final slug = _requiredText(json, 'slug');
        return NodeLocSearchHit(
          type: type,
          key: '${type.name}:$slug',
          title: _text(json['name']) ?? slug,
          subtitle: _text(json['description']),
          nodeSlug: slug,
        );
      case NodeLocSearchType.tags:
        final name = _requiredText(json, 'name');
        return NodeLocSearchHit(
          type: type,
          key: '${type.name}:$name',
          title: _text(json['label']) ?? name,
          tagName: name,
        );
      case NodeLocSearchType.all:
        throw const FormatException('all 不是搜索结果类型');
    }
  }
}

final class NodeLocSearchResultPage {
  const NodeLocSearchResultPage({required this.groups, this.nextPage});

  final Map<NodeLocSearchType, List<NodeLocSearchHit>> groups;
  final int? nextPage;

  factory NodeLocSearchResultPage.fromJson(
    Object? value, {
    required NodeLocSearchType type,
    required int page,
  }) {
    final json = _object(value);
    final next = json['next_page'];
    return NodeLocSearchResultPage(
      groups: _groups(json, type: type),
      nextPage:
          type != NodeLocSearchType.all &&
              json['has_more'] == true &&
              next is int &&
              next > page &&
              next <= 10
          ? next
          : null,
    );
  }
}

final class NodeLocSearchSuggestions {
  const NodeLocSearchSuggestions({required this.queries, required this.groups});

  final List<String> queries;
  final Map<NodeLocSearchType, List<NodeLocSearchHit>> groups;

  factory NodeLocSearchSuggestions.fromJson(Object? value) {
    final json = _object(value);
    final queries = json['queries'];
    if (queries != null && queries is! List) {
      throw const FormatException('搜索建议 queries 必须为数组');
    }
    return NodeLocSearchSuggestions(
      queries: List.unmodifiable(
        (queries as List? ?? const [])
            .whereType<String>()
            .where((query) => query.trim().isNotEmpty)
            .toSet(),
      ),
      groups: _groups(json, suggestions: true),
    );
  }
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('搜索响应必须为对象');
  }
  return value;
}

Map<NodeLocSearchType, List<NodeLocSearchHit>> _groups(
  Map<String, dynamic> json, {
  NodeLocSearchType type = NodeLocSearchType.all,
  bool suggestions = false,
}) {
  final groups = <NodeLocSearchType, List<NodeLocSearchHit>>{};
  for (final category in NodeLocSearchType.values) {
    if (category == NodeLocSearchType.all ||
        (suggestions && category == NodeLocSearchType.posts) ||
        (type != NodeLocSearchType.all && category != type)) {
      continue;
    }
    final items = json[category.name];
    if (items != null && items is! List) {
      throw FormatException('${category.name} 必须为数组');
    }
    final unique = <String, NodeLocSearchHit>{};
    for (final item in items as List? ?? const []) {
      final hit = NodeLocSearchHit.fromJson(category, _object(item));
      unique[hit.key] = hit;
    }
    groups[category] = List.unmodifiable(unique.values);
  }
  return Map.unmodifiable(groups);
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

String _requiredText(Map<String, dynamic> json, String field) =>
    _text(json[field]) ?? (throw FormatException('搜索结果缺少 $field'));

int _positiveInt(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is! int || value <= 0) {
    throw FormatException('搜索结果 $field 必须为正整数');
  }
  return value;
}
