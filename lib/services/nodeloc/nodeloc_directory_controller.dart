import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_node.dart';
import 'nodeloc_nodes_service.dart';

typedef NodeLocDirectoryEntry = ({NodeLocNode node, int depth});

/// 分页只在当前关键词和会话内有效。旧请求即使返回，也不能更新目录。
final class NodeLocDirectoryController extends ChangeNotifier {
  NodeLocDirectoryController(this._service) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocNodesService _service;
  final _nodesById = <int, NodeLocNode>{};
  final _usedCursors = <String>{};
  List<NodeLocDirectoryEntry> _entries = const [];
  String _query = '';
  String? _nextCursor;
  Object _identity = Object();
  Timer? _searchTimer;
  CancelToken? _request;
  bool _isLoading = true;
  bool _initialFailed = false;
  bool _loadMoreFailed = false;

  List<NodeLocDirectoryEntry> get entries => _entries;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  bool get initialFailed => _initialFailed;
  bool get loadMoreFailed => _loadMoreFailed;
  bool get hasMore => _nextCursor != null;
  bool get isLoadingMore => _request != null && hasMore;

  void setQuery(String value) {
    final query = value.trim();
    if (_query == query) return;
    _query = query;
    _reset();
    _searchTimer = Timer(const Duration(milliseconds: 300), () {
      _searchTimer = null;
      unawaited(_fetch(null));
    });
    notifyListeners();
  }

  Future<void> refresh() {
    _reset();
    return _fetch(null);
  }

  Future<void> loadMore() async {
    final cursor = _nextCursor;
    if (cursor != null && _request == null) {
      await _fetch(cursor);
    }
  }

  void _onSessionChanged() => unawaited(refresh());

  void _invalidateRequests() {
    _searchTimer?.cancel();
    _searchTimer = null;
    _request?.cancel();
    _request = null;
  }

  void _reset() {
    _invalidateRequests();
    _identity = Object();
    _nodesById.clear();
    _usedCursors.clear();
    _entries = const [];
    _nextCursor = null;
    _isLoading = true;
    _initialFailed = false;
    _loadMoreFailed = false;
  }

  Future<void> _fetch(String? cursor) async {
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    final query = _query;
    bool isCurrent() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));

    _loadMoreFailed = false;
    notifyListeners();
    try {
      final page = await _service.list(
        query: query,
        cursor: cursor,
        scope: scope,
        cancelToken: request,
      );
      if (!isCurrent()) return;

      for (final node in page.nodes) {
        // 更新节点数据而不改变首次出现的顺序。
        _nodesById[node.id] = node;
      }
      _entries = _buildEntries(_nodesById);
      if (cursor != null) _usedCursors.add(cursor);
      final next = page.nextCursor;
      _nextCursor = next == null || next.isEmpty || _usedCursors.contains(next)
          ? null
          : next;
    } on Exception {
      if (!isCurrent()) return;
      if (cursor == null) {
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

  /// 父子关系来自 ID；同级保留首次出现的顺序。搜索或分页缺少父节点时，
  /// 先在根层展示，等父节点进入目录后再归到其下。环里的节点只显示一次。
  static List<NodeLocDirectoryEntry> _buildEntries(
    Map<int, NodeLocNode> nodesById,
  ) {
    final children = <int?, List<NodeLocNode>>{};
    for (final node in nodesById.values) {
      final parent = nodesById.containsKey(node.parentId)
          ? node.parentId
          : null;
      (children[parent] ??= []).add(node);
    }

    final entries = <NodeLocDirectoryEntry>[];
    final visited = <int>{};
    void walk(NodeLocNode root) {
      final stack = <NodeLocDirectoryEntry>[(node: root, depth: 0)];
      while (stack.isNotEmpty) {
        final entry = stack.removeLast();
        if (!visited.add(entry.node.id)) continue;
        entries.add(entry);
        final descendants = children[entry.node.id];
        if (descendants == null) continue;
        for (final child in descendants.reversed) {
          stack.add((node: child, depth: entry.depth + 1));
        }
      }
    }

    for (final root in children[null] ?? const <NodeLocNode>[]) {
      walk(root);
    }
    for (final node in nodesById.values) {
      if (!visited.contains(node.id)) walk(node);
    }
    return List.unmodifiable(entries);
  }

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _invalidateRequests();
    super.dispose();
  }
}
