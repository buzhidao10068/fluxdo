import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_invites.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_invites_service.dart';
import 'nodeloc_session.dart';

/// 两个端点独立处理权限、加载和重试。
final class NodeLocInviteRead<T> {
  T? _value;
  Object? _error;
  CancelToken? _token;
  Timer? _timer;
  DateTime? _retryAt;
  T? get value => _value;
  Object? get error => _error;
  bool get busy => _token != null;
  bool get canRetry => _retryAt == null || !DateTime.now().isBefore(_retryAt!);

  void _clear() {
    _token?.cancel();
    _timer?.cancel();
    _token = null;
    _timer = null;
    _retryAt = null;
    _value = null;
    _error = null;
  }
}

final class NodeLocInvitesController extends ChangeNotifier {
  NodeLocInvitesController(this.service) : _scope = service.session.scope {
    service.session.addListener(_sessionChanged);
  }
  final NodeLocInvitesService service;
  final NodeLocSessionScope _scope;
  final invites = NodeLocInviteRead<NodeLocInvites>();
  final personal = NodeLocInviteRead<NodeLocPersonalInvites>();
  CancelToken? _saveToken;
  bool get savingCode => _saveToken != null;
  bool? lastCodeAvailable;
  Object? codeError;
  String? savedCode;
  bool _disposed = false;
  bool get invalidated =>
      _scope.userId == null || !service.session.isCurrent(_scope);

  Future<void> refresh() async {
    await Future.wait([loadInvites(), loadPersonal()]);
  }

  Future<void> loadInvites() => _load(
    invites,
    (token) => service.list(scope: _scope, cancelToken: token),
  );
  Future<void> loadPersonal() async {
    // 保存期间不读取个人邀请码，避免旧响应覆盖刚保存的状态。
    if (savingCode) return;
    await _load(
      personal,
      (token) => service.me(scope: _scope, cancelToken: token),
    );
  }

  Future<bool> saveCode(String code) async {
    if (_disposed || invalidated || savingCode || personal.busy) return false;
    final current = personal.value?.inviteCode;
    if (current?.canChange != true) return false;
    final token = CancelToken();
    _saveToken = token;
    lastCodeAvailable = null;
    codeError = null;
    savedCode = null;
    notifyListeners();
    try {
      final available = await service.checkCode(
        code: code,
        scope: _scope,
        cancelToken: token,
      );
      if (_disposed || invalidated) return false;
      lastCodeAvailable = available;
      if (!available) return false;
      final updated = await service.updateCode(
        code: code,
        scope: _scope,
        cancelToken: token,
      );
      if (_disposed || invalidated) return false;
      final previous = personal.value;
      if (previous != null) {
        final merged = Map<String, dynamic>.from(previous.raw)
          ..['code'] = updated.code
          ..['invite_code'] = updated.raw;
        personal._value = NodeLocPersonalInvites.fromJson(merged);
      }
      savedCode = updated.code;
      return true;
    } catch (failure) {
      if (!_disposed && !invalidated) codeError = failure;
      return false;
    } finally {
      if (!_disposed && identical(_saveToken, token)) {
        _saveToken = null;
        notifyListeners();
      }
    }
  }

  Future<void> _load<T>(
    NodeLocInviteRead<T> state,
    Future<T> Function(CancelToken) fetch,
  ) async {
    if (_disposed || invalidated || state.busy || !state.canRetry) return;
    final token = CancelToken();
    state._token = token;
    state._value = null;
    state._error = null;
    notifyListeners();
    bool current() =>
        !_disposed && !invalidated && identical(state._token, token);
    try {
      final value = await fetch(token);
      if (current()) state._value = value;
    } catch (failure) {
      if (!current()) return;
      state._error = failure;
      if (failure is NodeLocApiException && failure.statusCode == 429) {
        final wait = failure.retryAfter ?? const Duration(seconds: 30);
        state._retryAt = DateTime.now().add(wait);
        state._timer?.cancel();
        state._timer = Timer(wait, () {
          if (!_disposed && !invalidated) notifyListeners();
        });
      }
    } finally {
      if (current()) {
        state._token = null;
        notifyListeners();
      }
    }
  }

  void _sessionChanged() {
    if (!invalidated) return;
    invites._clear();
    personal._clear();
    _saveToken?.cancel();
    _saveToken = null;
    lastCodeAvailable = null;
    codeError = null;
    savedCode = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    service.session.removeListener(_sessionChanged);
    invites._clear();
    personal._clear();
    _saveToken?.cancel();
    super.dispose();
  }
}
