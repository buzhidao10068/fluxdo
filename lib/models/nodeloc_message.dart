import '../utils/time_utils.dart';

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('NodeLoc 私信对象格式无效');
}

int _id(Object? value) {
  if (value is int && value > 0) return value;
  throw const FormatException('NodeLoc 私信标识无效');
}

String _text(Object? value) {
  if (value is String && value.trim().isNotEmpty) return value;
  throw const FormatException('NodeLoc 私信文本格式无效');
}

String? _optionalText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

/// 私信列表的双游标；保留服务端时间原文，避免丢失精度或时区。
final class NodeLocDirectCursor {
  const NodeLocDirectCursor(this.before, this.beforeId);
  final String before;
  final int beforeId;

  static NodeLocDirectCursor? parse(Object? value) {
    if (value == null) return null;
    final json = _object(value);
    final before = _text(json['before']);
    if (!RegExp(
          r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$',
        ).hasMatch(before) ||
        TimeUtils.parseUtcTime(before) == null) {
      throw const FormatException('NodeLoc 私信列表时间游标无效');
    }
    return NodeLocDirectCursor(before, _id(json['before_id']));
  }

  Map<String, dynamic> get query => {'before': before, 'before_id': beforeId};
}

/// id 是会话标识，username 是读取和发送私信时使用的对方用户名。
final class NodeLocDirect {
  const NodeLocDirect(this.id, this.username);
  final int id;
  final String username;

  factory NodeLocDirect.fromJson(Object? value) {
    final json = _object(value);
    return NodeLocDirect(_id(json['id']), _text(json['with']));
  }
}

final class NodeLocDirectPage {
  const NodeLocDirectPage(this.conversations, this.next);
  final List<NodeLocDirect> conversations;
  final NodeLocDirectCursor? next;

  factory NodeLocDirectPage.fromJson(Object? value, {bool overview = false}) {
    final json = _object(value);
    final items = json[overview ? 'directs' : 'conversations'];
    if (items is! List) {
      throw const FormatException('NodeLoc 私信会话列表格式无效');
    }
    return NodeLocDirectPage(
      List.unmodifiable(items.map(NodeLocDirect.fromJson)),
      NodeLocDirectCursor.parse(json[overview ? 'directs_next' : 'next']),
    );
  }
}

enum NodeLocChatKind { channel, group, node }

/// GET /chat 中的频道、群聊或节点群。id 用于频道消息路由。
final class NodeLocChatConversation {
  const NodeLocChatConversation({
    required this.id,
    required this.kind,
    required this.name,
    this.slug,
    this.description,
    this.joined = false,
    this.staffOnly = false,
    this.unreadCount = 0,
    this.muted = false,
    this.excerpt,
    this.lastSender,
    this.lastMessageAt,
    this.deny,
    this.denyUntil,
  });
  final int id;
  final NodeLocChatKind kind;
  final String name;
  final String? slug;
  final String? description;
  final bool joined;
  final bool staffOnly;
  final int unreadCount;
  final bool muted;
  final String? excerpt;
  final String? lastSender;
  final DateTime? lastMessageAt;
  final String? deny;
  final DateTime? denyUntil;

  factory NodeLocChatConversation.fromJson(
    Object? value, {
    required NodeLocChatKind kind,
  }) {
    final json = _object(value);
    final slug = _optionalText(json['slug']);
    if (kind == NodeLocChatKind.node && slug == null) {
      throw const FormatException('NodeLoc 节点群标识无效');
    }
    final id = _id(json['id']);
    final name = _text(json['name'] ?? slug);
    final last = json['last_message_at'];
    return NodeLocChatConversation(
      id: id,
      kind: kind,
      name: name,
      slug: slug,
      description: _optionalText(json['description']),
      // 群聊总览只返回成员所在的群；节点群随节点成员关系变化。
      joined: switch (kind) {
        NodeLocChatKind.group => true,
        NodeLocChatKind.channel => json['joined'] == true,
        NodeLocChatKind.node => json['member'] == true,
      },
      staffOnly: json['staff_only'] == true,
      unreadCount: json['unread_count'] is int && json['unread_count'] >= 0
          ? json['unread_count'] as int
          : 0,
      muted: kind == NodeLocChatKind.node
          ? json['level'] != 'notify'
          : json['muted'] == true,
      excerpt: _optionalText(json['excerpt']),
      lastSender: _optionalText(json['last_sender']),
      lastMessageAt: last is String ? TimeUtils.parseUtcTime(last) : null,
      deny: _optionalText(json['deny']),
      denyUntil: json['deny_until'] is String
          ? TimeUtils.parseUtcTime(json['deny_until'] as String)
          : null,
    );
  }
}

