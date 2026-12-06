import '../utils/time_utils.dart';

/// 通知接口支持的筛选值；全部通知不发送 filter 参数。
enum NodeLocNotificationFilter {
  all,
  unread,
  reply,
  mention,
  vote,
  follow,
  points,
  system,
  moderation;

  String? get queryValue => this == all ? null : name;
}

final class NodeLocNotification {
  const NodeLocNotification({
    required this.id,
    required this.kind,
    this.actor,
    this.actorCount = 1,
    this.actorAvatar,
    this.followingActor,
    this.topicId,
    this.topicTitle,
    this.postNumber,
    this.postId,
    this.read,
    this.createdAt,
    this.data = const {},
  });

  final int id;
  final String kind;
  final String? actor;
  final int actorCount;
  final String? actorAvatar;
  final bool? followingActor;
  final int? topicId;
  final String? topicTitle;
  final int? postNumber;
  final int? postId;
  final bool? read;
  final DateTime? createdAt;
  final Map<String, dynamic> data;

  String? get excerpt => _text(data['excerpt']);

  factory NodeLocNotification.fromJson(Map<String, dynamic> json) {
    final id = _positiveInt(json['id']);
    if (id == null) throw const FormatException('NodeLoc 通知缺少有效 id');
    return NodeLocNotification(
      id: id,
      kind: _text(json['kind']) ?? '',
      actor: _text(json['actor']),
      actorCount: _positiveInt(json['actor_count']) ?? 1,
      actorAvatar: _text(json['actor_avatar']),
      followingActor: json['following_actor'] is bool
          ? json['following_actor'] as bool
          : null,
      topicId: _positiveInt(json['topic_id']),
      topicTitle: _text(json['topic_title']),
      postNumber: _positiveInt(json['post_number']),
      postId: _positiveInt(json['post_id']),
      read: json['read'] is bool ? json['read'] as bool : null,
      createdAt: TimeUtils.parseUtcTime(_text(json['created_at'])),
      data: json['data'] is Map<String, dynamic>
          ? Map.unmodifiable(json['data'] as Map<String, dynamic>)
          : const {},
    );
  }
}

final class NodeLocNotificationsPageData {
  const NodeLocNotificationsPageData({
    required this.notifications,
    required this.unread,
    this.nextBefore,
  });

  final List<NodeLocNotification> notifications;

  /// 全账号未读数，与当前筛选或本页条数无关。
  final int unread;

  /// 保留服务端的整数或字符串游标，不作数值运算或格式转换。
  final Object? nextBefore;

  factory NodeLocNotificationsPageData.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['notifications'] is! List ||
        json['unread'] is! int ||
        (json['unread'] as int) < 0) {
      throw const FormatException('NodeLoc 通知列表响应格式无效');
    }
    final notifications = <NodeLocNotification>[];
    for (final raw in json['notifications'] as List) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('NodeLoc 通知条目格式无效');
      }
      notifications.add(NodeLocNotification.fromJson(raw));
    }
    final next = json['next_before'];
    return NodeLocNotificationsPageData(
      notifications: List.unmodifiable(notifications),
      unread: json['unread'] as int,
      nextBefore:
          (next is int && next > 0) ||
              (next is String && next.trim().isNotEmpty)
          ? next
          : null,
    );
  }
}

int? _positiveInt(Object? value) => value is int && value > 0 ? value : null;
String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
