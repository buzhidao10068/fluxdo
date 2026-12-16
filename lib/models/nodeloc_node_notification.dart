/// NodeLoc 节点通知使用独立的字符串等级，不复用分类订阅的整数值。
enum NodeLocNodeNotificationLevel { watching, tracking, normal, muted }

final class NodeLocNodeNotification {
  const NodeLocNodeNotification({required this.level, required this.muted});

  final NodeLocNodeNotificationLevel level;
  final bool muted;

  factory NodeLocNodeNotification.fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['muted'] is! bool) {
      throw const FormatException('NodeLoc 节点通知响应格式无效');
    }
    final level = NodeLocNodeNotificationLevel.values
        .where((value) => value.name == json['level'])
        .firstOrNull;
    if (level == null ||
        json['muted'] != (level == NodeLocNodeNotificationLevel.muted)) {
      throw const FormatException('NodeLoc 节点通知等级或屏蔽标记无效');
    }
    return NodeLocNodeNotification(level: level, muted: json['muted'] as bool);
  }
}
