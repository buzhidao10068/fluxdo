import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_topic_detail.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_topic_detail_service.dart';

enum NodeLocPostLocation { found, missing, failed, cancelled }

/// 刷新或会话变化后立即释放旧正文和权限，忽略旧请求的迟到响应。
final class NodeLocTopicDetailController extends ChangeNotifier {
  NodeLocTopicDetailController(this._service, this.topicId) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocTopicDetailService _service;
  final int topicId;
  NodeLocTopicDetail? _detail;
  Exception? _error;
  Exception? _loadMoreError;
  CancelToken? _request;
  Future<void>? _pageLoad;
  Object _identity = Object();
  bool _isLoading = true;
  bool _isMerged = false;
  int? _mergedPostNumber;

  NodeLocTopicDetail? get detail => _detail;
  Exception? get error => _error;
  Exception? get loadMoreError => _loadMoreError;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => !_isLoading && _request != null;
  bool get hasMore => _detail?.nextAfter != null;
  bool get isMerged => _isMerged;
  int? get mergedPostNumber => _mergedPostNumber;

  Future<void> refresh() async {
    _request?.cancel();
    _pageLoad = null;
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));

    _identity = Object();
    _detail = null;
    _error = null;
    _loadMoreError = null;
    _isLoading = true;
    _isMerged = false;
    _mergedPostNumber = null;
    notifyListeners();
    try {
      var targetId = topicId;
      final visited = <int>{topicId};
      while (isCurrent()) {
        try {
          final detail = await _service.detail(
            targetId,
            scope: scope,
            cancelToken: request,
          );
          if (isCurrent()) _detail = detail.append(detail);
          break;
        } on NodeLocApiException catch (error) {
          if (!isCurrent()) return;
          if (!error.isMerged) rethrow;
          _isMerged = true;
          final target = error.mergedTarget;
          if (target == null || !visited.add(target.topicId)) rethrow;
          targetId = target.topicId;
          _mergedPostNumber = target.postNumber;
        }
      }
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

  Future<void> loadMore() {
    if (_pageLoad case final pending?) return pending;
    if (!hasMore || _request != null) return Future<void>.value();
    final identity = _identity;
    final pending = _fetchMore();
    _pageLoad = pending;
    return pending.whenComplete(() {
      if (identical(identity, _identity)) _pageLoad = null;
    });
  }

  Future<void> _fetchMore() async {
    final previous = _detail!;
    final after = previous.nextAfter!;
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));

    _loadMoreError = null;
    notifyListeners();
    try {
      final page = await _service.detail(
        previous.topic.id,
        after: after,
        scope: scope,
        cancelToken: request,
      );
      if (!isCurrent()) return;
      if (page.nextAfter != null && page.nextAfter! <= after) {
        throw const FormatException('NodeLoc 楼层分页游标未前进');
      }
      _detail = previous.append(page);
    } on Exception catch (error) {
      if (isCurrent()) _loadMoreError = error;
    } finally {
      if (isCurrent()) {
        _request = null;
        notifyListeners();
      }
    }
  }

  Future<NodeLocPostLocation> locatePost(int postNumber) async {
    if (postNumber <= 0) throw ArgumentError.value(postNumber, 'postNumber');
    final identity = _identity;
    while (identical(identity, _identity) && _detail != null) {
      if (_detail!.posts.any((post) => post.postNumber == postNumber)) {
        return NodeLocPostLocation.found;
      }
      if (!hasMore) return NodeLocPostLocation.missing;
      await loadMore();
      if (identical(identity, _identity) && _loadMoreError != null) {
        return NodeLocPostLocation.failed;
      }
    }
    return NodeLocPostLocation.cancelled;
  }

  void _onSessionChanged() => unawaited(refresh());

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _identity = Object();
    _request?.cancel();
    _request = null;
    super.dispose();
  }
}
