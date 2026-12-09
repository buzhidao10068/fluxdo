import '../utils/time_utils.dart';

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('NodeLoc 账号响应对象无效');
  }
  return value;
}

String _string(Object? value) {
  if (value is! String) throw const FormatException('NodeLoc 账号字符串无效');
  return value;
}

bool _bool(Object? value) {
  if (value is! bool) throw const FormatException('NodeLoc 账号布尔值无效');
  return value;
}

DateTime? _time(Object? value) {
  if (value == null) return null;
  final parsed = TimeUtils.parseUtcTime(_string(value));
  if (parsed == null) throw const FormatException('NodeLoc 账号时间无效');
  return parsed;
}

/// 头像与封面只读；上传后的头像绑定由上传功能负责。
final class NodeLocAvatarPreferences {
  const NodeLocAvatarPreferences({this.avatarUrl, this.coverUrl});
  final String? avatarUrl;
  final String? coverUrl;

  factory NodeLocAvatarPreferences.fromJson(Object? value) {
    final json = _object(value);
    return NodeLocAvatarPreferences(
      avatarUrl: json['avatar_url'] == null
          ? null
          : _string(json['avatar_url']),
      coverUrl: json['cover_url'] == null ? null : _string(json['cover_url']),
    );
  }
}

final class NodeLocAccountDetails {
  NodeLocAccountDetails.fromJson(Object? value) {
    final json = _object(_object(value)['account']);
    avatar = NodeLocAvatarPreferences.fromJson(json);
    createdAt = _time(json['created_at']);
    hasPassword = _bool(json['has_password']);
    passwordChangedAt = _time(json['password_changed_at']);
    pendingEmail = _string(json['pending_email']);
    phone = _string(json['phone']);
  }

  late final NodeLocAvatarPreferences avatar;
  late final DateTime? createdAt;
  late final bool hasPassword;
  late final DateTime? passwordChangedAt;
  late final String pendingEmail;
  late final String phone;
}

/// 枚举表达可写布尔字段的协议类型；缺失字段不产生默认开关。
enum NodeLocBooleanPreference {
  allowFollow('allow_follow'),
  searchIndex('search_index'),
  showUpvotes('show_upvotes'),
  showJoinedNodes('show_joined_nodes'),
  showOnline('show_online'),
  showLevel('show_level'),
  showAdult('show_adult'),
  showSignatures('show_signatures'),
  nodeTint('node_tint'),
  historyPaused('history_paused');

  const NodeLocBooleanPreference(this.key);
  final String key;
}

enum NodeLocNotificationChannel { site, mail, tg }

/// 网页私信选项写入 message_policy，不以 allow_messages 推断三态策略。
enum NodeLocMessagePolicy { everyone, following, nobody }

final class NodeLocNotificationPreference {
  const NodeLocNotificationPreference(this.event, this.channel);
  final String event;
  final NodeLocNotificationChannel channel;
  String get key => '$event.${channel.name}';
}

final class NodeLocNotificationPreferences {
  NodeLocNotificationPreferences(Object? defaults, Object? overrides)
    : overrides = Map.unmodifiable(
        _object(overrides).map((key, value) => MapEntry(key, _bool(value))),
      ),
      defaults = Map.unmodifiable(
        _object(defaults).map(
          (event, channels) => MapEntry(
            event,
            Map<String, bool>.unmodifiable(
              _object(channels)
                  .map((key, value) => MapEntry(key, _bool(value))),
            ),
          ),
        ),
      );

  final Map<String, Map<String, bool>> defaults;
  final Map<String, bool> overrides;

  Iterable<NodeLocNotificationPreference> get entries sync* {
    for (final entry in defaults.entries) {
      for (final channel in NodeLocNotificationChannel.values) {
        if (entry.value.containsKey(channel.name)) {
          yield NodeLocNotificationPreference(entry.key, channel);
        }
      }
    }
  }

  bool value(NodeLocNotificationPreference preference) =>
      overrides[preference.key] ??
      defaults[preference.event]![preference.channel.name]!;
}

/// 投递字段与通知渠道分开建模，未确认的枚举不提供编辑器。
final class NodeLocNotificationDelivery {
  NodeLocNotificationDelivery.fromJson(Object? value) {
    final json = _object(value);
    quiet = _bool(json['quiet']);
    quietFrom = _string(json['quiet_from']);
    quietTo = _string(json['quiet_to']);
    timezone = _string(json['tz']);
    skipSeen = _bool(json['skip_seen']);
    mailFrequency = _string(json['mail_freq']);
    telegramPreview = _bool(json['tg_preview']);
  }
  late final bool quiet;
  late final String quietFrom;
  late final String quietTo;
  late final String timezone;
  late final bool skipSeen;
  late final String mailFrequency;
  late final bool telegramPreview;
}

