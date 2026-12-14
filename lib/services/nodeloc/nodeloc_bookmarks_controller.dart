import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_bookmark.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_bookmarks_service.dart';

final class NodeLocBookmarksController extends ChangeNotifier {
  NodeLocBookmarksController(this._service) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocBookmarksService _service;
  final _seenCursors = <int>{};
  List<NodeLocBookmark> _items = const [];
  int? _before;
  CancelToken? _request;
  Exception? _error;
  Object _identity = Object();

  List<NodeLocBookmark> get items => _items;
  Object get identity => _identity;
  Exception? get error => _error;
  bool get requiresLogin => _service.session?.scope.userId == null;
  bool get hasMore => _before != null;
  bool get isLoading => _request != null && _items.isEmpty;
  bool get isLoadingMore => _request != null && _items.isNotEmpty;

  void _clear() {
    _identity = Object();
    _items = const [];
    _before = null;
    _seenCursors.clear();
    _error = null;
  }

  void _onSessionChanged() => unawaited(refresh());

  Future<void> refresh() async {
    _request?.cancel();
    _request = null;
    _clear();
    if (requiresLogin) {
      notifyListeners();
      return;
    }
    await _load();
  }

  Future<void> loadMore() async {
    if (!hasMore || _request != null || requiresLogin) return;
    await _load();
  }

  Future<void> _load() async {
    final session = _service.session!;
    final scope = session.scope;
    final request = _request = CancelToken();
    bool current() => identical(request, _request) && session.isCurrent(scope);
    _error = null;
    notifyListeners();
    try {
      if (_service.pendingWrites(scope) case final pending?) {
        await pending;
        if (!current()) return;
      }
      final page = await _service.list(
        scope: scope,
        before: _before,
        cancelToken: request,
      );
      if (!current()) return;
      final byId = {
        for (final item in _items) item.id: item,
        for (final item in page.bookmarks) item.id: item,
      };
      _items = List.unmodifiable(byId.values);
      final next = page.nextBefore;
      _before =
          page.bookmarks.isNotEmpty && next != null && _seenCursors.add(next)
          ? next
          : null;
    } on Exception catch (error) {
      if (!current()) return;
      if (error is NodeLocApiException &&
          (error.statusCode == 401 || error.statusCode == 403)) {
        _clear();
      }
      _error = error;
    } finally {
      if (current()) {
        _request = null;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _request?.cancel();
    _request = null;
    _clear();
    super.dispose();
  }
}
