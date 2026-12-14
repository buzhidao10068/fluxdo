import 'dart:async';

import 'package:dio/dio.dart';

import 'nodeloc_api_exception.dart';
import 'nodeloc_session.dart';
import 'nodeloc_topic_detail_service.dart';

final class NodeLocTopicReadProgress {
  NodeLocTopicReadProgress(this._service, this.topicId, this._scope) {
    _service.session!.addListener(_cancel);
  }

  final NodeLocTopicDetailService _service;
  final NodeLocSessionScope _scope;
  final int topicId;
  final _cancelToken = CancelToken();
  final _done = Completer<void>();
  int _seconds = 0;
  int _postNumber = 0;
  int _sentPost = 0;
  int _elapsed = 0;
  bool _end = false;
  bool _sentEnd = false;
  bool _sending = false;
  bool _pending = false;
  bool _closing = false;
  int _failures = 0;
  Timer? _retry;

  void observe(int postNumber, {required bool end}) {
    if (_closing || _done.isCompleted || postNumber <= 0) return;
    if (postNumber > _postNumber) _postNumber = postNumber;
    if (end) _end = true;
    if (_sentPost == 0 && !_sending && _retry == null) flush();
  }

  void tick({required bool active}) {
    if (_closing || _done.isCompleted || _postNumber == 0) return;
    _elapsed++;
    if (active) _seconds++;
    if (_elapsed == 3 || _elapsed % 30 == 0) flush();
  }

  void flush() {
    if (_done.isCompleted || _postNumber == 0) return;
    if (_seconds == 0 && _postNumber == _sentPost && _end == _sentEnd) return;
    if (_sending || _retry != null) {
      _pending = true;
      return;
    }
    unawaited(_send());
  }

  Future<void> _send() async {
    _sending = true;
    _pending = false;
    final seconds = _seconds;
    final postNumber = _postNumber;
    final end = _end;
    _seconds = 0;
    try {
      await _service.reportRead(
        topicId: topicId,
        postNumber: postNumber,
        seconds: seconds,
        end: end,
        scope: _scope,
        cancelToken: _cancelToken,
      );
      _sentPost = postNumber;
      _sentEnd = end;
      _failures = 0;
    } on Exception catch (error) {
      if (_done.isCompleted) return;
      final transient =
          error is NodeLocTransportException ||
          error is NodeLocApiException &&
              (error.statusCode == 408 ||
                  error.statusCode == 429 ||
                  error.statusCode >= 500 && error.statusCode < 600);
      if (!transient || _closing && _failures > 0) {
        _finish();
        return;
      }
      _seconds += seconds;
      _failures++;
      final retryExponent = (_failures - 1).clamp(0, 4).toInt();
      final delay = Duration(seconds: 2 << retryExponent);
      final retryAfter = error is NodeLocApiException ? error.retryAfter : null;
      final wait = retryAfter != null && retryAfter > delay
          ? retryAfter
          : delay;
      _retry = Timer(wait, () {
        _retry = null;
        flush();
      });
    } finally {
      _sending = false;
      if (!_done.isCompleted && _retry == null) {
        if (_pending || _closing) flush();
        if (_closing && !_sending) _finish();
      }
    }
  }

  Future<void> close() {
    _closing = true;
    flush();
    if (!_sending && _retry == null) _finish();
    return _done.future;
  }

  void _cancel() {
    _cancelToken.cancel();
    _finish();
  }

  void _finish() {
    if (_done.isCompleted) return;
    _retry?.cancel();
    _service.session!.removeListener(_cancel);
    _done.complete();
  }
}
