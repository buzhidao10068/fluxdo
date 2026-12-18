import 'nodeloc_topic.dart';
import 'nodeloc_display_title.dart';

/// NodeLoc 主题详情及已加载帖子，权限只对当前会话有效。
final class NodeLocTopicDetail {
  const NodeLocTopicDetail({
    required this.topic,
    required this.posts,
    required this.permissions,
    required this.nextAfter,
    this.answer,
  });

  final NodeLocTopic topic;
  final List<NodeLocTopicPost> posts;
  final NodeLocTopicPermissions permissions;
  final int? nextAfter;
  final NodeLocAnswer? answer;

  NodeLocTopicDetail withTopic(NodeLocTopic topic) => NodeLocTopicDetail(
    topic: topic,
    posts: posts,
    permissions: permissions,
    nextAfter: nextAfter,
    answer: answer,
  );

  NodeLocTopicDetail withAnswer(NodeLocAnswer answer) => NodeLocTopicDetail(
    topic: topic,
    posts: posts,
    permissions: permissions,
    nextAfter: nextAfter,
    answer: answer,
  );

  NodeLocTopicDetail append(
    NodeLocTopicDetail page, {
    Map<int, bool> confirmedBookmarks = const {},
    Map<int, NodeLocPostVote> confirmedVotes = const {},
  }) {
    final postsById = {for (final post in posts) post.id: post};
    for (final post in page.posts) {
      final bookmark = confirmedBookmarks[post.id];
      final vote = confirmedVotes[post.id];
      postsById[post.id] = bookmark == null && vote == null
          ? post
          : post.withViewerState(bookmarked: bookmark, vote: vote);
    }
    return NodeLocTopicDetail(
      topic: page.topic,
      posts: List.unmodifiable(
        postsById.values.toList()
          ..sort((left, right) => left.postNumber.compareTo(right.postNumber)),
      ),
      permissions: page.permissions,
      nextAfter: page.nextAfter,
      answer: page.answer,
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
      answer: answer,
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
    final topic = json['topic'] as Map<String, dynamic>;
    return NodeLocTopicDetail(
      topic: NodeLocTopic.fromJson(topic),
      answer: NodeLocAnswer.parse(topic),
      posts: List.unmodifiable(posts),
      permissions: NodeLocTopicPermissions.fromJson(
        permissions as Map<String, dynamic>? ?? const {},
      ),
      nextAfter: nextAfter as int?,
    );
  }
}

final class NodeLocAnswer {
  const NodeLocAnswer(this.canAccept, {this.postId, this.postNumber});

  final bool canAccept;
  final int? postId;
  final int? postNumber;

  bool get hasAnswer => postId != null;

  bool matches(NodeLocTopicPost post) =>
      postId == post.id && postNumber == post.postNumber;

  static NodeLocAnswer? parse(Map<String, dynamic> topic) {
    if (!topic.containsKey('accepted_answer')) return null;
    final allowed = topic['can_accept'] == true;
    final answer = topic['accepted_answer'];
    if (answer == null) return NodeLocAnswer(allowed);
    if (answer case {'post_id': int id, 'post_number': int number}
        when id > 0 && number > 1) {
      return NodeLocAnswer(allowed, postId: id, postNumber: number);
    }
    return null;
  }
}

typedef NodeLocPostVote = ({int upvotes, int downvotes, int viewerVote});
typedef NodeLocVoteReputation = ({bool counted, String? reason});

enum NodeLocVoteDirection {
  up(1),
  down(-1);

  const NodeLocVoteDirection(this.value);

  final int value;

  static bool supports(int? value) =>
      value == 0 || values.any((direction) => direction.value == value);
}

NodeLocPostVote? parseNodeLocPostVote(Object? json) {
  if (json
      case {
        'upvotes': int upvotes,
        'downvotes': int downvotes,
        'viewer_vote': int viewerVote,
      }
      when upvotes >= 0 && downvotes >= 0) {
    return (upvotes: upvotes, downvotes: downvotes, viewerVote: viewerVote);
  }
  return null;
}

final class NodeLocTopicPost {
  const NodeLocTopicPost({
    required this.id,
    required this.postNumber,
    required this.html,
    this.answerCandidate = false,
    this.pollActionable = false,
    this.viewerBookmarked,
    this.vote,
    this.replyToPostNumber,
    this.authorId,
    this.author,
    this.authorBlocked = false,
    this.authorTitle,
    this.authorTitleStyle,
    this.authorTitleSource,
    this.canEdit = false,
    this.canDelete = false,
    this.canReport = false,
    this.deleted = false,
    this.deletedBy,
  });

  final int id;
  final int postNumber;
  final String html;
  final bool answerCandidate;
  final bool pollActionable;
  final bool? viewerBookmarked;
  final NodeLocPostVote? vote;
  final int? replyToPostNumber;
  final int? authorId;
  final String? author;
  final bool authorBlocked;
  final String? authorTitle;
  final NodeLocTitleStyle? authorTitleStyle;
  final String? authorTitleSource;
  final bool canEdit;
  final bool canDelete;
  final bool canReport;
  final bool deleted;
  final String? deletedBy;

  NodeLocTopicPost withViewerState({bool? bookmarked, NodeLocPostVote? vote}) =>
      NodeLocTopicPost(
        id: id,
        postNumber: postNumber,
        html: html,
        answerCandidate: answerCandidate,
        pollActionable: pollActionable,
        viewerBookmarked: bookmarked ?? viewerBookmarked,
        vote: this.vote == null ? null : vote ?? this.vote,
        replyToPostNumber: replyToPostNumber,
        authorId: authorId,
        author: author,
        authorBlocked: authorBlocked,
        authorTitle: authorTitle,
        authorTitleStyle: authorTitleStyle,
        authorTitleSource: authorTitleSource,
        canEdit: canEdit,
        canDelete: canDelete,
        canReport: canReport,
        deleted: deleted,
        deletedBy: deletedBy,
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
    final actionable =
        json['kind'] == 'post' &&
        json['deleted'] != true &&
        json['hidden'] != true &&
        json['locked'] != true;
    final showVote =
        actionable &&
        (!json.containsKey('can_vote') || json['can_vote'] == true);
    return NodeLocTopicPost(
      id: json['id'] as int,
      postNumber: json['post_number'] as int,
      html: json['html'] as String,
      canEdit: json['can_edit'] == true,
      canDelete: json['can_delete'] == true,
      canReport: json['can_report'] == true,
      deleted: json['deleted'] == true,
      deletedBy: json['deleted_by'] is String
          ? json['deleted_by'] as String
          : null,
      pollActionable: actionable,
      answerCandidate:
          actionable &&
          (json['post_number'] as int) > 1 &&
          (!json.containsKey('can_accept') || json['can_accept'] == true),
      vote: showVote ? parseNodeLocPostVote(json) : null,
      viewerBookmarked: json['viewer_bookmarked'] is bool
          ? json['viewer_bookmarked'] as bool
          : null,
      replyToPostNumber:
          json['reply_to_post_number'] is int &&
              (json['reply_to_post_number'] as int) > 0
          ? json['reply_to_post_number'] as int
          : null,
      authorId: json['author_id'] is int ? json['author_id'] as int : null,
      author: json['author'] as String?,
      authorBlocked: json['author_blocked'] == true,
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
  const NodeLocTopicPermissions({
    this.reply,
    this.moderate,
    this.allowVoteRequest = false,
  });

  final bool? reply;
  final bool? moderate;
  final bool allowVoteRequest;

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
      allowVoteRequest: json.containsKey('vote')
          ? json['vote'] == true
          : reply is bool && moderate is bool,
    );
  }
}
