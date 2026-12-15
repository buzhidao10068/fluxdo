import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_history.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_history_service.dart';

final class NodeLocHistoryController extends ChangeNotifier {
  NodeLocHistoryController(this._service) {
    _service.session?.addListener(_sessionChanged);
    _service.session?.historyCooldown.addListener(notifyListeners);
  }

  final NodeLocHistoryService _service;
  final _seen = <String>{};
  List<NodeLocHistoryItem> _items = const [];
  NodeLocHistoryPageData? _firstPage;
  String? _cursor;
  CancelToken? _request;
  Object _identity = Object();
  Exception? _error;
  bool _writing = false;
  bool _writeFailed = false;
  String? _undo;
  Timer? _expiry;

  List<NodeLocHistoryItem> get items => _items;
  Object get identity => _identity;
  Exception? get error => _error;
  bool get requiresLogin => _service.session?.scope.userId == null;
  bool get paused => _firstPage?.paused ?? false;
  int? get retentionDays => _firstPage?.retentionDays;
  bool get hasMore => _cursor != null;
  bool get busy => _request != null;
  bool get rateLimited {
    final session = _service.session;
    return session?.historyCooldown.isLimited(session.scope.userId) ?? false;
  }

  bool get canInteract => !busy && !rateLimited && !requiresLogin;
  bool get hasPage => _firstPage != null;
  bool get loading => busy && !hasPage;
  bool get loadingMore => busy && !_writing && hasPage;
  bool get writeFailed => _writeFailed;
  bool get hasUndo => _undo != null;
  bool get canUndo => hasUndo && !_writing && !rateLimited && !requiresLogin;

  void _setUndo(String? undo) {
    _expiry?.cancel();
    final seconds = _firstPage?.undoSeconds;
    _undo = seconds == null ? null : undo;
    if (_undo != null && seconds != null) {
      _expiry = Timer(Duration(seconds: seconds), () {
        _undo = null;
        notifyListeners();
      });
    }
  }

  void _resetList() {
    _identity = Object();
    _items = const [];
    _firstPage = null;
    _cursor = null;
    _seen.clear();
    _error = null;
    _writeFailed = false;
  }

  void _sessionChanged() {
    _writing = false;
    _setUndo(null);
    unawaited(_reload());
  }

  Future<void> refresh() async {
    if (_writing || rateLimited) return;
    await _reload();
  }

  Future<void> _reload() async {
    _request?.cancel();
    _request = null;
    _resetList();
    if (requiresLogin || rateLimited) {
      notifyListeners();
      return;
    }
    await _load();
  }

  Future<void> loadMore() async {
    if (hasMore && canInteract) await _load();
  }

  void _handleError(Exception error) {
    if (error is NodeLocApiException && error.statusCode == 429) {
      final session = _service.session!;
      session.historyCooldown.start(
        session.scope.userId!,
        error.retryAfter ?? const Duration(seconds: 30),
      );
    }
    if (error is NodeLocApiException &&
        (error.statusCode == 401 || error.statusCode == 403)) {
      _setUndo(null);
      _resetList();
    } else if (_writing) {
      _writeFailed = true;
      return;
    }
    _error = error;
  }

  Future<void> _load() async {
    final session = _service.session!;
    final scope = session.scope;
    final request = _request = CancelToken();
    bool current() => identical(_request, request) && session.isCurrent(scope);
    _error = null;
    notifyListeners();
    try {
      final page = await _service.list(
        scope: scope,
        cancelToken: request,
        cursor: _cursor,
      );
      if (!current()) return;
      _firstPage ??= page;
      final byId = {
        for (final item in _items) item.id: item,
        for (final item in page.items) item.id: item,
      };
      _items = List.unmodifiable(byId.values);
      final next = page.nextCursor;
      _cursor = next != null && _seen.add(next) ? next : null;
    } on Exception catch (error) {
      if (current()) _handleError(error);
    } finally {
      if (current()) {
        _request = null;
        notifyListeners();
      }
    }
  }

  Future<void> remove(NodeLocHistoryItem item) async {
    if (_items.contains(item)) await _write(recordId: item.id);
  }

  Future<void> clear() async {
    if (_items.isNotEmpty) await _write();
  }

  Future<void> undo() async {
    if (_undo case final token?) await _write(undo: token);
  }

  Future<void> _write({int? recordId, String? undo}) async {
    if (undo == null ? !canInteract : !canUndo) return;
    _request?.cancel();
    final session = _service.session!;
    final scope = session.scope;
    final request = _request = CancelToken();
    bool current() => identical(_request, request) && session.isCurrent(scope);
    _writing = true;
    _writeFailed = false;
    notifyListeners();
    try {
      if (undo != null) {
        await _service.restore(scope: scope, cancelToken: request, undo: undo);
        if (!current()) return;
        _setUndo(null);
      } else {
        final token = await _service.remove(
          scope: scope,
          cancelToken: request,
          recordId: recordId,
        );
        if (!current()) return;
        _setUndo(token);
      }
    } on Exception catch (error) {
      if (current()) _handleError(error);
      return;
    } finally {
      if (current()) {
        _writing = false;
        _request = null;
        notifyListeners();
      }
    }
    await refresh();
  }

  @override
  void dispose() {
    _service.session?.historyCooldown.removeListener(notifyListeners);
    _service.session?.removeListener(_sessionChanged);
    _request?.cancel();
    _request = null;
    _expiry?.cancel();
    super.dispose();
  }
}
