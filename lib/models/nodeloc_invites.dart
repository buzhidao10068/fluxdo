/// 未确认的邀请字段保留原始 JSON，不套用旧 Discourse 模型。
final class NodeLocInvites {
  NodeLocInvites._(this.raw, this.items);
  final Map<String, dynamic> raw;
  final List<NodeLocInvite> items;

  factory NodeLocInvites.fromJson(Object? value) {
    final raw = _object(value);
    final values = raw['invites'];
    if (values is! List) throw const FormatException('NodeLoc 邀请列表无效');
    return NodeLocInvites._(
      raw,
      List.unmodifiable(values.map(NodeLocInvite.fromJson)),
    );
  }
}

final class NodeLocInvite {
  NodeLocInvite._(this.raw);
  final Map<String, dynamic> raw;

  String? get code => raw['code'] as String?;
  int? get nodeId => raw['node_id'] as int?;
  int? get maxUses => raw['max_uses'] as int?;
  bool get hasMaxUses => raw.containsKey('max_uses');
  int? get useCount => raw['use_count'] as int?;
  String? get expiresAt => raw['expires_at'] as String?;
  bool get hasExpiry => raw.containsKey('expires_at');
  String? get createdAt => raw['created_at'] as String?;
  bool? get personal => raw['personal'] as bool?;
  bool? get requiresReview => raw['requires_review'] as bool?;
  bool? get revoked => raw['revoked'] as bool?;

  factory NodeLocInvite.fromJson(Object? value) {
    final raw = _object(value);
    _optionalString(raw, 'code');
    _optionalInt(raw, 'node_id');
    _optionalInt(raw, 'max_uses', minimum: 1);
    _optionalInt(raw, 'use_count', minimum: 0);
    _optionalString(raw, 'expires_at');
    _optionalString(raw, 'created_at');
    _optionalBool(raw, 'personal');
    _optionalBool(raw, 'requires_review');
    _optionalBool(raw, 'revoked');
    return NodeLocInvite._(raw);
  }
}

final class NodeLocPersonalInvites {
  NodeLocPersonalInvites._(this.raw, this.overview, this.inviteCode);
  final Map<String, dynamic> raw;
  final Map<String, dynamic> overview;
  final NodeLocInviteCode? inviteCode;

  String? get code => inviteCode?.code ?? raw['code'] as String?;

  List<NodeLocInviteFriend> get friends =>
      _typedList(overview['friends'], NodeLocInviteFriend.fromJson);
  List<NodeLocInviteBoardEntry> get board =>
      _typedList(overview['board'], NodeLocInviteBoardEntry.fromJson);

  bool get hasNoCode =>
      raw.containsKey('code') &&
      raw.containsKey('invite_code') &&
      raw['code'] == null &&
      raw['invite_code'] == null;

  int? count(NodeLocInviteCount field) => overview[field.key] as int?;

  bool hasCount(NodeLocInviteCount field) => overview.containsKey(field.key);

  factory NodeLocPersonalInvites.fromJson(Object? value) {
    final raw = _object(value);
    final overview = _object(raw['overview']);
    final inviteCodeValue = raw['invite_code'];
    final inviteCode = inviteCodeValue == null
        ? null
        : NodeLocInviteCode.fromJson(inviteCodeValue);
    _optionalString(raw, 'code');
    for (final field in NodeLocInviteCount.values) {
      final count = overview[field.key];
      if (count != null && (count is! int || count < 0)) {
        throw const FormatException('NodeLoc 邀请统计无效');
      }
    }
    for (final key in ['rewards', 'milestones', 'friends', 'board']) {
      if (overview.containsKey(key) && overview[key] != null) {
        switch (key) {
          case 'rewards':
            _object(overview[key]);
          case 'friends':
          case 'board':
            if (overview[key] is! List) {
              throw FormatException('NodeLoc 邀请概览 $key 无效');
            }
            for (final entry in overview[key] as List) {
              if (key == 'friends') {
                NodeLocInviteFriend.fromJson(entry);
              } else if (key == 'board') {
                NodeLocInviteBoardEntry.fromJson(entry);
              } else {
                _object(entry);
              }
            }
          case 'milestones':
            if (overview[key] is! List) {
              throw FormatException('NodeLoc 邀请概览 $key 无效');
            }
            for (final entry in overview[key] as List) {
              _object(entry);
            }
        }
      }
    }
    return NodeLocPersonalInvites._(raw, overview, inviteCode);
  }
}

