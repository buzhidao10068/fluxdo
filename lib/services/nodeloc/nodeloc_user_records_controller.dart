import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_user_records.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_users_service.dart';

/// 每个栏目独立持有分页状态，身份切换同步清除旧记录。
final class NodeLocUserRecordsController extends ChangeNotifier {
  NodeLocUserRecordsController(this._service, this.username, this.kind) {
    _service.session?.addListener(_sessionChanged);
  }

  final NodeLocUsersService _service;
  final String username;
  final NodeLocUserRecordKind kind;
  List<NodeLocUserRecord> _items = const [];
  final _seenCursors = <String>{};
  int? _offset;
  String? _cursor;
  CancelToken? _request;
  Timer? _cooldown;
  int _retryAfterSeconds = 0;
  Exception? _error;
  bool _hasPage = false;
  bool _private = false;
  Object _identity = Object();

  List<NodeLocUserRecord> get items => _items;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get isPrivate => _private;
  bool get busy => _request != null;
  bool get loading => busy && !_hasPage;
  bool get hasPage => _hasPage;
  bool get hasMore => !_private && (_offset != null || _cursor != null);
  int get retryAfterSeconds => _retryAfterSeconds;

  Future<void> refresh() async {
    if (_retryAfterSeconds > 0) return;
    _request?.cancel();
    _request = null;
    _identity = Object();
    _items = const [];
    _offset = null;
    _cursor = null;
    _seenCursors.clear();
    _hasPage = false;
    _private = false;
    await _load();
  }

  Future<void> loadMore() async {
    if (!busy && _retryAfterSeconds == 0 && hasMore) await _load();
  }

  Future<void> _load() async {
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool current() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));
    _error = null;
    notifyListeners();
    try {
      final page = await _service.records(
        username,
        kind,
        offset: _offset,
        cursor: _cursor,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      _hasPage = true;
      _private = page.isPrivate;
      // 主题与帖子即使数字 id 相同，也不是同一条记录。
      _items = _private
          ? const []
          : List.unmodifiable(
              {
                for (final item in _items) (item.isTopic, item.id): item,
                for (final item in page.items) (item.isTopic, item.id): item,
              }.values,
            );
      switch (page) {
        case NodeLocUserOffsetPage(:final nextOffset):
          _offset = nextOffset != null && nextOffset > (_offset ?? 0)
              ? nextOffset
              : null;
        case NodeLocUserCursorPage(:final nextCursor):
          _cursor = nextCursor != null && _seenCursors.add(nextCursor)
              ? nextCursor
              : null;
      }
    } on Exception catch (error) {
      if (!current()) return;
      if (error is NodeLocApiException &&
          (error.statusCode == 401 || error.statusCode == 403)) {
        _identity = Object();
        _items = const [];
        _offset = null;
        _cursor = null;
        _hasPage = false;
      }
      if (error is NodeLocApiException && error.statusCode == 429) {
        _startCooldown(error.retryAfter);
      }
      _error = error;
    } finally {
      if (current()) {
        _request = null;
        notifyListeners();
      }
    }
  }

  void _startCooldown(Duration? retryAfter) {
    final duration = retryAfter ?? const Duration(seconds: 30);
    final seconds = (duration.inMilliseconds / 1000).ceil().clamp(1, 86400);
    _retryAfterSeconds = seconds;
    _cooldown?.cancel();
    _cooldown = Timer.periodic(const Duration(seconds: 1), (timer) {
      _retryAfterSeconds--;
      if (_retryAfterSeconds <= 0) {
        _retryAfterSeconds = 0;
        timer.cancel();
        _cooldown = null;
      }
      notifyListeners();
    });
  }

  void _sessionChanged() {
    _cooldown?.cancel();
    _cooldown = null;
    _retryAfterSeconds = 0;
    unawaited(refresh());
  }

  @override
  void dispose() {
    _service.session?.removeListener(_sessionChanged);
    _request?.cancel();
    _request = null;
    _cooldown?.cancel();
    _cooldown = null;
    super.dispose();
  }
}
