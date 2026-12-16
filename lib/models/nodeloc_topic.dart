import '../utils/time_utils.dart';
import 'topic.dart';

/// 主题关注独立于节点通知与标签关注，使用 API 的字符串等级。
enum NodeLocTopicFollowLevel {
  watching,
  tracking,
  normal,
  muted;

  static NodeLocTopicFollowLevel? parse(Object? value) {
    if (value == null) return null;
    for (final level in values) {
      if (level.name == value) return level;
    }
    throw const FormatException('NodeLoc 主题关注等级无效');
  }
}

/// NodeLoc 主题列表排序及对应的分页方式。
enum NodeLocTopicSort {
  activity,
  fresh,
  hot,
  rising;

  String? get queryValue => switch (this) {
    activity => null,
    fresh => 'fresh',
    hot => 'hot',
    rising => 'rising',
  };

  bool get usesOffset => switch (this) {
    activity || fresh => false,
    hot || rising => true,
  };

  // 热门与上升的窗口、排序规则确认后再开放页面选择和偏好恢复。
  static NodeLocTopicSort fromString(String? value) =>
      NodeLocTopicSort.values.firstWhere(
        (sort) => sort.name == value && !sort.usesOffset,
        orElse: () => NodeLocTopicSort.activity,
      );
}

/// NodeLoc 原生话题列表字段，节点身份保留 slug。
final class NodeLocTopic {
  const NodeLocTopic({
    required this.id,
    this.title = '',
    this.author,
    this.authorId,
    this.authorAvatar,
    this.nodeSlug,
    this.nodeName,
    this.replyCount = 0,
    this.views = 0,
    this.excerpt,
    this.createdAt,
    this.lastPostedAt,
    this.closed = false,
    this.pinned = false,
    this.tags = const [],
    this.unreadCount = 0,
    this.lastReadPostNumber,
    this.followLevel,
  });

  final int id;
  final String title;
  final String? author;
  final int? authorId;
  final String? authorAvatar;
  final String? nodeSlug;
  final String? nodeName;
  final int replyCount;
  final int views;
  final String? excerpt;
  final DateTime? createdAt;
  final DateTime? lastPostedAt;
  final bool closed;
  final bool pinned;
  final List<String> tags;
  final int unreadCount;
  final int? lastReadPostNumber;
  final NodeLocTopicFollowLevel? followLevel;

  factory NodeLocTopic.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! int || id <= 0) {
      throw const FormatException('NodeLoc 话题缺少有效的 id');
    }
    String? text(String key) =>
        json[key] is String ? json[key] as String : null;
    int count(String key) {
      final value = json[key];
      return value is int && value >= 0 ? value : 0;
    }

    final rawTags = json['tags'];
    return NodeLocTopic(
      id: id,
      title: text('title') ?? '',
      author: text('author'),
      authorId: json['author_id'] is int ? json['author_id'] as int : null,
      authorAvatar: text('author_avatar'),
      nodeSlug: text('node_slug'),
      nodeName: text('node_name'),
      replyCount: count('reply_count'),
      views: count('views'),
      excerpt: text('excerpt'),
      createdAt: TimeUtils.parseUtcTime(text('created_at')),
      lastPostedAt: TimeUtils.parseUtcTime(text('last_posted_at')),
      closed: json['closed'] == true,
      pinned: json['pinned'] == true,
      tags: rawTags is List
          ? List.unmodifiable(rawTags.whereType<String>())
          : const [],
      unreadCount: count('unread_count'),
      followLevel: NodeLocTopicFollowLevel.parse(json['notification_level']),
      lastReadPostNumber: json['last_read_post_number'] is int
          ? json['last_read_post_number'] as int
          : null,
    );
  }

  /// 仅提供既有卡片的显示数据。节点名称由卡片单独接收，数字分类为空。
  Topic toCardTopic() => Topic(
    id: id,
    title: title,
    slug: '',
    postsCount: replyCount + 1,
    replyCount: replyCount,
    views: views,
    likeCount: 0,
    categoryId: '',
    excerpt: excerpt,
    createdAt: createdAt,
    lastPostedAt: lastPostedAt ?? createdAt,
    lastPosterUsername: author,
    closed: closed,
    pinned: pinned,
    unread: unreadCount,
    lastReadPostNumber: lastReadPostNumber,
    tags: tags.map((name) => Tag(name: name)).toList(growable: false),
    posters: [
      TopicPoster(
        userId: authorId ?? 0,
        description: '',
        extras: '',
        user: TopicUser(
          id: authorId ?? 0,
          username: author ?? '',
          avatarTemplate: authorAvatar ?? '',
        ),
      ),
    ],
  );
}

final class NodeLocTopicPage {
  const NodeLocTopicPage({
    required this.topics,
    required this.nextCursor,
    this.nextOffset,
  });

  final List<NodeLocTopic> topics;
  final String? nextCursor;
  final int? nextOffset;

  factory NodeLocTopicPage.fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['topics'] is! List) {
      throw const FormatException('NodeLoc 话题列表响应格式无效');
    }
    final topics = <NodeLocTopic>[];
    for (final raw in json['topics'] as List) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('NodeLoc 话题响应格式无效');
      }
      topics.add(NodeLocTopic.fromJson(raw));
    }
    final cursor = json['next_cursor'];
    if (cursor != null && cursor is! String) {
      throw const FormatException('NodeLoc next_cursor 格式无效');
    }
    final offset = json['next_offset'];
    if (offset != null && (offset is! int || offset < 0)) {
      throw const FormatException('NodeLoc next_offset 格式无效');
    }
    return NodeLocTopicPage(
      topics: List.unmodifiable(topics),
      nextCursor: cursor as String?,
      nextOffset: offset as int?,
    );
  }
}
