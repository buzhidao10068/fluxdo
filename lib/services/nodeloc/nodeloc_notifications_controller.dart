import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_notification.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_notifications_service.dart';

/// 会话或筛选改变时丢弃旧内容与请求，不将私有通知放进共享缓存。
final class NodeLocNotificationsController extends ChangeNotifier {
  NodeLocNotificationsController(this._service) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocNotificationsService _service;
  final _byId = <int, NodeLocNotification>{};
  final _usedCursors = <Object>{};
  List<NodeLocNotification> _notifications = const [];
  NodeLocNotificationFilter _filter = NodeLocNotificationFilter.all;
  Object _identity = Object();
  Object? _nextBefore;
  CancelToken? _request;
  Object? _error;
  int? _unread;
  bool _isLoading = false;
  bool _initialFailed = false;
  bool _loadMoreFailed = false;
  bool _expired = false;

  List<NodeLocNotification> get notifications => _notifications;
  NodeLocNotificationFilter get filter => _filter;
  Object get identity => _identity;
  Object? get error => _error;
  int? get unread => _unread;
  bool get requiresLogin => _expired || _service.session?.scope.userId == null;
  bool get isLoading => _isLoading;
  bool get initialFailed => _initialFailed;
  bool get loadMoreFailed => _loadMoreFailed;
  bool get hasMore => _nextBefore != null;
  bool get isLoadingMore => _request != null && !_isLoading;

  Future<void> setFilter(NodeLocNotificationFilter filter) {
    if (_filter == filter) return Future<void>.value();
    _filter = filter;
    return refresh();
  }

  Future<void> refresh() {
    _invalidateRequests();
    _identity = Object();
    _clearContent();
    _error = null;
    _initialFailed = false;
    _loadMoreFailed = false;
    _isLoading = !requiresLogin;
    if (requiresLogin) {
      notifyListeners();
      return Future<void>.value();
    }
    return _fetch();
  }

  Future<void> loadMore() async {
    if (!requiresLogin && hasMore && _request == null) {
      await _fetch(before: _nextBefore);
    }
  }

  void _onSessionChanged() {
    _expired = false;
    unawaited(refresh());
  }

  void _clearContent() {
    _byId.clear();
    _usedCursors.clear();
    _notifications = const [];
    _nextBefore = null;
    _unread = null;
  }

  void _invalidateRequests() {
    _request?.cancel();
    _request = null;
  }

  Future<void> _fetch({Object? before}) async {
    final request = _request = CancelToken();
    final session = _service.session!;
    final scope = session.scope;
    bool isCurrent() =>
        identical(_request, request) && session.isCurrent(scope);

    _loadMoreFailed = false;
    _error = null;
    notifyListeners();
    try {
      final page = await _service.list(
        filter: _filter,
        before: before,
        scope: scope,
        cancelToken: request,
      );
      if (!isCurrent()) return;
      for (final item in page.notifications) {
        _byId[item.id] = item;
      }
      _notifications = List.unmodifiable(_byId.values);
      _unread = page.unread;
      if (before != null) _usedCursors.add(before);
      final next = page.nextBefore;
      // 空页不继续请求；重复及循环游标终止，但重复条目不会改变游标值。
      _nextBefore =
          page.notifications.isEmpty ||
              next == null ||
              _usedCursors.contains(next)
          ? null
          : next;
    } on Exception catch (error) {
      if (!isCurrent()) return;
      _error = error;
      if (error is NodeLocNotificationLoginRequired ||
          error is NodeLocApiException && error.statusCode == 401) {
        _expired = true;
        _identity = Object();
        _clearContent();
      } else if (before == null) {
        _initialFailed = true;
      } else {
        _loadMoreFailed = true;
      }
    } finally {
      if (isCurrent()) {
        _request = null;
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _invalidateRequests();
    super.dispose();
  }
}