final class NodeLocInviteCode {
  NodeLocInviteCode._(this.raw);
  final Map<String, dynamic> raw;
  String? get code => raw['code'] as String?;
  bool? get custom => raw['custom'] as bool?;
  List<dynamic>? get aliases => raw['aliases'] as List<dynamic>?;
  bool? get canChange => raw['can_change'] as bool?;
  String? get nextChangeAt => raw['next_change_at'] as String?;
  String? get blocked => raw['blocked'] as String?;
  bool? get aliasesFull => raw['aliases_full'] as bool?;
  int? get minLength => raw['min_length'] as int?;
  int? get maxLength => raw['max_length'] as int?;
  int? get cooldownDays => raw['cooldown_days'] as int?;
  int? get maxAliases => raw['max_aliases'] as int?;

  factory NodeLocInviteCode.fromJson(Object? value) {
    final raw = _object(value);
    _optionalString(raw, 'code');
    _optionalBool(raw, 'custom');
    _optionalBool(raw, 'can_change');
    _optionalString(raw, 'next_change_at');
    _optionalString(raw, 'blocked');
    if (raw.containsKey('aliases') && raw['aliases'] is! List) {
      throw const FormatException('NodeLoc 邀请码别名无效');
    }
    _optionalBool(raw, 'aliases_full');
    for (final key in [
      'min_length',
      'max_length',
      'cooldown_days',
      'max_aliases',
    ]) {
      _optionalInt(raw, key, minimum: 0);
    }
    return NodeLocInviteCode._(raw);
  }
}

final class NodeLocInviteFriend {
  NodeLocInviteFriend._(this.raw);
  final Map<String, dynamic> raw;
  String? get username => raw['username'] as String?;
  String? get stage => raw['stage'] as String?;
  String? get joinedAt => raw['joined_at'] as String?;
  String? get expiresAt => raw['expires_at'] as String?;
  bool? get canRemind => raw['can_remind'] as bool?;

  factory NodeLocInviteFriend.fromJson(Object? value) {
    final raw = _object(value);
    for (final key in [
      'username',
      'name',
      'avatar_url',
      'stage',
      'level_name',
      'joined_at',
      'reminded_at',
      'expires_at',
    ]) {
      _optionalString(raw, key);
    }
    for (final key in ['id', 'sub_invites', 'earned', 'second', 'pending']) {
      _optionalInt(raw, key, minimum: 0);
    }
    _optionalBool(raw, 'capped');
    _optionalBool(raw, 'can_remind');
    return NodeLocInviteFriend._(raw);
  }
}

final class NodeLocInviteBoardEntry {
  NodeLocInviteBoardEntry._(this.raw);
  final Map<String, dynamic> raw;

  String? get username => raw['username'] as String?;
  String? get name => raw['name'] as String?;
  int? get rank => raw['rank'] as int?;
  int? get effective => raw['effective'] as int?;

  factory NodeLocInviteBoardEntry.fromJson(Object? value) {
    final raw = _object(value);
    for (final key in ['username', 'name', 'avatar_url']) {
      _optionalString(raw, key);
    }
    _optionalInt(raw, 'rank', minimum: 1);
    _optionalInt(raw, 'effective', minimum: 0);
    _optionalBool(raw, 'me');
    return NodeLocInviteBoardEntry._(raw);
  }
}

enum NodeLocInviteCount {
  invited('invited'),
  effective('effective'),
  pendingCount('pending_count'),
  monthInvited('month_invited'),
  monthEffective('month_effective');

  const NodeLocInviteCount(this.key);
  final String key;
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('NodeLoc 邀请响应对象无效');
  }
  return Map<String, dynamic>.unmodifiable(
    value.map((key, value) => MapEntry(key, _freeze(value))),
  );
}

List<T> _typedList<T>(Object? value, T Function(Object?) parse) =>
    value is List ? List.unmodifiable(value.map(parse)) : const [];

void _optionalString(Map<String, dynamic> object, String key) {
  final value = object[key];
  if (value != null && value is! String) {
    throw FormatException('NodeLoc 邀请字段 $key 无效');
  }
}

void _optionalBool(Map<String, dynamic> object, String key) {
  final value = object[key];
  if (value != null && value is! bool) {
    throw FormatException('NodeLoc 邀请字段 $key 无效');
  }
}

void _optionalInt(Map<String, dynamic> object, String key, {int? minimum}) {
  final value = object[key];
  if (value != null &&
      (value is! int || (minimum != null && value < minimum))) {
    throw FormatException('NodeLoc 邀请字段 $key 无效');
  }
}

Object? _freeze(Object? value) => switch (value) {
  Map<String, dynamic> object => _object(object),
  List items => List<dynamic>.unmodifiable(items.map(_freeze)),
  _ => value,
};
