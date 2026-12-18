import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_topic.dart';
import 'nodeloc_topics_service.dart';

/// 刷新和会话切换废弃此前请求，按排序使用服务端游标或偏移分页。
final class NodeLocTopicsController extends ChangeNotifier {
  NodeLocTopicsController(
    this._service, {
    this._sort = NodeLocTopicSort.activity,
    this._node,
    this._tag,
  }) {
    _service.session?.addListener(_onSessionChanged);
    _service.session?.userBlockChanges.addListener(_onSessionChanged);
  }

  final NodeLocTopicsService _service;
  final _topicsById = <int, NodeLocTopic>{};
  final _usedCursors = <String>{};
  List<NodeLocTopic> _topics = const [];
  String? _nextCursor;
  int? _nextOffset;
  Object _identity = Object();
  CancelToken? _request;
  bool _isLoading = true;
  bool _initialFailed = false;
  bool _loadMoreFailed = false;
  NodeLocTopicSort _sort;
  String? _node;
  String? _tag;
  Object? _error;

  List<NodeLocTopic> get topics => _topics;
  NodeLocTopicSort get sort => _sort;
  String? get node => _node;
  String? get tag => _tag;
  Object? get error => _error;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  bool get initialFailed => _initialFailed;
  bool get loadMoreFailed => _loadMoreFailed;
  bool get hasMore => _nextCursor != null || _nextOffset != null;
  bool get isLoadingMore => _request != null && hasMore;

  Future<void> setSort(NodeLocTopicSort sort) {
    if (_sort == sort) return Future<void>.value();
    _sort = sort;
    return refresh();
  }

  Future<void> setNode(String? node) {
    if (_node == node) return Future<void>.value();
    _node = node;
    return refresh();
  }

  Future<void> setTag(String? tag) {
    if (_tag == tag) return Future<void>.value();
    _tag = tag;
    return refresh();
  }

  /// 搜索结果同时确定节点和标签，合并刷新避免中间筛选发出多余请求。
  Future<void> setFilters({String? node, String? tag}) {
    if (_node == node && _tag == tag) return Future<void>.value();
    _node = node;
    _tag = tag;
    return refresh();
  }

  Future<void> refresh() {
    _invalidateRequests();
    _identity = Object();
    _topicsById.clear();
    _usedCursors.clear();
    _topics = const [];
    _nextCursor = null;
    _nextOffset = null;
    _isLoading = true;
    _initialFailed = false;
    _loadMoreFailed = false;
    _error = null;
    return _fetch();
  }

  Future<void> loadMore() async {
    if (hasMore && _request == null) {
      await _fetch(cursor: _nextCursor, offset: _nextOffset);
    }
  }

  void _onSessionChanged() => unawaited(refresh());

  void _invalidateRequests() {
    _request?.cancel();
    _request = null;
  }

  Future<void> _fetch({String? cursor, int? offset}) async {
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));

    _loadMoreFailed = false;
    notifyListeners();
    try {
      final page = await _service.list(
        sort: _sort,
        node: _node,
        tag: _tag,
        cursor: cursor,
        offset: offset,
        scope: scope,
        cancelToken: request,
      );
      if (!isCurrent()) return;
      for (final topic in page.topics) {
        _topicsById[topic.id] = topic;
      }
      _topics = List.unmodifiable(_topicsById.values);
      if (_sort.usesOffset) {
        final next = page.nextOffset;
        // 排名可能变化，去重后的条数不参与偏移计算。
        _nextOffset = next != null && next > (offset ?? 0) ? next : null;
      } else {
        if (cursor != null) _usedCursors.add(cursor);
        final next = page.nextCursor;
        _nextCursor =
            next == null || next.isEmpty || _usedCursors.contains(next)
            ? null
            : next;
      }
    } on Exception catch (error) {
      if (!isCurrent()) return;
      if (cursor == null && offset == null) {
        _initialFailed = true;
        _error = error;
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
    _service.session?.userBlockChanges.removeListener(_onSessionChanged);
    _invalidateRequests();
    super.dispose();
  }
}
