import '../utils/time_utils.dart';

/// 保留站点组名的大小写，权限不从旧 Discourse 字段推断。
final class NodeLocGroup {
  NodeLocGroup.fromJson(Map<String, dynamic> json)
    : name = _requiredName(json['name']),
      displayName = _text(json['display_name']) ?? _text(json['label']),
      description = _text(json['description']) ?? _text(json['about']),
      memberCount = switch (json['member_count']) {
        int count when count >= 0 => count,
        _ => null,
      },
      joinPolicy = _text(json['join_policy']),
      visibility = _text(json['visibility']),
      managed = json['managed'] == true,
      member = _membershipFlag(json['mine'], 'member'),
      pending = _membershipFlag(json['mine'], 'pending');

  final String name;
  final String? displayName;
  final String? description;
  final int? memberCount;
  final String? joinPolicy;
  final String? visibility;
  final bool managed;
  final bool member;
  final bool pending;

  String get label => displayName ?? name;

  static List<NodeLocGroup> listFromJson(Object? json) {
    final envelope = _object(json);
    final values = envelope['groups'];
    if (values is! List) throw const FormatException('用户组列表格式无效');
    final groups = <String, NodeLocGroup>{};
    for (final value in values) {
      final group = NodeLocGroup.fromJson(_object(value));
      groups[group.name] = group;
    }
    return List.unmodifiable(groups.values);
  }

  static NodeLocGroup detailFromJson(Object? json) =>
      NodeLocGroup.fromJson(_object(_object(json)['group']));
}

final class NodeLocGroupMember {
  NodeLocGroupMember.fromJson(Map<String, dynamic> json)
    : username = _requiredName(json['username']),
      name = _text(json['name']),
      avatarUrl = _text(json['avatar_url']),
      owner = json['owner'] == true,
      joinedAt = TimeUtils.parseUtcTime(_text(json['joined_at']));

  final String username;
  final String? name;
  final String? avatarUrl;
  final bool owner;
  final DateTime? joinedAt;
}

final class NodeLocGroupMembersPage {
  const NodeLocGroupMembersPage({
    required this.members,
    required this.page,
    required this.more,
  });

  final List<NodeLocGroupMember> members;
  final int page;
  final bool more;

  factory NodeLocGroupMembersPage.fromJson(Object? value) {
    final json = _object(value);
    final members = json['members'];
    final page = json['page'];
    final more = json['more'];
    if (members is! List || page is! int || page < 1 || more is! bool) {
      throw const FormatException('用户组成员分页格式无效');
    }
    return NodeLocGroupMembersPage(
      members: List.unmodifiable(
        members.map((member) => NodeLocGroupMember.fromJson(_object(member))),
      ),
      page: page,
      more: more,
    );
  }
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('用户组响应格式无效');
  }
  return value;
}

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

bool _membershipFlag(Object? value, String field) {
  if (value == null) return false;
  return _object(value)[field] == true;
}

String _requiredName(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('用户组响应缺少名称');
  }
  return value;
}