final class NodeLocAccountSettings {
  NodeLocAccountSettings.fromJson(Object? value) {
    final json = _object(value);
    final settings = _object(json['settings']);
    NodeLocMessagePolicy? parsedPolicy;
    for (final policy in NodeLocMessagePolicy.values) {
      if (settings['message_policy'] == policy.name) parsedPolicy = policy;
    }
    messagePolicy = parsedPolicy;
    booleans = Map.unmodifiable({
      for (final field in NodeLocBooleanPreference.values)
        if (settings.containsKey(field.key)) field: _bool(settings[field.key]),
    });
    notifications = NodeLocNotificationPreferences(
      json['notify_defaults'],
      settings['notify'],
    );
    delivery = NodeLocNotificationDelivery.fromJson(json['delivery']);
  }

  late final Map<NodeLocBooleanPreference, bool> booleans;
  late final NodeLocMessagePolicy? messagePolicy;
  late final NodeLocNotificationPreferences notifications;
  late final NodeLocNotificationDelivery delivery;
}

final class NodeLocActivityStatus {
  const NodeLocActivityStatus({
    required this.emoji,
    required this.text,
    required this.pause,
    this.expiresAt,
  });
  factory NodeLocActivityStatus.fromJson(Object? value) {
    final json = _object(_object(value)['status']);
    return NodeLocActivityStatus(
      emoji: _string(json['emoji']),
      text: _string(json['text']),
      pause: _bool(json['pause']),
      expiresAt: _time(json['expires_at']),
    );
  }
  final String emoji;
  final String text;
  final bool pause;
  final DateTime? expiresAt;

  Map<String, dynamic> toRequest() => {
    'emoji': emoji,
    'text': text,
    'pause': pause,
    if (expiresAt != null) 'until': expiresAt!.toUtc().toIso8601String(),
  };
}

final class NodeLocAccountSession {
  NodeLocAccountSession.fromJson(Object? value) {
    final json = _object(value);
    final idValue = json['id'];
    if (idValue is! int || idValue <= 0) {
      throw const FormatException('NodeLoc 会话 ID 无效');
    }
    id = idValue;
    userAgent = _string(json['user_agent']);
    ip = _string(json['ip']);
    current = _bool(json['current']);
    createdAt = _time(json['created_at']);
    lastSeenAt = _time(json['last_seen_at']);
  }
  late final int id;
  late final String userAgent;
  late final String ip;
  late final bool current;
  late final DateTime? createdAt;
  late final DateTime? lastSeenAt;

  static List<NodeLocAccountSession> parseList(Object? value) {
    final list = _object(value)['sessions'];
    if (list is! List) throw const FormatException('NodeLoc 会话列表无效');
    return List.unmodifiable(list.map(NodeLocAccountSession.fromJson));
  }
}

final class NodeLocTwoFactor {
  NodeLocTwoFactor.fromJson(Object? value) {
    final json = _object(value);
    enabled = _bool(json['enabled']);
    final count = json['backup_codes_left'];
    if (count is! int || count < 0) {
      throw const FormatException('NodeLoc 备份码数量无效');
    }
    backupCodesLeft = count;
  }
  late final bool enabled;
  late final int backupCodesLeft;
}

/// 一次性敏感响应，禁止持久化、日志输出和自动重放生成请求。
final class NodeLocTwoFactorEnrollment {
  NodeLocTwoFactorEnrollment.fromJson(Object? value) {
    final json = _object(value);
    secret = _string(json['secret']);
    uri = _string(json['uri']);
    if (secret.isEmpty || !uri.startsWith('otpauth://')) {
      throw const FormatException('NodeLoc 两步验证密钥无效');
    }
  }
  late final String secret;
  late final String uri;
}

List<String> parseNodeLocBackupCodes(Object? value) {
  final codes = _object(value)['backup_codes'];
  if (codes is! List ||
      codes.isEmpty ||
      codes.any((code) => code is! String || code.isEmpty)) {
    throw const FormatException('NodeLoc 备份码无效');
  }
  return List.unmodifiable(codes.cast<String>());
}

DateTime parseNodeLocVerification(Object? value) {
  final until = _time(_object(value)['verified_until']);
  if (until == null || !until.isAfter(DateTime.now())) {
    throw const FormatException('NodeLoc 重新验证有效期无效');
  }
  return until;
}
