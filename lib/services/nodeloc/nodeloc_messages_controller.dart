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

final class NodeLocDirectsController extends NodeLocMessagesController {
  NodeLocDirectsController(super.service);
  List<NodeLocDirect> _items = const [];
  List<NodeLocDirect> get items => _items;
  NodeLocDirectCursor? _next;
  bool get hasMore => _next != null;

  Future<void> refresh() async {
    await run((token) async {
      final page = await service.overview(scope: scope, cancelToken: token);
      if (_disposed || token.isCancelled || invalidated) return;
      _items = _merge(const [], page.conversations);
      _next = page.next;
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
