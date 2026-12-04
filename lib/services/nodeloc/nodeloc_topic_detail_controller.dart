import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_topic_detail.dart';
import 'nodeloc_topic_detail_service.dart';

/// 刷新或会话变化后立即释放旧正文和权限，忽略旧请求的迟到响应。
final class NodeLocTopicDetailController extends ChangeNotifier {
  NodeLocTopicDetailController(this._service, this.topicId) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocTopicDetailService _service;
  final int topicId;
  NodeLocTopicDetail? _detail;
  Exception? _error;
  CancelToken? _request;
  Object _identity = Object();
  bool _isLoading = true;

  NodeLocTopicDetail? get detail => _detail;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get isLoading => _isLoading;

  Future<void> refresh() async {
    _request?.cancel();
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));

    _identity = Object();
    _detail = null;
    _error = null;
    _isLoading = true;
    notifyListeners();
    try {
      final detail = await _service.detail(
        topicId,
        scope: scope,
        cancelToken: request,
      );
      if (isCurrent()) _detail = detail;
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
