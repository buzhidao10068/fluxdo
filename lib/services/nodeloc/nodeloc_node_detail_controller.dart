import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_node_detail.dart';
import '../../models/nodeloc_node_notification.dart';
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
  NodeLocNodeNotification? _notification;
  Exception? _notificationError;
  CancelToken? _notificationRequest;

  NodeLocNodeDetail? get detail => _detail;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  bool get canSetNotification => _service.session?.scope.userId != null;
  bool get isNotificationPending => _notificationRequest != null;

  // 详情回读字段尚未确认；仅展示本页收到的有效写入响应，不推断默认等级。
  NodeLocNodeNotification? get notification => _notification;
  Exception? get notificationError => _notificationError;

  Future<void> setNotification(NodeLocNodeNotificationLevel level) async {
    final session = _service.session;
    final scope = session?.scope;
    if (!canSetNotification || scope == null || isNotificationPending) return;
    final request = _notificationRequest = CancelToken();
    bool isCurrent() =>
        identical(_notificationRequest, request) && session!.isCurrent(scope);
    _notificationError = null;
    notifyListeners();
    try {
      final result = await _service.setNotification(
        slug,
        level: level,
        scope: scope,
        cancelToken: request,
      );
      if (isCurrent()) _notification = result;
    } on Exception catch (error) {
      if (isCurrent()) _notificationError = error;
    } finally {
      if (isCurrent()) {
        _notificationRequest = null;
        notifyListeners();
      }
    }
  }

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

  void _clearNotification() {
    _notificationRequest?.cancel();
    _notificationRequest = null;
    _notification = null;
    _notificationError = null;
  }

  void _onSessionChanged() {
    _clearNotification();
    unawaited(refresh());
  }

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _clearNotification();
    _request?.cancel();
    _request = null;
    super.dispose();
  }
}
