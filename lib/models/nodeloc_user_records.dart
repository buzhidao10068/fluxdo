import '../utils/time_utils.dart';
import 'nodeloc_topic.dart';

enum NodeLocUserRecordKind { activity, posts, topics, voted }

/// 用户记录保留帖子与主题的独立身份，导航始终使用 topicId。
final class NodeLocUserRecord {
  const NodeLocUserRecord({
    required this.id,
    required this.topicId,
    required this.postNumber,
    required this.isTopic,
    required this.title,
    this.excerpt,
    this.nodeName,
    this.createdAt,
  });

  final int id;
  final int topicId;
  final int postNumber;
  final bool isTopic;
  final String title;
  final String? excerpt;
  final String? nodeName;
  final DateTime? createdAt;

  factory NodeLocUserRecord.fromJson(
    Map<String, dynamic> json, {
    required bool isTopic,
  }) {
    int positive(String key) {
      final value = json[key];
      if (value is! int || value <= 0) {
        throw FormatException('NodeLoc 用户记录缺少有效的 $key');
      }
      return value;
    }

    final title = json['topic_title'];
    if (title is! String) {
      throw const FormatException('NodeLoc 用户记录缺少主题标题');
    }
    String? text(String key) =>
        json[key] is String ? json[key] as String : null;
    return NodeLocUserRecord(
      id: positive('id'),
      topicId: positive('topic_id'),
      postNumber: positive('post_number'),
      isTopic: isTopic,
      title: title,
      excerpt: text('excerpt'),
      nodeName: text('node_name'),
      createdAt: TimeUtils.parseUtcTime(text('created_at')),
    );
  }

  factory NodeLocUserRecord.fromTopic(NodeLocTopic topic) => NodeLocUserRecord(
    id: topic.id,
    topicId: topic.id,
    postNumber: 1,
    isTopic: true,
    title: topic.title,
    excerpt: topic.excerpt,
    nodeName: topic.nodeName,
    createdAt: topic.createdAt,
  );
}

sealed class NodeLocUserRecordsPage {
  const NodeLocUserRecordsPage(this.items, {this.isPrivate = false});
  final List<NodeLocUserRecord> items;
  final bool isPrivate;

  factory NodeLocUserRecordsPage.fromJson(
    Object? raw,
    NodeLocUserRecordKind kind,
  ) {
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 用户记录响应格式无效');
    }
    final private = raw['private'];
    if (private != null && private is! bool) {
      throw const FormatException('NodeLoc 用户记录隐私状态无效');
    }
    final key = switch (kind) {
      NodeLocUserRecordKind.activity || NodeLocUserRecordKind.voted => 'items',
      NodeLocUserRecordKind.posts => 'posts',
      NodeLocUserRecordKind.topics => 'topics',
    };
    final entries = raw[key];
    if (private != true && entries is! List) {
      throw const FormatException('NodeLoc 用户记录列表无效');
    }
    final items = <NodeLocUserRecord>[];
    if (private != true) {
      for (final entry in entries as List) {
        if (entry is! Map<String, dynamic>) {
          throw const FormatException('NodeLoc 用户记录条目无效');
        }
        if (kind == NodeLocUserRecordKind.topics) {
          // 仅接受主题列表结构，不能把帖子的 id 当作主题 id。
          if (entry['title'] is! String) {
            throw const FormatException('NodeLoc 用户主题缺少标题');
          }
          items.add(NodeLocUserRecord.fromTopic(NodeLocTopic.fromJson(entry)));
        } else {
          final isTopic = entry['is_topic'];
          if (kind != NodeLocUserRecordKind.posts && isTopic is! bool) {
            throw const FormatException('NodeLoc 用户记录缺少类型');
          }
          items.add(
            NodeLocUserRecord.fromJson(
              entry,
              isTopic: kind != NodeLocUserRecordKind.posts && isTopic == true,
            ),
          );
        }
      }
    }
    switch (kind) {
      case NodeLocUserRecordKind.activity:
      case NodeLocUserRecordKind.voted:
        final next = raw['next_offset'];
        final total = raw['total'];
        if ((next != null && (next is! int || next < 0)) ||
            (total != null && (total is! int || total < 0))) {
          throw const FormatException('NodeLoc 用户记录偏移量无效');
        }
        return NodeLocUserOffsetPage(
          List.unmodifiable(items),
          nextOffset: private == true ? null : next as int?,
          total: total as int?,
          isPrivate: private == true,
        );
      case NodeLocUserRecordKind.posts:
      case NodeLocUserRecordKind.topics:
        final next = raw['next_cursor'];
        if (next != null && next is! String) {
          throw const FormatException('NodeLoc 用户记录游标无效');
        }
        return NodeLocUserCursorPage(
          List.unmodifiable(items),
          nextCursor:
              private == true || next == null || (next as String).trim().isEmpty
              ? null
              : next,
          isPrivate: private == true,
        );
    }
  }
}

final class NodeLocUserOffsetPage extends NodeLocUserRecordsPage {
  const NodeLocUserOffsetPage(
    super.items, {
    required this.nextOffset,
    this.total,
    super.isPrivate,
  });
  final int? nextOffset;
  final int? total;
}

final class NodeLocUserCursorPage extends NodeLocUserRecordsPage {
  const NodeLocUserCursorPage(
    super.items, {
    required this.nextCursor,
    super.isPrivate,
  });
  final String? nextCursor;
}
