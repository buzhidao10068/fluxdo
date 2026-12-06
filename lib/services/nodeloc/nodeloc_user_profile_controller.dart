import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_user_profile.dart';
import 'nodeloc_users_service.dart';

/// 每次身份变化立即释放旧资料，避免隐私字段或关系状态跨账号残留。
final class NodeLocUserProfileController extends ChangeNotifier {
  NodeLocUserProfileController(this._service, this.username) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocUsersService _service;
  final String username;
  NodeLocUserProfile? _profile;
  Exception? _error;
  CancelToken? _request;
  Object _identity = Object();
  bool _isLoading = true;

  NodeLocUserProfile? get profile => _profile;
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
    _profile = null;
    _error = null;
    _isLoading = true;
    notifyListeners();
    try {
      final profile = await _service.detail(
        username,
        scope: scope,
        cancelToken: request,
      );
      if (isCurrent()) _profile = profile;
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
