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
  const NodeLocMessagePage(this.messages, this.conversationId);
  final List<NodeLocMessage> messages;
  final int? conversationId;

  factory NodeLocMessagePage.fromJson(Object? value) {
    final json = _object(value);
    final items = json['messages'];
    if (items is! List) throw const FormatException('NodeLoc 私信消息列表格式无效');
    return NodeLocMessagePage(
      List.unmodifiable(items.map(NodeLocMessage.fromJson)),
      json['conversation_id'] == null ? null : _id(json['conversation_id']),
    );
  }
}
