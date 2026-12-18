import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_topic_detail.dart';
import '../../models/nodeloc_topic.dart';
import '../../models/nodeloc_reply.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_polls_controller.dart';
import 'nodeloc_topic_detail_service.dart';
import 'nodeloc_topic_read_progress.dart';

enum NodeLocPostLocation { found, missing, failed, cancelled }

/// 刷新或会话变化后立即释放旧正文和权限，忽略旧请求的迟到响应。
final class NodeLocTopicDetailController extends ChangeNotifier {
  NodeLocTopicDetailController(this._service, this.topicId) {
    _service.session?.addListener(_onSessionChanged);
    _service.session?.userBlockChanges.addListener(_onUserBlockChanged);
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
  final _polls = <int, NodeLocPollsController>{};
  final _bookmarkRequests = <int, CancelToken>{};
  final _bookmarkErrors = <int, Exception>{};
  final _unconfirmed = <int>{};
  final _confirmedDuringPagination = <int, bool>{};
  final _votesDuringPagination = <int, NodeLocPostVote>{};
  final _voteRequests = <int, ({CancelToken token, Completer<void> done})>{};
  final _voteErrors = <int, Exception>{};
  final _rejectedVotes = <int>{};
  final _voteCooldowns = <int, ({Timer timer, int seconds})>{};
  ({CancelToken token, Completer<void> done})? _answerRequest;
  ({int postId, Exception error})? _answerError;
  bool _answerRejected = false;
  ({CancelToken token, Completer<void> done})? _followRequest;
  Exception? _followError;
  bool _followRejected = false;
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

  NodeLocPollsController pollsFor(int postId) => _polls.putIfAbsent(
    postId,
    () => NodeLocPollsController(
      _service,
      postId,
      requestIdentity: _identity,
      isRejected: _rejectedVotes.contains,
      onActionRejection: (postId, error, identity) async {
        _rejectedVotes.add(postId);
        await handleActionRejection(error, requestIdentity: identity);
      },
    ),
  );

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
    final writes = [..._finishingReads, ..._pendingPostWrites];
    return writes.isEmpty ? null : Future.wait(writes);
  }

  final _managementWrites = <Future<void>>{};

  void trackManagementWrite(Future<void> write) {
    // 跟踪网络请求的结束，不把页面的错误处理或刷新纳入等待链。
    final settled = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _managementWrites.add(settled);
    unawaited(settled.whenComplete(() => _managementWrites.remove(settled)));
  }

  List<Future<void>> get _pendingPostWrites => [
    ?_followRequest?.done.future,
    ..._managementWrites,
    ?pendingBookmarkWrites,
    for (final polls in _polls.values) ...polls.pending,
    ?_answerRequest?.done.future,
    for (final request in _voteRequests.values) request.done.future,
  ];

  Future<void>? get pendingBookmarkWrites {
    final scope = _service.session?.scope;
    return scope == null
        ? null
        : _service.bookmarks.pendingWrites(scope, topicId: topicId);
  }

  bool bookmarkBusy(int postId) => _bookmarkRequests.containsKey(postId);
  Exception? bookmarkError(int postId) => _bookmarkErrors[postId];
  bool bookmarkUnconfirmed(int postId) => _unconfirmed.contains(postId);

  void _clearPostState() {
    for (final polls in _polls.values) {
      polls.dispose();
    }
    _polls.clear();
    for (final request in _bookmarkRequests.values) {
      request.cancel();
    }
    _bookmarkRequests.clear();
    _bookmarkErrors.clear();
    _unconfirmed.clear();
    _postCursors.clear();
    _confirmedDuringPagination.clear();
    _votesDuringPagination.clear();
    _voteErrors.clear();
    _answerError = null;
  }

  void _resetVotes({required bool cancelWrites}) {
    if (cancelWrites) {
      for (final request in _voteRequests.values) {
        request.token.cancel();
      }
    }
    _voteRequests.clear();
    for (final cooldown in _voteCooldowns.values) {
      cooldown.timer.cancel();
    }
    _voteCooldowns.clear();
  }

