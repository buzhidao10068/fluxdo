import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_node_detail.dart';
import '../../models/nodeloc_node_notification.dart';
import 'nodeloc_nodes_service.dart';

enum NodeLocNodeRelation { membership, favorite, block }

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
  final _relationRequests = <NodeLocNodeRelation, CancelToken>{};
  final _relationErrors = <NodeLocNodeRelation, Exception>{};
  bool? _favorite;
  bool? _blocked;
  CancelToken? _blockRead;

  bool? relationValue(NodeLocNodeRelation relation) => switch (relation) {
    NodeLocNodeRelation.membership => _detail?.node.joined,
    NodeLocNodeRelation.favorite => _favorite,
    NodeLocNodeRelation.block => _blocked,
  };
  bool isRelationPending(NodeLocNodeRelation relation) =>
      _relationRequests.containsKey(relation);
  Exception? relationError(NodeLocNodeRelation relation) =>
      _relationErrors[relation];

  Future<void> setRelation(NodeLocNodeRelation relation, bool enabled) async {
    final session = _service.session;
    final scope = session?.scope;
    if (scope?.userId == null || isRelationPending(relation)) return;
    final request = _relationRequests[relation] = CancelToken();
    bool isCurrent() =>
        identical(_relationRequests[relation], request) &&
        session!.isCurrent(scope!);
    _relationErrors.remove(relation);
    if (relation == NodeLocNodeRelation.block) {
      _blockRead?.cancel();
      _blockRead = null;
    }
    notifyListeners();
    try {
      switch (relation) {
        case NodeLocNodeRelation.membership:
          await _service.setMembership(
            slug,
            joined: enabled,
            scope: scope!,
            cancelToken: request,
          );
          if (!isCurrent()) return;
          await refresh();
          if (isCurrent() && _error != null) {
            _relationErrors[relation] = _error!;
          }
        case NodeLocNodeRelation.favorite:
          final result = await _service.setFavorite(
            slug,
            favorite: enabled,
            scope: scope!,
            cancelToken: request,
          );
          if (isCurrent()) _favorite = result;
        case NodeLocNodeRelation.block:
          final result = await _service.setBlocked(
            slug,
            blocked: enabled,
            scope: scope!,
            cancelToken: request,
          );
          if (isCurrent()) _blocked = result;
      }
    } on Exception catch (error) {
      if (isCurrent()) {
        _relationErrors[relation] = error;
        // 写入可能已到达服务端，失败后不保留未经回读的旧状态。
        if (relation == NodeLocNodeRelation.favorite) _favorite = null;
        if (relation == NodeLocNodeRelation.block) _blocked = null;
        if (relation == NodeLocNodeRelation.membership) await refresh();
      }
    } finally {
      if (isCurrent()) {
        _relationRequests.remove(relation);
        notifyListeners();
      }
    }
  }

  Future<void> _readBlocked() async {
    final session = _service.session;
    final scope = session?.scope;
    if (scope?.userId == null || isRelationPending(NodeLocNodeRelation.block)) {
      return;
    }
    _blockRead?.cancel();
    final request = _blockRead = CancelToken();
    bool isCurrent() =>
        identical(_blockRead, request) && session!.isCurrent(scope!);
    _blocked = null;
    try {
      final result = await _service.isNodeBlocked(
        slug,
        scope: scope!,
        cancelToken: request,
      );
      if (isCurrent()) {
        _blocked = result;
        _relationErrors.remove(NodeLocNodeRelation.block);
      }
    } on Exception catch (error) {
      if (isCurrent()) _relationErrors[NodeLocNodeRelation.block] = error;
    } finally {
      if (isCurrent()) {
        _blockRead = null;
        notifyListeners();
      }
    }
  }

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
      if (isCurrent()) {
        _detail = detail;
        unawaited(_readBlocked());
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

  void _clearNotification() {
    _notificationRequest?.cancel();
    _notificationRequest = null;
    _notification = null;
    _notificationError = null;
  }

  void _onSessionChanged() {
    _clearNotification();
    _clearRelations();
    unawaited(refresh());
  }

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _clearNotification();
    _clearRelations();
    _request?.cancel();
    _request = null;
    super.dispose();
  }

  void _clearRelations() {
    for (final request in _relationRequests.values) {
      request.cancel();
    }
    _relationRequests.clear();
    _relationErrors.clear();
    _blockRead?.cancel();
    _blockRead = null;
    _favorite = null;
    _blocked = null;
  }
}