final class NodeLocChatOverview {
  const NodeLocChatOverview({
    required this.directs,
    required this.channels,
    required this.groups,
    this.nodes = const [],
    this.directsNext,
  });
  final List<NodeLocDirect> directs;
  final List<NodeLocChatConversation> channels;
  final List<NodeLocChatConversation> groups;
  final List<NodeLocChatConversation> nodes;
  final NodeLocDirectCursor? directsNext;

  factory NodeLocChatOverview.fromJson(Object? value) {
    final json = _object(value);
    final directs = NodeLocDirectPage.fromJson(json, overview: true);
    List<NodeLocChatConversation> read(String key, NodeLocChatKind kind) {
      final items = json[key];
      if (items == null) return const [];
      if (items is! List) throw const FormatException('NodeLoc 聊天会话列表格式无效');
      return List.unmodifiable(
        items.map((item) => NodeLocChatConversation.fromJson(item, kind: kind)),
      );
    }

    return NodeLocChatOverview(
      directs: directs.conversations,
      directsNext: directs.next,
      channels: read('channels', NodeLocChatKind.channel),
      groups: read('groups', NodeLocChatKind.group),
      nodes: read('nodes', NodeLocChatKind.node),
    );
  }
}

final class NodeLocMessageReply {
  const NodeLocMessageReply(this.id, this.sender, this.excerpt);
  final int id;
  final String sender;
  final String excerpt;

  factory NodeLocMessageReply.fromJson(Object? value) {
    final json = _object(value);
    if (json['excerpt'] is! String) {
      throw const FormatException('NodeLoc 私信引用格式无效');
    }
    return NodeLocMessageReply(
      _id(json['id']),
      _text(json['sender']),
      json['excerpt'] as String,
    );
  }
}

final class NodeLocMessage {
  const NodeLocMessage({
    required this.id,
    required this.fromMe,
    required this.sender,
    required this.html,
    required this.createdAt,
    required this.deleted,
    this.reply,
    this.event,
  });
  final int id;
  final bool fromMe;
  final String sender;
  final String html;
  final DateTime createdAt;
  final bool deleted;
  final NodeLocMessageReply? reply;
  final Object? event;

  factory NodeLocMessage.fromJson(Object? value) {
    final json = _object(value);
    final date = json['created_at'];
    final createdAt = date is String ? TimeUtils.parseUtcTime(date) : null;
    if (json['from_me'] is! bool ||
        json['html'] is! String ||
        createdAt == null) {
      throw const FormatException('NodeLoc 私信消息格式无效');
    }
    return NodeLocMessage(
      id: _id(json['id']),
      fromMe: json['from_me'] as bool,
      sender: _text(json['sender']),
      html: json['html'] as String,
      createdAt: createdAt,
      deleted: json['deleted'] == true,
      reply: json['reply'] == null
          ? null
          : NodeLocMessageReply.fromJson(json['reply']),
      event: json['event'],
    );
  }
}

final class NodeLocMessagePage {
  const NodeLocMessagePage(
    this.messages,
    this.conversationId,
    this.nextBefore,
    this.nextAfter,
  );
  final List<NodeLocMessage> messages;
  final int? conversationId;
  final int? nextBefore;
  final int? nextAfter;

  factory NodeLocMessagePage.fromJson(Object? value) {
    final json = _object(value);
    final items = json['messages'];
    if (items is! List) throw const FormatException('NodeLoc 私信消息列表格式无效');
    return NodeLocMessagePage(
      List.unmodifiable(items.map(NodeLocMessage.fromJson)),
      json['conversation_id'] == null ? null : _id(json['conversation_id']),
      json['next_before'] == null ? null : _id(json['next_before']),
      json['next_after'] == null ? null : _id(json['next_after']),
    );
  }
}
