import 'dart:async';

import 'package:dio/dio.dart';

import '../../models/nodeloc_bookmark.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

typedef _BookmarkWrite = ({int? topicId, Future<void> done});

final class NodeLocBookmarksService {
  const NodeLocBookmarksService(this._transport);

  static final _writes = Expando<Set<_BookmarkWrite>>();
  final NodeLocApiTransport _transport;
  NodeLocSession? get session => _transport.session;

  Future<void>? pendingWrites(NodeLocSessionScope scope, {int? topicId}) {
    final writes = _writes[scope];
    if (writes == null || writes.isEmpty) return null;
    final pending = [
      for (final write in writes)
        if (topicId == null ||
            write.topicId == null ||
            write.topicId == topicId)
          write.done,
    ];
    return pending.isEmpty ? null : Future.wait(pending);
  }

  void _requireLogin(NodeLocSessionScope scope) {
    if (session == null || scope.userId == null) {
      throw const NodeLocStaleSessionException();
    }
    session!.requireCurrent(scope);
  }

  Future<NodeLocBookmarkPage> list({
    required NodeLocSessionScope scope,
    int? before,
    int limit = 30,
    CancelToken? cancelToken,
  }) async {
    _requireLogin(scope);
    if (before != null && before <= 0) {
      throw ArgumentError.value(before, 'before');
    }
    if (limit <= 0) throw ArgumentError.value(limit, 'limit');
    final response = await _transport.requestJson(
      'GET',
      'bookmarks',
      queryParameters: {'before': ?before, 'limit': limit},
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    return NodeLocBookmarkPage.fromJson(response);
  }

  Future<void> setBookmark({
    int? topicId,
    required int postId,
    required bool bookmarked,
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    _requireLogin(scope);
    if (postId <= 0) throw ArgumentError.value(postId, 'postId');
    final activeSession = session!;
    final writes = _writes[scope] ??= <_BookmarkWrite>{};
    final done = Completer<void>();
    final write = (topicId: topicId, done: done.future);
    writes.add(write);
    final connection = cancelToken ?? CancelToken();
    void changed() {
      if (!activeSession.isCurrent(scope)) connection.cancel();
    }

    activeSession.addListener(changed);
    try {
      await _transport.requestJson(
        bookmarked ? 'PUT' : 'DELETE',
        'posts/$postId/bookmark',
        scope: scope,
        cancelToken: connection,
        expectedStatus: 204,
      );
    } finally {
      activeSession.removeListener(changed);
      writes.remove(write);
      done.complete();
    }
  }
}
