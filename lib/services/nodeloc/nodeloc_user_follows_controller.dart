import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_user_follows.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_users_service.dart';

/// 关系分页使用服务端原始 since；边界重复去重，游标不前进时停止。
final class NodeLocUserFollowsController extends ChangeNotifier {
  NodeLocUserFollowsController(
    this._service,
    this.username,
    this.kind, {
    this.limit = 20,
  }) {
    _service.session?.addListener(_sessionChanged);
  }

  final NodeLocUsersService _service;
  final String username;
  final NodeLocUserFollowKind kind;
  final int limit;
  List<NodeLocFollowUser> _items = const [];
  String? _before;
  DateTime? _boundary;
  CancelToken? _request;
  Timer? _cooldown;
  Exception? _error;
  bool _hasPage = false;
  Object _identity = Object();

  List<NodeLocFollowUser> get items => _items;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get busy => _request != null;
  bool get loading => busy && !_hasPage;
  bool get hasPage => _hasPage;
  bool get hasMore => _before != null;
  bool get rateLimited => _cooldown != null;

  Future<void> refresh() async {
    if (rateLimited) return;
    _request?.cancel();
    _request = null;
    _identity = Object();
    _items = const [];
    _before = null;
    _boundary = null;
    _hasPage = false;
    await _load();
  }

  Future<void> loadMore() async {
    if (!busy && !rateLimited && hasMore) await _load();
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
      final page = await _service.follows(
        username,
        kind,
        before: _before,
        limit: limit,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      _hasPage = true;
      _items = List.unmodifiable(
        {
          for (final user in _items) user.username: user,
          for (final user in page.users) user.username: user,
        }.values,
      );
      final last = page.users.lastOrNull;
      final advances =
          last != null &&
          (_boundary == null || last.since.isBefore(_boundary!));
      _before = page.users.length >= limit && advances
          ? last.sinceCursor
          : null;
      _boundary = last?.since;
    } on Exception catch (error) {
      if (!current()) return;
      if (error is NodeLocApiException &&
          (error.statusCode == 401 || error.statusCode == 403)) {
        _identity = Object();
        _items = const [];
        _before = null;
        _boundary = null;
        _hasPage = false;
      }
      if (error is NodeLocApiException && error.statusCode == 429) {
        _cooldown = Timer(error.retryAfter ?? const Duration(seconds: 30), () {
          _cooldown = null;
          notifyListeners();
        });
      }
      _error = error;
    } finally {
      if (current()) {
        _request = null;
        notifyListeners();
      }
    }
  }

  void _sessionChanged() {
    _cooldown?.cancel();
    _cooldown = null;
    unawaited(refresh());
  }

  @override
  void dispose() {
    _service.session?.removeListener(_sessionChanged);
    _request?.cancel();
    _request = null;
    _cooldown?.cancel();
    super.dispose();
  }
}
