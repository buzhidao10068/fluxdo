import '../utils/time_utils.dart';

enum NodeLocUserFollowKind { followers, following }

/// 保留原始时间作为游标，避免重新格式化损失精度或时区。
final class NodeLocFollowUser {
  const NodeLocFollowUser({
    required this.username,
    required this.since,
    required this.sinceCursor,
    this.avatarUrl,
  });

  final String username;
  final String? avatarUrl;
  final DateTime since;
  final String sinceCursor;

  factory NodeLocFollowUser.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 关注用户格式无效');
    }
    final username = json['username'];
    final cursor = json['since'];
    final since = cursor is String ? TimeUtils.parseUtcTime(cursor) : null;
    if (username is! String || username.trim().isEmpty || since == null) {
      throw const FormatException('NodeLoc 关注用户缺少身份或时间');
    }
    return NodeLocFollowUser(
      username: username,
      avatarUrl: json['avatar'] is String ? json['avatar'] as String : null,
      since: since,
      sinceCursor: cursor as String,
    );
  }
}

final class NodeLocUserFollowsPage {
  const NodeLocUserFollowsPage(this.users);

  final List<NodeLocFollowUser> users;

  factory NodeLocUserFollowsPage.fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['users'] is! List) {
      throw const FormatException('NodeLoc 关注列表响应格式无效');
    }
    return NodeLocUserFollowsPage(
      List.unmodifiable(
        (json['users'] as List).map(NodeLocFollowUser.fromJson),
      ),
    );
  }
}
