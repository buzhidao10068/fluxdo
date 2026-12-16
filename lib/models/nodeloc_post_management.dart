import 'dart:convert';

import '../utils/time_utils.dart';

/// Markdown 与帖子详情的 HTML 分开保存；主题元数据只用于首帖编辑。
final class NodeLocPostRaw {
  NodeLocPostRaw(this.raw, this.topic);

  final String raw;
  final Map<String, dynamic>? topic;

  factory NodeLocPostRaw.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['raw'] is! String ||
        (json['topic'] != null && json['topic'] is! Map<String, dynamic>)) {
      throw const FormatException('NodeLoc 原文格式无效');
    }
    final topic = json['topic'] as Map<String, dynamic>?;
    if (topic != null &&
        topic.containsKey('title') &&
        topic['title'] is! String) {
      throw const FormatException('NodeLoc 主题标题格式无效');
    }
    return NodeLocPostRaw(
      json['raw'] as String,
      json['topic'] == null
          ? null
          : Map.unmodifiable(json['topic'] as Map<String, dynamic>),
    );
  }
}

/// 仅暴露 PATCH 契约支持的字段，不把读取响应整包回传。
final class NodeLocPostEdit {
  const NodeLocPostEdit({
    required this.raw,
    this.title,
    this.tags,
    this.node,
    this.minTrustLevel,
    this.loginOnly,
    this.reason,
  });

  final String raw;
  final String? title;
  final List<String>? tags;
  final String? node;
  final int? minTrustLevel;
  final bool? loginOnly;
  final String? reason;

  Map<String, dynamic> changesFrom(
    NodeLocPostRaw before, {
    required bool firstPost,
  }) {
    if (raw.trim().isEmpty) throw ArgumentError('正文不能为空');
    final changes = <String, dynamic>{if (raw != before.raw) 'raw': raw};
    final topic = before.topic;
    final proposed = <String, dynamic>{
      'title': ?title,
      'tags': ?tags,
      'node': ?node,
      'min_trust_level': ?minTrustLevel,
      'login_only': ?loginOnly,
    };
    if (!firstPost && proposed.isNotEmpty) throw ArgumentError('回复不能修改主题字段');
    for (final entry in proposed.entries) {
      if (topic == null || !topic.containsKey(entry.key)) {
        throw ArgumentError('尚未读取主题字段 ${entry.key}');
      }
      if (jsonEncode(entry.value) != jsonEncode(topic[entry.key])) {
        changes[entry.key] = entry.value;
      }
    }
    if (changes.isNotEmpty && reason?.trim().isNotEmpty == true) {
      changes['reason'] = reason;
    }
    return changes;
  }
}

final class NodeLocRevisionChange {
  const NodeLocRevisionChange(this.before, this.after);
  final Object? before;
  final Object? after;

  factory NodeLocRevisionChange.fromJson(Object? json) {
    if (json is! List || json.length != 2) {
      throw const FormatException('NodeLoc 修订变化必须为前后值');
    }
    return NodeLocRevisionChange(json[0], json[1]);
  }
}

final class NodeLocPostRevision {
  const NodeLocPostRevision({
    required this.number,
    required this.editor,
    required this.changes,
    this.reason,
    this.createdAt,
  });
  final int number;
  final String editor;
  final String? reason;
  final DateTime? createdAt;
  final Map<String, NodeLocRevisionChange> changes;

  factory NodeLocPostRevision.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['number'] is! int ||
        (json['number'] as int) < 1 ||
        json['editor'] is! String ||
        (json['created_at'] != null && json['created_at'] is! String) ||
        (json['changes'] != null && json['changes'] is! Map<String, dynamic>)) {
      throw const FormatException('NodeLoc 修订格式无效');
    }
    final changes = <String, NodeLocRevisionChange>{
      for (final entry
          in (json['changes'] as Map<String, dynamic>? ?? {}).entries)
        entry.key: NodeLocRevisionChange.fromJson(entry.value),
    };
    // 顶层的成对数组同样表示字段变化，优先保留 changes 中的数据。
    for (final entry in json.entries) {
      if (!changes.containsKey(entry.key) && entry.value is List) {
        changes[entry.key] = NodeLocRevisionChange.fromJson(entry.value);
      }
    }
    return NodeLocPostRevision(
      number: json['number'] as int,
      editor: json['editor'] as String,
      reason: json['reason'] is String ? json['reason'] as String : null,
      createdAt: TimeUtils.parseUtcTime(json['created_at'] as String?),
      changes: Map.unmodifiable(changes),
    );
  }
}

final class NodeLocPostRevisions {
  const NodeLocPostRevisions({
    required this.postId,
    required this.canRestore,
    required this.revisions,
  });
  final int postId;
  final bool canRestore;
  final List<NodeLocPostRevision> revisions;

  factory NodeLocPostRevisions.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['post_id'] is! int ||
        json['revisions'] is! List) {
      throw const FormatException('NodeLoc 修订记录格式无效');
    }
    return NodeLocPostRevisions(
      postId: json['post_id'] as int,
      canRestore: json['can_restore'] == true,
      revisions: List.unmodifiable(
        (json['revisions'] as List).map(NodeLocPostRevision.fromJson),
      ),
    );
  }
}
