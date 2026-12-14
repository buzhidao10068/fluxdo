import 'nodeloc_topic.dart';
import 'nodeloc_display_title.dart';

/// NodeLoc 主题详情及已加载帖子，权限只对当前会话有效。
final class NodeLocTopicDetail {
  const NodeLocTopicDetail({
    required this.topic,
    required this.posts,
    required this.permissions,
    required this.nextAfter,
  });

  final NodeLocTopic topic;
  final List<NodeLocTopicPost> posts;
  final NodeLocTopicPermissions permissions;
  final int? nextAfter;

  NodeLocTopicDetail append(
    NodeLocTopicDetail page, {
    Map<int, bool> confirmedBookmarks = const {},
  }) {
    final postsById = {for (final post in posts) post.id: post};
    for (final post in page.posts) {
      final confirmed = confirmedBookmarks[post.id];
      postsById[post.id] = confirmed == null
          ? post
          : post.withBookmark(confirmed);
    }
    return NodeLocTopicDetail(
      topic: page.topic,
      posts: List.unmodifiable(
        postsById.values.toList()
          ..sort((left, right) => left.postNumber.compareTo(right.postNumber)),
      ),
      permissions: page.permissions,
      nextAfter: page.nextAfter,
    );
  }

  NodeLocTopicDetail appendReply(NodeLocTopicPost post) {
    final postsById = {for (final item in posts) item.id: item}
      ..[post.id] = post;
    return NodeLocTopicDetail(
      topic: topic,
      posts: List.unmodifiable(
        postsById.values.toList()
          ..sort((left, right) => left.postNumber.compareTo(right.postNumber)),
      ),
      permissions: permissions,
      nextAfter: nextAfter,
    );
  }

  factory NodeLocTopicDetail.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['topic'] is! Map<String, dynamic> ||
        json['posts'] is! List) {
      throw const FormatException('NodeLoc 主题详情响应格式无效');
    }
    final permissions = json['permissions'];
    final nextAfter = json['next_after'];
    if ((permissions != null && permissions is! Map<String, dynamic>) ||
        (nextAfter != null && (nextAfter is! int || nextAfter < 0))) {
      throw const FormatException('NodeLoc 主题权限或 next_after 格式无效');
    }
    final posts = <NodeLocTopicPost>[];
    for (final post in json['posts'] as List) {
      posts.add(NodeLocTopicPost.fromJson(post));
    }
    return NodeLocTopicDetail(
      topic: NodeLocTopic.fromJson(json['topic'] as Map<String, dynamic>),
      posts: List.unmodifiable(posts),
      permissions: NodeLocTopicPermissions.fromJson(
        permissions as Map<String, dynamic>? ?? const {},
      ),
      nextAfter: nextAfter as int?,
    );
  }
}

final class NodeLocTopicPost {
  const NodeLocTopicPost({
    required this.id,
    required this.postNumber,
    required this.html,
    this.viewerBookmarked,
    this.replyToPostNumber,
    this.author,
    this.authorTitle,
    this.authorTitleStyle,
    this.authorTitleSource,
  });

  final int id;
  final int postNumber;
  final String html;
  final bool? viewerBookmarked;
  final int? replyToPostNumber;
  final String? author;
  final String? authorTitle;
  final NodeLocTitleStyle? authorTitleStyle;
  final String? authorTitleSource;

  NodeLocTopicPost withBookmark(bool bookmarked) => NodeLocTopicPost(
    id: id,
    postNumber: postNumber,
    html: html,
    viewerBookmarked: bookmarked,
    replyToPostNumber: replyToPostNumber,
    author: author,
    authorTitle: authorTitle,
    authorTitleStyle: authorTitleStyle,
    authorTitleSource: authorTitleSource,
  );

  NodeLocDisplayTitle get displayTitle => NodeLocDisplayTitle(
    text: authorTitle,
    source: authorTitleSource,
    style: authorTitleStyle,
  );

  factory NodeLocTopicPost.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['id'] is! int ||
        (json['id'] as int) <= 0 ||
        json['post_number'] is! int ||
        (json['post_number'] as int) <= 0 ||
        json['html'] is! String ||
        (json['author'] != null && json['author'] is! String) ||
        (json['author_title'] != null && json['author_title'] is! String)) {
      throw const FormatException('NodeLoc 帖子详情格式无效');
    }
    return NodeLocTopicPost(
      id: json['id'] as int,
      postNumber: json['post_number'] as int,
      html: json['html'] as String,
      viewerBookmarked: json['viewer_bookmarked'] is bool
          ? json['viewer_bookmarked'] as bool
          : null,
      replyToPostNumber:
          json['reply_to_post_number'] is int &&
              (json['reply_to_post_number'] as int) > 0
          ? json['reply_to_post_number'] as int
          : null,
      author: json['author'] as String?,
      authorTitle: json['author_title'] as String?,
      authorTitleStyle: NodeLocTitleStyle.fromJson(json['author_title_style']),
      authorTitleSource: json['author_title_source'] is String
          ? json['author_title_source'] as String
          : null,
    );
  }
}

/// null 表示响应没有提供对应权限。
final class NodeLocTopicPermissions {
  const NodeLocTopicPermissions({this.reply, this.moderate});

  final bool? reply;
  final bool? moderate;

  bool get canReply => reply == true;
  bool get canModerate => moderate == true;

  factory NodeLocTopicPermissions.fromJson(Map<String, dynamic> json) {
    final reply = json['reply'];
    final moderate = json['moderate'];
    if ((reply != null && reply is! bool) ||
        (moderate != null && moderate is! bool)) {
      throw const FormatException('NodeLoc 主题权限必须为布尔值');
    }
    return NodeLocTopicPermissions(
      reply: reply as bool?,
      moderate: moderate as bool?,
    );
  }
}
