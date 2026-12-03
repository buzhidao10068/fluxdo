import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_node_detail.dart';
import 'nodeloc_nodes_service.dart';

/// 身份变化和刷新都会释放旧详情，迟到响应不能重新展示旧权限。
final class NodeLocNodeDetailController extends ChangeNotifier {
  NodeLocNodeDetailController(this._service, this.slug) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocNodesService _service;
  final String slug;
  NodeLocNodeDetail? _detail;
  Exception? _error;
  CancelToken? _request;
  Object _identity = Object();
  bool _isLoading = true;

  NodeLocNodeDetail? get detail => _detail;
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
        slug,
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
