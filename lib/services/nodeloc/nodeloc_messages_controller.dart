import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_message.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_messages_service.dart';
import 'nodeloc_session.dart';

/// 每个页面固定绑定打开时的身份，失效后须重新进入。
abstract class NodeLocMessagesController extends ChangeNotifier {
  NodeLocMessagesController(this.service) : scope = service.session.scope {
    service.session.addListener(_sessionChanged);
  }
  final NodeLocMessagesService service;
  final NodeLocSessionScope scope;
  CancelToken? _token;
  Timer? _timer;
  DateTime? _retryAt;
  bool _disposed = false;
  Object? error;
  Duration? retryAfter;
  bool get busy => _token != null;
  bool get invalidated =>
      scope.userId == null || !service.session.isCurrent(scope);
  bool get canRequest =>
      !_disposed &&
      !invalidated &&
      !busy &&
      (_retryAt == null || !DateTime.now().isBefore(_retryAt!));
  Object get identity => scope;

  Future<bool> run(Future<void> Function(CancelToken token) action) async {
    if (!canRequest) return false;
    final token = CancelToken();
    _token = token;
    error = null;
    retryAfter = null;
    notifyListeners();
    try {
      await action(token);
      return !_disposed && !invalidated;
    } catch (failure) {
      if (_disposed || invalidated) return false;
      error = failure;
      if (failure is NodeLocApiException && failure.statusCode == 429) {
        final wait = failure.retryAfter ?? const Duration(seconds: 30);
        retryAfter = wait;
        _retryAt = DateTime.now().add(wait);
        _timer?.cancel();
        _timer = Timer(wait, () {
          if (!_disposed && !invalidated) notifyListeners();
        });
      }
      return false;
    } finally {
      if (!_disposed && identical(_token, token)) {
        _token = null;
        notifyListeners();
      }
    }
  }

  void clear();
  void _sessionChanged() {
    if (!invalidated) return;
    _token?.cancel();
    _token = null;
    _timer?.cancel();
    _retryAt = null;
    error = null;
    retryAfter = null;
    clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    service.session.removeListener(_sessionChanged);
    _token?.cancel();
    _timer?.cancel();
    clear();
    super.dispose();
  }
}

final class NodeLocChatController extends NodeLocMessagesController {
  NodeLocChatController(super.service, NodeLocChatConversation conversation)
    : _conversation = conversation;
  NodeLocChatConversation _conversation;
  NodeLocChatConversation get conversation => _conversation;
  bool _nodeVerified = false;
  bool get permissionsReady =>
      conversation.kind != NodeLocChatKind.node || _nodeVerified;
  bool get canCompose =>
      !invalidated &&
      !_disposed &&
      loaded &&
      permissionsReady &&
      conversation.joined &&
      conversation.deny == null;
  List<NodeLocMessage> _messages = const [];
  List<NodeLocMessage> get messages => _messages;
  int? _before;
  bool loaded = false;
  bool sending = false;
  int? replyTo;
  bool get hasMore => _before != null;
  int? _confirmedReadId;
  int? _pendingReadId;
  CancelToken? _readToken;
  bool _readBusy = false;
  Object? readError;
  int? get confirmedReadId => _confirmedReadId;
  bool get readBusy => _readBusy;

  Future<void> refresh() async {
    await run((token) async {
      if (conversation.kind == NodeLocChatKind.node) {
        // 每次刷新都重新验证权限，失败后不能沿用上次的发言资格。
        clear();
        final detail = await service.nodeChat(
          conversation.slug ?? '',
          scope: scope,
          cancelToken: token,
        );
        if (_disposed || token.isCancelled || invalidated) return;
        _conversation = detail;
        _nodeVerified = true;
      }
      final page = await service.readChat(
        conversation.id,
        scope: scope,
        cancelToken: token,
      );
      if (_disposed || token.isCancelled || invalidated) return;
      _messages = _ordered(page.messages);
      _before = page.nextBefore;
      loaded = true;
    });
  }

  Future<void> loadMore() async {
    final before = _before;
    if (before == null) return;
    await run((token) async {
      final page = await service.readChat(
        conversation.id,
        before: before,
        scope: scope,
        cancelToken: token,
      );
      if (_disposed || token.isCancelled || invalidated) return;
      if (page.nextBefore == before) {
        throw const FormatException('NodeLoc 聊天消息游标未推进');
      }
      _messages = _ordered([...page.messages, ..._messages]);
      _before = page.nextBefore;
    });
  }

  Future<bool> send(String raw) async {
    if (!canRequest ||
        !canCompose ||
        sending ||
        !loaded ||
        raw.trim().isEmpty ||
        raw.runes.length > 4000) {
      return false;
    }
    sending = true;
    final target = replyTo;
    final success = await run((token) async {
      final message = await service.sendChat(
        conversation.id,
        raw,
        replyTo: target,
        scope: scope,
        cancelToken: token,
      );
      if (_disposed || token.isCancelled || invalidated) return;
      _messages = _ordered([..._messages, message]);
      replyTo = null;
    });
    sending = false;
    if (!success && conversation.kind == NodeLocChatKind.node) {
      if (error case NodeLocApiException(statusCode: 403 || 404)) {
        _nodeVerified = false;
        replyTo = null;
      }
    }
    if (!_disposed) notifyListeners();
    return success;
  }

