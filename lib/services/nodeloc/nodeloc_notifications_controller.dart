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
    _service.session?.notificationReadCooldown.addListener(
      _onReadCooldownChanged,
    );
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
  bool _disposed = false;
  CancelToken? _writeRequest;
  ({int? id, int? upToId})? _failedRead;
  Object? _readError;
  CancelToken? _streamRequest;
  StreamSubscription<int>? _streamSubscription;
  Timer? _reconnect;
  bool _realtime = false;
  bool _streamRefreshPending = false;
  int _retrySeconds = 1;
  int _countVersion = 0;

  bool get isMarkingRead => _writeRequest != null;
  Object? get readError => _readError;
  bool get isReadRateLimited =>
      _service.session?.notificationReadCooldown.isLimited(
        _service.session?.scope.userId,
      ) ??
      false;

  void _onReadCooldownChanged() {
    if (!_disposed) notifyListeners();
  }

  bool get canMarkRead =>
      !_disposed && !requiresLogin && !isMarkingRead && !isReadRateLimited;

  /// 通知页存续且应用处于前台时启用，后台和 dispose 不保留重连任务。
  void setRealtime(bool enabled) {
    if (_disposed || _realtime == enabled) return;
    _realtime = enabled;
    _stopStream();
    if (enabled) _connectStream();
  }

  void _stopStream() {
    _reconnect?.cancel();
    _reconnect = null;
    _streamRequest?.cancel();
    _streamRequest = null;
    unawaited(_streamSubscription?.cancel());
    _streamSubscription = null;
    _streamRefreshPending = false;
  }

  void _expire() {
    _expired = true;
    _stopStream();
    _invalidateRequests();
    _writeRequest?.cancel();
    _writeRequest = null;
    _readError = null;
    _failedRead = null;
    _isLoading = false;
    _identity = Object();
    _clearContent();
    notifyListeners();
  }

  void _connectStream() {
    if (_disposed || !_realtime || requiresLogin) return;
    final session = _service.session!;
    final scope = session.scope;
    final request = _streamRequest = CancelToken();
    var first = true;
    bool current() =>
        !_disposed &&
        identical(_streamRequest, request) &&
        session.isCurrent(scope);
    void disconnected([Object? error]) {
      if (!current()) return;
      _stopStream();
      if (error is NodeLocApiException && error.statusCode == 401) {
        _expire();
        return;
      }
      var delay = Duration(seconds: _retrySeconds);
      _retrySeconds = (_retrySeconds * 2).clamp(1, 60);
      if (error is NodeLocApiException &&
          error.retryAfter != null &&
          error.retryAfter! > delay) {
        delay = error.retryAfter!;
      }
      _reconnect = Timer(delay, _connectStream);
    }

    _streamSubscription = _service
        .unreadStream(cancelToken: request, scope: scope)
        .listen(
          (count) {
            if (!current()) return;
            final changed = _unread != count;
            _unread = count;
            _countVersion++;
            if (first || changed) {
              _streamRefreshPending = true;
              _refreshAfterStream();
            }
            first = false;
            // 只有收到有效事件才说明连接恢复，握手后立即断开仍继续退避。
            _retrySeconds = 1;
            notifyListeners();
          },
          onError: disconnected,
          onDone: disconnected,
        );
  }

  void _refreshAfterStream() {
    if (!_streamRefreshPending || _request != null || isMarkingRead) return;
    _streamRefreshPending = false;
    unawaited(refresh(preserveUnread: true));
  }

  Future<void> retryMarkRead() async {
    final failed = _failedRead;
    if (failed != null) await markRead(id: failed.id, upToId: failed.upToId);
  }

  Future<void> markRead({int? id, int? upToId}) async {
    if (!canMarkRead) return;
    final session = _service.session!;
    final scope = session.scope;
    final request = _writeRequest = CancelToken();
    bool current() =>
        !_disposed &&
        identical(_writeRequest, request) &&
        session.isCurrent(scope);
    _invalidateRequests();
    _isLoading = false;
    _readError = null;
    _failedRead = null;
    notifyListeners();
    try {
      await _service.markRead(
        id: id,
        upToId: upToId,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      _writeRequest = null;
      _streamRefreshPending = false;
      // 204 不包含总数，重新查询而不是根据可见页推算未读数。
      await refresh();
    } on Exception catch (error) {
      if (!current()) return;
      if (error is NodeLocApiException && error.statusCode == 401) {
        _expire();
        return;
      }
      _readError = error;
      _failedRead = (id: id, upToId: upToId);
      if (error is NodeLocApiException && error.statusCode == 429) {
        session.notificationReadCooldown.start(
          scope.userId!,
          error.retryAfter ?? const Duration(seconds: 60),
        );
      }
    } finally {
      if (current()) {
        _writeRequest = null;
        notifyListeners();
        _refreshAfterStream();
      }
    }
  }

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
    if (_disposed || isMarkingRead || _filter == filter) {
      return Future<void>.value();
    }
    _filter = filter;
    return refresh();
  }

  Future<void> refresh({bool preserveUnread = false}) {
    if (_disposed || isMarkingRead) return Future<void>.value();
    final count = _unread;
    _invalidateRequests();
    _identity = Object();
    _clearContent();
    if (preserveUnread) _unread = count;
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
    if (!_disposed &&
        !isMarkingRead &&
        !requiresLogin &&
        hasMore &&
        _request == null) {
      await _fetch(before: _nextBefore);
    }
  }

  void _onSessionChanged() {
    _stopStream();
    _writeRequest?.cancel();
    _writeRequest = null;
    _readError = null;
    _failedRead = null;
    _retrySeconds = 1;
    _countVersion++;
    _expired = false;
    unawaited(refresh());
    _connectStream();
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
    final countVersion = _countVersion;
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
      if (countVersion == _countVersion) _unread = page.unread;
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
        _expire();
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
        _refreshAfterStream();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _service.session?.notificationReadCooldown.removeListener(
      _onReadCooldownChanged,
    );
    _service.session?.removeListener(_onSessionChanged);
    _stopStream();
    _writeRequest?.cancel();
    _writeRequest = null;
    _invalidateRequests();
    super.dispose();
  }
}
