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
  Exception? _blockError;
  bool _changingBlock = false;
  bool _blockReadbackPending = false;
  Timer? _blockCooldown;

  NodeLocUserProfile? get profile => _profile;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  Exception? get followError => _followError;
  bool get changingFollow => _changingFollow;
  Exception? get blockError => _blockError;
  bool get changingBlock => _changingBlock;
  bool get changingRelation => _changingFollow || _changingBlock;
  bool get blockReadbackPending => _blockReadbackPending;
  bool get canChangeBlock =>
      !_isLoading &&
      !changingRelation &&
      _blockCooldown == null &&
      _service.session?.scope.userId != null &&
      _service.session!.scope.userId != _profile?.id &&
      _profile?.viewerBlocked != null;
  bool get canChangeFollow =>
      !_isLoading &&
      !changingRelation &&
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

  Future<void> toggleBlock() async {
    if (!canChangeBlock) return;
    final session = _service.session!;
    final scope = session.scope;
    final desired = !_profile!.viewerBlocked!;
    final request = _request = CancelToken();
    bool current() => identical(_request, request) && session.isCurrent(scope);
    _changingBlock = true;
    _blockError = null;
    _blockReadbackPending = false;
    notifyListeners();
    try {
      await _service.setBlocked(
        username,
        desired,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      // 完整回读关系和计数，不假设屏蔽会取消关注或过滤内容。
      _profile = null;
      _isLoading = true;
      _blockReadbackPending = true;
      notifyListeners();
      final profile = await _service.detail(
        username,
        scope: scope,
        cancelToken: request,
      );
      if (!current()) return;
      _profile = profile;
      _blockReadbackPending = false;
      if (profile.viewerBlocked != desired) {
        _blockError = const FormatException('NodeLoc 屏蔽状态回读不一致');
      }
    } on Exception catch (error) {
      if (!current()) return;
      _blockError = error;
      if (_profile == null) _error = error;
      if (error is NodeLocApiException && error.statusCode == 429) {
        _blockCooldown = Timer(
          error.retryAfter ?? const Duration(seconds: 30),
          () {
            _blockCooldown = null;
            notifyListeners();
          },
        );
      }
    } finally {
      if (current()) {
        _request = null;
        _changingBlock = false;
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refresh() async {
    if (changingRelation) return;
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
    _blockError = null;
    _blockReadbackPending = false;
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
    _changingBlock = false;
    _blockError = null;
    _blockReadbackPending = false;
    _blockCooldown?.cancel();
    _blockCooldown = null;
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
    _blockCooldown?.cancel();
    super.dispose();
  }
}