  /// 只提交当前页面真正可见的消息；历史分页不会自动推进已读。
  /// 服务器失败时保留 pending 游标，下一次可见性回调会重试，不提前显示成功。
  Future<void> markReadUpTo(int messageId) async {
    if (messageId <= 0 ||
        !loaded ||
        invalidated ||
        !messages.any((message) => message.id == messageId)) {
      return;
    }
    final confirmed = _confirmedReadId ?? 0;
    if (messageId <= confirmed &&
        (_pendingReadId == null || _pendingReadId! <= confirmed)) {
      return;
    }
    if (_pendingReadId == null || messageId > _pendingReadId!) {
      _pendingReadId = messageId;
    }
    if (_readBusy) return;
    await _flushRead();
  }

  Future<void> _flushRead() async {
    if (_readBusy) return;
    _readBusy = true;
    try {
      while (!_disposed && !invalidated) {
        final target = _pendingReadId;
        if (target == null) break;
        _pendingReadId = null;
        final token = CancelToken();
        _readToken = token;
        readError = null;
        try {
          await service.markChatRead(
            conversation.id,
            target,
            scope: scope,
            cancelToken: token,
          );
          if (_disposed ||
              token.isCancelled ||
              invalidated ||
              !identical(_readToken, token)) {
            return;
          }
          if ((_confirmedReadId ?? 0) < target) {
            _confirmedReadId = target;
          }
        } catch (failure) {
          if (_disposed || invalidated || token.isCancelled) return;
          readError = failure;
          if ((_pendingReadId ?? 0) < target) _pendingReadId = target;
          return;
        } finally {
          if (identical(_readToken, token)) _readToken = null;
        }
      }
    } finally {
      _readBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  List<NodeLocMessage> _ordered(Iterable<NodeLocMessage> values) {
    final items = {for (final item in values) item.id: item}.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    return List.unmodifiable(items);
  }

  @override
  void clear() {
    _readToken?.cancel();
    _readToken = null;
    _readBusy = false;
    _confirmedReadId = null;
    _pendingReadId = null;
    readError = null;
    _nodeVerified = false;
    _messages = const [];
    _before = null;
    loaded = false;
    sending = false;
    replyTo = null;
  }
}

final class NodeLocDirectsController extends NodeLocMessagesController {
  NodeLocDirectsController(super.service);
  List<NodeLocDirect> _items = const [];
  List<NodeLocDirect> get items => _items;
  List<NodeLocChatConversation> channels = const [];
  List<NodeLocChatConversation> groups = const [];
  List<NodeLocChatConversation> nodes = const [];
  NodeLocDirectCursor? _next;
  bool get hasMore => _next != null;

  Future<void> refresh() async {
    await run((token) async {
      final page = await service.chatOverview(scope: scope, cancelToken: token);
      if (_disposed || token.isCancelled || invalidated) return;
      _items = _merge(const [], page.directs);
      _next = page.directsNext;
      channels = page.channels;
      groups = page.groups;
      nodes = page.nodes;
    });
  }

  Future<void> loadMore() async {
    final cursor = _next;
    if (cursor == null) return;
    await run((token) async {
      final page = await service.more(cursor, scope: scope, cancelToken: token);
      if (_disposed || token.isCancelled || invalidated) return;
      if (page.next?.before == cursor.before &&
          page.next?.beforeId == cursor.beforeId) {
        throw const FormatException('NodeLoc 私信列表游标未推进');
      }
      _items = _merge(_items, page.conversations);
      _next = page.next;
    });
  }

  List<NodeLocDirect> _merge(
    List<NodeLocDirect> first,
    List<NodeLocDirect> next,
  ) {
    final byId = {for (final item in first) item.id: item};
    for (final item in next) {
      byId[item.id] = item;
    }
    return List.unmodifiable(byId.values);
  }

  @override
  void clear() {
    _items = const [];
    _next = null;
    channels = const [];
    groups = const [];
    nodes = const [];
  }
}

final class NodeLocDirectMessagesController extends NodeLocMessagesController {
  NodeLocDirectMessagesController(super.service, this.username);
  final String username;
  List<NodeLocMessage> _messages = const [];
  List<NodeLocMessage> get messages => _messages;
  int? conversationId;
  bool sending = false;
  bool loaded = false;

  Future<void> refresh() async {
    await run((token) async {
      final page = await service.read(
        username,
        scope: scope,
        cancelToken: token,
      );
      if (_disposed || token.isCancelled || invalidated) return;
      _messages = _ordered(page.messages);
      conversationId = page.conversationId;
      loaded = true;
    });
  }

  Future<bool> send(String raw) async {
    if (!canRequest ||
        sending ||
        !loaded ||
        raw.trim().isEmpty ||
        raw.runes.length > 10000) {
      return false;
    }
    sending = true;
    final success = await run((token) async {
      final message = await service.send(
        username,
        raw,
        scope: scope,
        cancelToken: token,
      );
      if (_disposed || token.isCancelled || invalidated) return;
      _messages = _ordered([..._messages, message]);
      // 发送响应没有承诺会话 ID，不能用消息 ID 代替。
    });
    sending = false;
    if (!_disposed) notifyListeners();
    return success;
  }

  List<NodeLocMessage> _ordered(Iterable<NodeLocMessage> values) {
    final items = {for (final item in values) item.id: item}.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    return List.unmodifiable(items);
  }

  @override
  void clear() {
    _messages = const [];
    conversationId = null;
    sending = false;
    loaded = false;
  }
}
