import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_achievement.dart';
import 'nodeloc_users_service.dart';

/// 设计依据: docs/nodeloc-achievements.md §会话与请求生命周期。
final class NodeLocAchievementsController extends ChangeNotifier {
  NodeLocAchievementsController(
    this._service,
    this.username,
    this.isOwnProfile,
  ) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocUsersService _service;
  final String username;
  final bool Function() isOwnProfile;
  NodeLocAchievements? _own;
  NodeLocUserAchievements? _public;
  Exception? _error;
  CancelToken? _request;
  Object _identity = Object();
  bool _isLoading = true;
  String? _busyKey;

  NodeLocAchievements? get own => _own;
  NodeLocUserAchievements? get public => _public;
  Exception? get error => _error;
  Object get identity => _identity;
  bool get isLoading => _isLoading;
  String? get busyKey => _busyKey;
  bool get canPin =>
      isOwnProfile() &&
      (_own?.maxShowcase ?? 0) > 0 &&
      _service.session?.scope.userId != null;

  bool canPinAchievement(NodeLocAchievement achievement) {
    if (!canPin || achievement.key == null || achievement.unlocked != true) {
      return false;
    }
    if (achievement.pinned == true) return true;
    final own = _own;
    return own != null && own.showcase.length < (own.maxShowcase ?? 0);
  }

  List<NodeLocAchievement> get items => isOwnProfile()
      ? (_own?.achievements ?? const [])
      : (_public?.showcase ?? const []);

  Future<void> refresh() async {
    _request?.cancel();
    final request = _request = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool current() =>
        identical(_request, request) &&
        !request.isCancelled &&
        (scope == null || session!.isCurrent(scope));
    _identity = Object();
    _own = null;
    _public = null;
    _error = null;
    _busyKey = null;
    _isLoading = true;
    notifyListeners();
    try {
      if (isOwnProfile()) {
        if (scope == null || scope.userId == null) {
          throw StateError('成就需要登录');
        }
        final own = await _service.achievements(
          scope: scope,
          cancelToken: request,
        );
        if (current()) _own = own;
      } else {
        final public = await _service.userAchievements(
          username,
          scope: scope,
          cancelToken: request,
        );
        if (current()) _public = public;
      }
    } on Exception catch (error) {
      if (current()) _error = error;
    } finally {
      if (current()) {
        _request = null;
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> setPinned(NodeLocAchievement achievement, bool pinned) async {
    final key = achievement.key;
    final session = _service.session;
    if (key == null ||
        session == null ||
        session.scope.userId == null ||
        _busyKey != null ||
        _isLoading ||
        !canPinAchievement(achievement)) {
      return;
    }
    final request = _request = CancelToken();
    final scope = session.scope;
    bool current() =>
        identical(_request, request) &&
        !request.isCancelled &&
        session.isCurrent(scope);
    _busyKey = key;
    _error = null;
    notifyListeners();
    try {
      await _service.setAchievementPinned(
        key,
        pinned,
        scope: scope,
        cancelToken: request,
      );
      if (current()) {
        _busyKey = null;
        await refresh();
      }
    } on Exception catch (error) {
      if (current()) _error = error;
    } finally {
      if (identical(_request, request)) {
        _request = null;
        _busyKey = null;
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
