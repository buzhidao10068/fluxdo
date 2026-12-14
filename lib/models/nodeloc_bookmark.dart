final class NodeLocBookmark {
  const NodeLocBookmark({
    required this.id,
    required this.postId,
    required this.topicId,
    required this.postNumber,
    required this.topicTitle,
    required this.author,
  });

  final int id;
  final int postId;
  final int topicId;
  final int postNumber;
  final String topicTitle;
  final String author;

  factory NodeLocBookmark.fromJson(Object? json) {
    if (json case {
      'id': int id && > 0,
      'post_id': int postId && > 0,
      'topic_id': int topicId && > 0,
      'post_number': int postNumber && > 0,
      'topic_title': String topicTitle,
      'author': String author,
    }) {
      return NodeLocBookmark(
        id: id,
        postId: postId,
        topicId: topicId,
        postNumber: postNumber,
        topicTitle: topicTitle,
        author: author,
      );
    }
    throw const FormatException('NodeLoc 收藏条目格式无效');
  }
}

final class NodeLocBookmarkPage {
  const NodeLocBookmarkPage(this.bookmarks, this.nextBefore);

  final List<NodeLocBookmark> bookmarks;
  final int? nextBefore;

  factory NodeLocBookmarkPage.fromJson(Object? json) {
    if (json case {'bookmarks': List items}) {
      final next = json['next_before'];
      if (next == null || next is int && next >= 0) {
        return NodeLocBookmarkPage(
          List.unmodifiable(items.map(NodeLocBookmark.fromJson)),
          next == 0 ? null : next as int?,
        );
      }
    }
    throw const FormatException('NodeLoc 收藏列表格式无效');
  }
}
