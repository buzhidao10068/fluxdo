import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_tag.dart';
import 'nodeloc_tags_service.dart';

/// 标签目录按关键词重新读取，不为未定义分页的端点生成游标。
final class NodeLocTagsController extends ChangeNotifier {
  NodeLocTagsController(this._service, {this.node}) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocTagsService _service;
  final String? node;
  List<NodeLocTag> _tags = const [];
  String _query = '';
  Object _identity = Object();
  Timer? _searchTimer;
  CancelToken? _request;
  bool _isLoading = true;
  Object? _error;
  final _following = <String, bool>{};
  final _followErrors = <String, Object>{};
  final _followRequests = <String, CancelToken>{};

  List<NodeLocTag> get tags => _tags;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  Object? get error => _error;
  bool get canFollow => _service.session?.scope.userId != null;

  // 目录未提供账号关系字段，未知状态不能按未关注处理。
  bool? following(String name) => _following[name];
  Object? followError(String name) => _followErrors[name];
  bool isFollowingPending(String name) => _followRequests.containsKey(name);

  Future<void> setFollowing(String name, bool following) async {
    final session = _service.session;
    final scope = session?.scope;
    if (!canFollow || scope == null || isFollowingPending(name)) return;
    final request = _followRequests[name] = CancelToken();
    bool isCurrent() =>
        identical(_followRequests[name], request) && session!.isCurrent(scope);
    _followErrors.remove(name);
    notifyListeners();
    try {
      final result = await _service.setFollowing(
        name,
        following: following,
        scope: scope,
        cancelToken: request,
      );
      if (isCurrent()) _following[name] = result;
    } on Exception catch (error) {
      if (isCurrent()) _followErrors[name] = error;
    } finally {
      if (isCurrent()) {
        _followRequests.remove(name);
        notifyListeners();
      }
    }
  }

  void setQuery(String value) {
    final query = value.trim();
    if (_query == query) return;
    _query = query;
    _reset();
    _searchTimer = Timer(const Duration(milliseconds: 300), () {
      _searchTimer = null;
      unawaited(_fetch());
    });
    notifyListeners();
  }

  Future<void> refresh() {
    _reset();
    return _fetch();
  }

  void _clearFollows() {
    for (final request in _followRequests.values) {
      request.cancel();
    }
    _followRequests.clear();
    _following.clear();
    _followErrors.clear();
  }

  void _onSessionChanged() {
    _clearFollows();
    unawaited(refresh());
  }

  void _invalidateRequests() {
    _searchTimer?.cancel();
    _searchTimer = null;
    _request?.cancel();
    _request = null;
  }

  void _reset() {
    _invalidateRequests();
    _identity = Object();
    _tags = const [];
    _error = null;
    _isLoading = true;
  }

  Future<void> _fetch() async {
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));

    notifyListeners();
    try {
      final slug = node;
      final tags = slug != null && _query.isEmpty
          ? await _service.forNode(slug, scope: scope, cancelToken: request)
          : await _service.list(
              query: _query,
              node: slug,
              scope: scope,
              cancelToken: request,
            );
      if (isCurrent()) _tags = tags;
    } on Exception catch (error) {
      if (isCurrent()) _error = error;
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
    _clearFollows();
    _invalidateRequests();
    super.dispose();
  }
}
