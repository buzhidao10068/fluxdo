import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_user_profile.dart';
import 'nodeloc_api_exception.dart';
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
  Exception? _followError;
  bool _changingFollow = false;
  Timer? _followCooldown;

  NodeLocUserProfile? get profile => _profile;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  Exception? get followError => _followError;
  bool get changingFollow => _changingFollow;
  bool get canChangeFollow =>
      !_isLoading &&
      !_changingFollow &&
      _followCooldown == null &&
      _service.session?.scope.userId != null &&
      _service.session!.scope.userId != _profile?.id &&
      _profile?.viewerFollowing != null;

  Future<void> toggleFollow() async {
    if (!canChangeFollow) return;
    final session = _service.session!;
    final scope = session.scope;
    final desired = !_profile!.viewerFollowing!;
    final request = _request = CancelToken();
    bool current() => identical(_request, request) && session.isCurrent(scope);
    _changingFollow = true;
    _followError = null;
    notifyListeners();
    try {
      await _service.setFollowing(
        username,
        desired,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      // 写入已完成，回读失败时只提供刷新，不能重放关系写操作。
      _profile = null;
      _isLoading = true;
      notifyListeners();
      final profile = await _service.detail(
        username,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      _profile = profile;
      if (profile.viewerFollowing != desired) {
        _followError = const FormatException('NodeLoc 关注状态回读不一致');
      }
    } on Exception catch (error) {
      if (!current()) return;
      _followError = error;
      if (_profile == null) _error = error;
      if (error is NodeLocApiException && error.statusCode == 429) {
        _followCooldown = Timer(
          error.retryAfter ?? const Duration(seconds: 30),
          () {
            _followCooldown = null;
            notifyListeners();
          },
        );
      }
    } finally {
      if (current()) {
        _request = null;
        _changingFollow = false;
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refresh() async {
    if (_changingFollow) return;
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
    _followError = null;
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

  void _onSessionChanged() {
    _changingFollow = false;
    _followError = null;
    _followCooldown?.cancel();
    _followCooldown = null;
    unawaited(refresh());
  }

  @override
  void dispose() {
    _service.session?.removeListener(_onSessionChanged);
    _request?.cancel();
    _request = null;
    _followCooldown?.cancel();
    super.dispose();
  }
}