  void _startVoteCooldown(int postId, Duration? retryAfter) {
    final wait = retryAfter ?? const Duration(seconds: 30);
    final seconds = (wait.inMicroseconds / Duration.microsecondsPerSecond)
        .ceil();
    if (seconds <= 0) return;
    final timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (timer.tick >= seconds) {
        timer.cancel();
        _voteCooldowns.remove(postId);
      }
      notifyListeners();
    });
    _voteCooldowns[postId] = (timer: timer, seconds: seconds);
  }

  int? voteRetrySeconds(int postId) {
    final cooldown = _voteCooldowns[postId];
    return cooldown == null ? null : cooldown.seconds - cooldown.timer.tick;
  }

  bool voteBusy(int postId) => _voteRequests.containsKey(postId);
  Exception? voteError(int postId) => _voteErrors[postId];

  bool isOwnPost(NodeLocTopicPost post) =>
      post.authorId != null && post.authorId == _service.session?.scope.userId;

  bool canToggleVote(NodeLocTopicPost post) =>
      signedIn &&
      !isOwnPost(post) &&
      permissions.allowVoteRequest &&
      _actionError?.statusCode != 401 &&
      !_rejectedVotes.contains(post.id) &&
      !_voteCooldowns.containsKey(post.id) &&
      NodeLocVoteDirection.supports(post.vote?.viewerVote) &&
      !voteUnconfirmed(post.id) &&
      !voteBusy(post.id);

  bool voteUnconfirmed(int postId) {
    final error = _voteErrors[postId];
    return error != null &&
        (error is! NodeLocApiException || error.statusCode >= 500);
  }

  Future<NodeLocVoteReputation?> toggleVote(
    NodeLocTopicPost post,
    NodeLocVoteDirection direction,
  ) async {
    final session = _service.session;
    final postId = post.id;
    if (session == null ||
        !canToggleVote(post) ||
        _detail?.posts.contains(post) != true) {
      return null;
    }
    final identity = _identity;
    final scope = session.scope;
    final request = (token: CancelToken(), done: Completer<void>());
    _voteRequests[postId] = request;
    bool current() =>
        identical(identity, _identity) && session.isCurrent(scope);
    _voteErrors.remove(postId);
    NodeLocApiException? rejection;
    try {
      final write = _service.setVote(
        postId: postId,
        value: post.vote!.viewerVote == direction.value ? 0 : direction.value,
        scope: scope,
        cancelToken: request.token,
      );
      notifyListeners();
      final result = await write;
      if (!current()) return null;
      final actual = result.vote;
      if (isLoadingMore) _votesDuringPagination[postId] = actual;
      final latest = _detail!.posts.firstWhere((item) => item.id == postId);
      _detail = _detail!.appendReply(latest.withViewerState(vote: actual));
      return result.reputation;
    } on Exception catch (error) {
      if (!session.isCurrent(scope) || _voteRequests[postId] != request) {
        return null;
      }
      if (error is NodeLocApiException && error.statusCode == 429) {
        _startVoteCooldown(postId, error.retryAfter);
        return null;
      }
      if (!current() && !(_isLoading && _actionError != null)) return null;
      if (error is NodeLocApiException &&
          (error.statusCode == 401 || error.statusCode == 403)) {
        _rejectedVotes.add(postId);
        if (current()) {
          rejection = error;
        } else if (error.statusCode == 401) {
          _actionError = error;
        }
      } else if (current()) {
        _voteErrors[postId] = error;
      }
    } finally {
      if (_voteRequests[postId] == request) _voteRequests.remove(postId);
      request.done.complete();
      if (current()) notifyListeners();
    }
    if (rejection != null) {
      await handleActionRejection(rejection, requestIdentity: identity);
    }
    return null;
  }

  bool get answerBusy => _answerRequest != null;

  bool get followBusy => _followRequest != null;
  Exception? get followError => _followError;
  bool get canSetFollow =>
      signedIn &&
      _detail != null &&
      !isLoadingMore &&
      !followBusy &&
      _followError == null &&
      !_followRejected &&
      _actionError?.statusCode != 401;

  Future<void> setFollowLevel(NodeLocTopicFollowLevel level) async {
    final session = _service.session;
    final detail = _detail;
    if (session == null || detail == null || !canSetFollow) return;
    final identity = _identity;
    final scope = session.scope;
    final request = (token: CancelToken(), done: Completer<void>());
    _followRequest = request;
    _followError = null;
    bool current() =>
        identical(identity, _identity) && session.isCurrent(scope);
    NodeLocApiException? rejection;
    try {
      final write = _service.setFollowLevel(
        topicId: detail.topic.id,
        level: level,
        scope: scope,
        cancelToken: request.token,
      );
      notifyListeners();
      await write;
      if (!current()) return;
      final fresh = await _service.detail(
        detail.topic.id,
        limit: 1,
        scope: scope,
        cancelToken: request.token,
      );
      if (!current()) return;
      if (fresh.topic.followLevel == null) {
        throw const FormatException('NodeLoc 主题关注状态缺失');
      }
      // 只合并已回读的主题信息，保留已加载楼层、阅读位置与分页游标。
      _detail = _detail!.withTopic(fresh.topic);
    } on Exception catch (error) {
      if (!session.isCurrent(scope) || _followRequest != request) return;
      if (!current() && !(_isLoading && _actionError != null)) return;
      if (error is NodeLocApiException &&
          (error.statusCode == 401 || error.statusCode == 403)) {
        _followRejected = true;
        if (current()) {
          rejection = error;
        } else if (error.statusCode == 401) {
          _actionError = error;
        }
      } else if (current()) {
        _followError = error;
      }
    } finally {
      if (_followRequest == request) _followRequest = null;
      request.done.complete();
      if (current()) notifyListeners();
    }
    if (rejection != null) {
      await handleActionRejection(rejection, requestIdentity: identity);
    }
  }

  Exception? answerError(int postId) =>
      _answerError?.postId == postId ? _answerError?.error : null;

  bool canManageAnswer(NodeLocTopicPost post) {
    final answer = _detail?.answer;
    return signedIn &&
        !_answerRejected &&
        _answerError == null &&
        _actionError?.statusCode != 401 &&
        post.answerCandidate &&
        answer != null &&
        answer.canAccept &&
        (!answer.hasAnswer || answer.matches(post));
  }

  Future<void> setAccepted(
    NodeLocTopicPost post, {
    required bool accepted,
  }) async {
    final session = _service.session;
    final detail = _detail;
    if (session == null ||
        detail == null ||
        answerBusy ||
        !canManageAnswer(post) ||
        !detail.posts.contains(post) ||
        detail.answer!.matches(post) == accepted) {
      return;
    }
    final identity = _identity;
    final scope = session.scope;
    final request = (token: CancelToken(), done: Completer<void>());
    _answerRequest = request;
    bool current() =>
        identical(identity, _identity) && session.isCurrent(scope);
    NodeLocApiException? rejection;
    try {
      final write = _service.setAccepted(
        postId: post.id,
        accepted: accepted,
        scope: scope,
        cancelToken: request.token,
      );
      notifyListeners();
      await write;
      if (!current()) return;
      final fresh = await _service.detail(
        detail.topic.id,
        limit: 1,
        scope: scope,
        cancelToken: request.token,
      );
      if (!current()) return;
      final answer = fresh.answer;
      if (answer == null) throw const FormatException('无法确认采纳状态');
      _detail = _detail!.withAnswer(answer);
    } on Exception catch (error) {
      if (!session.isCurrent(scope) || _answerRequest != request) return;
      if (!current() && !(_isLoading && _actionError != null)) return;
      if (error is NodeLocApiException &&
          (error.statusCode == 401 || error.statusCode == 403)) {
        _answerRejected = true;
        if (current()) {
          rejection = error;
        } else if (error.statusCode == 401) {
          _actionError = error;
        }
      } else if (current()) {
        _answerError = (postId: post.id, error: error);
      }
    } finally {
      if (_answerRequest == request) _answerRequest = null;
      request.done.complete();
      if (current()) notifyListeners();
    }
    if (rejection != null) {
      await handleActionRejection(rejection, requestIdentity: identity);
    }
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
      _detail = _detail!.appendReply(
        latest.withViewerState(bookmarked: actual),
      );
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
    final pending = _pendingPostWrites;
    if (actionError == null) {
      _rejectedVotes.clear();
      _answerRejected = false;
      _followRejected = false;
      _followError = null;
    }
    _clearPostState();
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
    if (actionError == null || _actionError?.statusCode != 401) {
      _actionError = actionError;
    }
    _isLoading = true;
    _isMerged = false;
    _mergedPostNumber = null;
    notifyListeners();
    try {
      if (pending.isNotEmpty) await Future.wait(pending);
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
    if (_followRequest case final follow?) {
      final identity = _identity;
      return follow.done.future.then((_) {
        if (identical(identity, _identity)) return loadMore();
      });
    }
    if (_pageLoad case final pending?) return pending;
    if (!hasMore || _request != null) {
      return Future<void>.value();
    }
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
      final latestAnswer = _detail!.answer;
      _detail = _detail!.append(
        page,
        confirmedBookmarks: _confirmedDuringPagination,
        confirmedVotes: _votesDuringPagination,
      );
      if (latestAnswer != null && !identical(previous.answer, latestAnswer)) {
        _detail = _detail!.withAnswer(
          NodeLocAnswer(
            latestAnswer.canAccept && page.answer?.canAccept == true,
            postId: latestAnswer.postId,
            postNumber: latestAnswer.postNumber,
          ),
        );
      }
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
        _clearPostState();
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
        _votesDuringPagination.clear();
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

  void _onUserBlockChanged() => unawaited(refresh());

  void _onSessionChanged() {
    _finishReading();
    for (final polls in _polls.values) {
      polls.cancelWrites();
    }
    _resetVotes(cancelWrites: true);
    _answerRequest?.token.cancel();
    _answerRequest = null;
    _followRequest?.token.cancel();
    unawaited(refresh());
  }

  @override
  void dispose() {
    _finishReading();
    _service.session?.removeListener(_onSessionChanged);
    _service.session?.userBlockChanges.removeListener(_onUserBlockChanged);
    _resetVotes(cancelWrites: false);
    _clearPostState();
    _identity = Object();
    _request?.cancel();
    _request = null;
    super.dispose();
  }
}
