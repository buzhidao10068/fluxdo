import '../utils/time_utils.dart';

final class NodeLocHistoryItem {
  const NodeLocHistoryItem({
    required this.id,
    required this.viewedAt,
    this.topicId,
    this.nodeSlug,
    this.title,
  });

  final int id;
  final DateTime viewedAt;
  final int? topicId;
  final String? nodeSlug;
  final String? title;

  factory NodeLocHistoryItem.fromJson(Object? json) {
    if (json case {'id': int id && > 0, 'viewed_at': String timestamp}) {
      final viewedAt = TimeUtils.parseUtcTime(timestamp);
      if (viewedAt == null) throw const FormatException('浏览时间无效');
      if (json
          case {
            'kind': 'topic',
            'state': 'ok',
            'topic_id': int topicId && > 0,
            'topic_title': String title,
          }
          when title.trim().isNotEmpty) {
        return NodeLocHistoryItem(
          id: id,
          viewedAt: viewedAt,
          topicId: topicId,
          title: title,
        );
      }
      if (json
          case {
            'kind': 'node',
            'state': 'ok',
            'node_slug': String slug,
            'node_name': String name,
          }
          when slug.trim().isNotEmpty && name.trim().isNotEmpty) {
        return NodeLocHistoryItem(
          id: id,
          viewedAt: viewedAt,
          nodeSlug: slug,
          title: name,
        );
      }
      return NodeLocHistoryItem(id: id, viewedAt: viewedAt);
    }
    throw const FormatException('浏览历史条目格式无效');
  }
}

final class NodeLocHistoryPageData {
  const NodeLocHistoryPageData({
    required this.items,
    required this.nextCursor,
    required this.paused,
    required this.retentionDays,
    required this.undoSeconds,
  });

  final List<NodeLocHistoryItem> items;
  final String? nextCursor;
  final bool paused;
  final int? retentionDays;
  final int? undoSeconds;

  factory NodeLocHistoryPageData.fromJson(Object? json) {
    if (json case {'items': List items}) {
      final cursor = json['next_cursor'];
      if (cursor != null && cursor is! String) {
        throw const FormatException('浏览历史游标无效');
      }
      final days = json['retention_days'];
      final seconds = json['undo_seconds'];
      return NodeLocHistoryPageData(
        items: List.unmodifiable(items.map(NodeLocHistoryItem.fromJson)),
        nextCursor: cursor is String && cursor.trim().isNotEmpty
            ? cursor
            : null,
        paused: json['paused'] == true,
        retentionDays: days is int && days > 0 ? days : null,
        undoSeconds: seconds is int && seconds > 0 ? seconds : null,
      );
    }
    throw const FormatException('浏览历史列表格式无效');
  }
}
