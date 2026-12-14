import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_topic_detail.dart';
import '../../models/nodeloc_reply.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_topic_detail_service.dart';
import 'nodeloc_topic_read_progress.dart';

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
  NodeLocApiException? _actionError;
  CancelToken? _request;
  Future<void>? _pageLoad;
  Object _identity = Object();
  bool _isLoading = true;
  bool _isMerged = false;
  int? _mergedPostNumber;
  final _postCursors = <int, int>{};
  final _bookmarkRequests = <int, CancelToken>{};
  final _bookmarkErrors = <int, Exception>{};
  final _unconfirmed = <int>{};
  final _confirmedDuringPagination = <int, bool>{};
  NodeLocTopicReadProgress? _reading;
  final _finishingReads = <Future<void>>{};

  NodeLocTopicDetail? get detail => _detail;
  Exception? get error => _error;
  Exception? get loadMoreError => _loadMoreError;
  NodeLocApiException? get actionError => _actionError;
  NodeLocTopicPermissions get permissions =>
      _detail?.permissions ?? const NodeLocTopicPermissions();
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => !_isLoading && _request != null;
  bool get hasMore => _detail?.nextAfter != null;
  bool get isMerged => _isMerged;
  int? get mergedPostNumber => _mergedPostNumber;
  bool get signedIn => _service.session?.scope.userId != null;

  void observeReading(
    NodeLocTopicDetail visibleDetail,
    int index, {
    required bool atBottom,
  }) {
    if (!signedIn || !identical(_detail, visibleDetail)) return;
    final target = visibleDetail.topic.id;
    if (_reading?.topicId != target) {
      _finishReading();
      _reading = NodeLocTopicReadProgress(
        _service,
        target,
        _service.session!.scope,
      );
    }
    final posts = visibleDetail.posts;
    _reading!.observe(
      posts[index].postNumber,
      end: atBottom && index == posts.length - 1 && !hasMore && !isLoadingMore,
    );
  }

  void tickReading({required bool active}) => _reading?.tick(active: active);

  void flushReading() => _reading?.flush();

  void _finishReading() {
    final pending = _reading?.close();
    _reading = null;
    if (pending == null) return;
    _finishingReads.add(pending);
    unawaited(pending.whenComplete(() => _finishingReads.remove(pending)));
  }

  Future<void>? finishWrites() {
    _finishReading();
    final writes = [..._finishingReads, ?pendingBookmarkWrites];
    return writes.isEmpty ? null : Future.wait(writes);
  }

  Future<void>? get pendingBookmarkWrites {
    final scope = _service.session?.scope;
    return scope == null
        ? null
        : _service.bookmarks.pendingWrites(scope, topicId: topicId);
  }

  bool bookmarkBusy(int postId) => _bookmarkRequests.containsKey(postId);
  Exception? bookmarkError(int postId) => _bookmarkErrors[postId];
  bool bookmarkUnconfirmed(int postId) => _unconfirmed.contains(postId);

  void _clearBookmarks() {
    for (final request in _bookmarkRequests.values) {
      request.cancel();
    }
    _bookmarkRequests.clear();
    _bookmarkErrors.clear();
    _unconfirmed.clear();
    _postCursors.clear();
    _confirmedDuringPagination.clear();
  }

  Future<void> toggleBookmark(NodeLocTopicPost post) async {
    final session = _service.session;
    final detail = _detail;
    final postId = post.id;
    final bookmarked = post.viewerBookmarked;
    if (session == null ||
        !signedIn ||
        detail == null ||
        bookmarked == null ||
        bookmarkBusy(postId) ||
        !detail.posts.contains(post)) {
      return;
    }
    final scope = session.scope;
    final identity = _identity;
    final request = _bookmarkRequests[postId] = CancelToken();
    bool current() =>
        identical(_bookmarkRequests[postId], request) &&
        session.isCurrent(scope);
    _bookmarkErrors.remove(postId);
    try {
      final write = _unconfirmed.contains(postId)
          ? null
          : _service.bookmarks.setBookmark(
              topicId: topicId,
              postId: postId,
              bookmarked: !bookmarked,
              scope: scope,
            );
      notifyListeners();
      if (write != null) {
        await write;
        if (!current()) return;
        _unconfirmed.add(postId);
      }
      final actual = await _service.readBookmark(
        topicId: detail.topic.id,
        postId: postId,
        after: _postCursors[postId],
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      _unconfirmed.remove(postId);
      if (isLoadingMore) _confirmedDuringPagination[postId] = actual;
      final latest = _detail!.posts.firstWhere((item) => item.id == postId);
      _detail = _detail!.appendReply(latest.withBookmark(actual));
    } on Exception catch (error) {
      if (!current()) return;
      _bookmarkErrors[postId] = error;
      if (error is NodeLocApiException) {
        await handleActionRejection(error, requestIdentity: identity);
      } else {
        _unconfirmed.add(postId);
      }
    } finally {
      if (current()) {
        _bookmarkRequests.remove(postId);
        notifyListeners();
      }
    }
  }

  Future<void> refresh() => _refresh();

  /// 写请求发起前捕获 identity，拒绝后只刷新同一页面会话的权限。
  /// 调用方仍负责呈现原操作失败，此入口仅重新读取详情。
  Future<void> handleActionRejection(
    NodeLocApiException error, {
    required Object requestIdentity,
  }) async {
    if (!identical(requestIdentity, _identity) ||
        (error.statusCode != 401 && error.statusCode != 403)) {
      return;
    }
    await _refresh(actionError: error);
  }

  /// 仅将当前详情会话的成功回复并入已加载帖子，保留原分页游标。
  bool applyReply(
    NodeLocReplyResult result, {
    required Object requestIdentity,
  }) {
    if (!identical(requestIdentity, _identity) || _detail == null) return false;
    final post = result.post;
    if (!result.held && post != null) _detail = _detail!.appendReply(post);
    notifyListeners();
    return true;
  }

  Future<void> _refresh({NodeLocApiException? actionError}) async {
    flushReading();
    _clearBookmarks();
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
    _actionError = actionError;
    _isLoading = true;
    _isMerged = false;
    _mergedPostNumber = null;
    final pending = pendingBookmarkWrites;
    notifyListeners();
    try {
      if (pending != null) await pending;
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
      _detail = _detail!.append(
        page,
        confirmedBookmarks: _confirmedDuringPagination,
      );
      for (final post in page.posts) {
        _postCursors[post.id] = after;
      }
    } on Exception catch (error) {
      if (!isCurrent()) return;
      if (error is NodeLocApiException &&
          (error.statusCode == 401 ||
              error.statusCode == 403 ||
              error.statusCode == 404)) {
        // 读取被拒绝后立即撤销旧正文和权限，由用户重试重新确认访问。
        _identity = Object();
        _clearBookmarks();
        _pageLoad = null;
        _detail = null;
        _error = error;
        _actionError = null;
      } else {
        _loadMoreError = error;
      }
    } finally {
      if (isCurrent()) {
        _confirmedDuringPagination.clear();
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

  void _onSessionChanged() {
    _finishReading();
    unawaited(refresh());
  }

  @override
  void dispose() {
    _finishReading();
    _service.session?.removeListener(_onSessionChanged);
    _clearBookmarks();
    _identity = Object();
    _request?.cancel();
    _request = null;
    super.dispose();
  }
}
