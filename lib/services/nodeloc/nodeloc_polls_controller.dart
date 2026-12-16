import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_poll.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_session.dart';
import 'nodeloc_topic_detail_service.dart';

final class NodeLocPollsController extends ChangeNotifier {
  NodeLocPollsController(
    this._service,
    this.postId, {
    required Object requestIdentity,
    required bool Function(int pollId) isRejected,
    required Future<void> Function(
      int pollId,
      NodeLocApiException error,
      Object identity,
    )
    onActionRejection,
  }) : _requestIdentity = requestIdentity,
       _isRejected = isRejected,
       _onActionRejection = onActionRejection,
       _scope = _service.session?.scope {
    unawaited(_load());
  }

  final NodeLocTopicDetailService _service;
  final Object _requestIdentity;
  final bool Function(int) _isRejected;
  final Future<void> Function(int, NodeLocApiException, Object)
  _onActionRejection;
  final NodeLocSessionScope? _scope;
  final int postId;
  final _read = CancelToken();
  final _writes = <int, ({CancelToken token, Completer<void> done})>{};
  final _errors = <int, Exception>{};
  final _polls = <String, NodeLocPoll>{};
  Timer? _cooldown;
  Exception? loadError;
  bool loading = true;

  bool get _current =>
      !_read.isCancelled &&
      (_scope == null || _service.session!.isCurrent(_scope));
  Iterable<Future<void>> get pending =>
      _writes.values.map((request) => request.done.future);
  NodeLocPoll? poll(String name) => _polls[name];
  bool get limited => _cooldown?.isActive == true;
  bool busy(NodeLocPoll poll) => _writes.containsKey(poll.id);
  Exception? error(NodeLocPoll poll) => _errors[poll.id];

  bool canVote(NodeLocPoll poll) =>
      _current &&
      _scope?.userId != null &&
      identical(_polls[poll.name], poll) &&
      !limited &&
      !busy(poll) &&
      !_isRejected(poll.id) &&
      poll.canVote &&
      !poll.isClosed &&
      switch (error(poll)) {
        null || NodeLocApiException(statusCode: 422 || 429) => true,
        _ => false,
      };

  void _limit(Exception error) {
    if (error is! NodeLocApiException || error.statusCode != 429) return;
    _cooldown?.cancel();
    _cooldown = Timer(error.retryAfter ?? const Duration(seconds: 60), () {
      _errors.removeWhere(
        (_, error) => error is NodeLocApiException && error.statusCode == 429,
      );
      notifyListeners();
    });
  }

  Future<void> _load() async {
    try {
      final polls = await _service.getPostPolls(
        postId: postId,
        scope: _scope,
        cancelToken: _read,
      );
      if (_current) _polls.addAll(polls);
    } on Exception catch (error) {
      if (!_current) return;
      loadError = error;
      _limit(error);
    } finally {
      if (_current) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void retry() {
    if (!_current || loading || limited || loadError == null) return;
    loadError = null;
    loading = true;
    notifyListeners();
    unawaited(_load());
  }

  Future<void> submit(NodeLocPoll poll, Set<int> ids) async {
    if (!canVote(poll) || !poll.accepts(ids)) return;
    final request = (token: CancelToken(), done: Completer<void>());
    _writes[poll.id] = request;
    _errors.remove(poll.id);
    final submitted = ids.toList();
    NodeLocApiException? rejection;
    notifyListeners();
    try {
      final updated = await _service.setPollVotes(
        pollId: poll.id,
        optionIds: submitted,
        scope: _scope!,
        cancelToken: request.token,
      );
      if (!_current) return;
      if (updated.postId != postId || updated.name != poll.name) {
        throw const FormatException('NodeLoc 投票归属不匹配');
      }
      _polls[poll.name] = updated;
      if (updated.chosen.length != submitted.length ||
          !updated.chosen.containsAll(submitted)) {
        throw const FormatException('NodeLoc 未确认提交的选项');
      }
    } on Exception catch (error) {
      if (!_current) return;
      _errors[poll.id] = error;
      _limit(error);
      if (error is NodeLocApiException &&
          (error.statusCode == 401 || error.statusCode == 403)) {
        rejection = error;
      }
    } finally {
      _writes.remove(poll.id);
      request.done.complete();
      if (_current) notifyListeners();
    }
    if (rejection case final error?) {
      await _onActionRejection(poll.id, error, _requestIdentity);
    }
  }

  void cancelWrites() {
    for (final request in _writes.values) {
      request.token.cancel();
    }
  }

  @override
  void dispose() {
    _read.cancel();
    _cooldown?.cancel();
    super.dispose();
  }
}
