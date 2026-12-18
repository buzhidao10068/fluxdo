import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_node_review.dart';
import 'nodeloc_node_review_service.dart';
import 'nodeloc_session.dart';

/// 切换账号时清除旧审核队列，并丢弃迟到的服务端响应。
final class NodeLocNodeReviewController extends ChangeNotifier {
  NodeLocNodeReviewController(this._service, this.slug) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocNodeReviewService _service;
  final String slug;
  NodeLocNodeReviewQueue? _queue;
  Exception? _error;
  CancelToken? _request;
  Object _identity = Object();
  bool _isLoading = true;

  NodeLocNodeReviewQueue? get queue => _queue;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  bool get canReview => _service.session?.scope.userId != null;

  Future<void> refresh() async {
    _request?.cancel();
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));

    _identity = Object();
    _queue = null;
    _error = null;
    _isLoading = true;
    notifyListeners();
    try {
      if (scope == null) throw const NodeLocStaleSessionException();
      final queue = await _service.list(
        slug,
        scope: scope,
        cancelToken: request,
      );
      if (isCurrent()) _queue = queue;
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

  void _onSessionChanged() => unawaited(refresh());

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _request?.cancel();
    _request = null;
    super.dispose();
  }
}
