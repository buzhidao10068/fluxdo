import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_group.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_groups_service.dart';

/// 目录或详情与成员独立读取，成员权限错误不遮盖可见的组介绍。
final class NodeLocGroupsController extends ChangeNotifier {
  NodeLocGroupsController(this._service, {this.groupName}) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocGroupsService _service;
  final String? groupName;
  List<NodeLocGroup> groups = const [];
  NodeLocGroup? group;
  List<NodeLocGroupMember> members = const [];
  Object identity = Object();
  Object? error;
  Object? membersError;
  bool loading = true;
  bool membersLoading = false;
  bool hasMore = false;
  int _page = 0;
  CancelToken? _request;
  CancelToken? _membersRequest;

  bool get membersHidden => switch (membersError) {
    NodeLocApiException(statusCode: 401 || 403 || 404) => true,
    _ => false,
  };

  void _onSessionChanged() => unawaited(refresh());

  Future<void> refresh() async {
    _cancel();
    identity = Object();
    groups = const [];
    group = null;
    members = const [];
    error = null;
    membersError = null;
    loading = true;
    membersLoading = false;
    hasMore = false;
    _page = 0;
    await Future.wait([retryInfo(), if (groupName != null) reloadMembers()]);
  }

  Future<void> retryInfo() async {
    _request?.cancel();
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool current() =>
        identical(_request, request) &&
        (scope == null || session!.isCurrent(scope));
    loading = true;
    error = null;
    notifyListeners();
    try {
      final name = groupName;
      if (name == null) {
        final result = await _service.list(scope: scope, cancelToken: request);
        if (current()) groups = result;
      } else {
        final result = await _service.detail(
          name,
          scope: scope,
          cancelToken: request,
        );
        if (current()) group = result;
      }
    } on Exception catch (failure) {
      if (current()) {
        error = failure;
        group = null;
        groups = const [];
      }
    } finally {
      if (current()) {
        _request = null;
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> reloadMembers() {
    _membersRequest?.cancel();
    _membersRequest = null;
    members = const [];
    membersError = null;
    membersLoading = false;
    _page = 0;
    hasMore = true;
    return loadMore();
  }

  Future<void> loadMore() async {
    final name = groupName;
    if (name == null || membersLoading || !hasMore) return;
    final request = _membersRequest = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    final requestedPage = _page + 1;
    bool current() =>
        identical(_membersRequest, request) &&
        (scope == null || session!.isCurrent(scope));
    membersLoading = true;
    membersError = null;
    notifyListeners();
    try {
      final result = await _service.members(
        name,
        page: requestedPage,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      if (result.page != requestedPage) {
        throw const FormatException('用户组成员响应页码与请求不一致');
      }
      final combined = {for (final member in members) member.username: member};
      for (final member in result.members) {
        combined[member.username] = member;
      }
      members = List.unmodifiable(combined.values);
      _page = result.page;
      hasMore = result.more;
    } on Exception catch (failure) {
      if (current()) {
        membersError = failure;
        if (membersHidden) {
          members = const [];
          _page = 0;
          hasMore = false;
        }
      }
    } finally {
      if (current()) {
        _membersRequest = null;
        membersLoading = false;
        notifyListeners();
      }
    }
  }

  void _cancel() {
    _request?.cancel();
    _membersRequest?.cancel();
    _request = null;
    _membersRequest = null;
  }

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _cancel();
    super.dispose();
  }
}
