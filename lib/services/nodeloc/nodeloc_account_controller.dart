import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_account_settings.dart';
import 'nodeloc_account_service.dart';
import 'nodeloc_api_exception.dart';

enum NodeLocAccountFailure {
  request,
  forbidden,
  validation,
  rateLimited,
  uncertain,
  reauth,
  secretLost,
}

typedef NodeLocRequestVerification =
    Future<({NodeLocVerificationMethod method, String value})?> Function();

/// 页面级账号状态。写入串行，未知结果只能读取核对；不持久化敏感响应。
final class NodeLocAccountController extends ChangeNotifier {
  NodeLocAccountController(this.service) {
    service.session.addListener(_sessionChanged);
  }
  final NodeLocAccountService service;
  NodeLocAccountSnapshot? data;
  NodeLocAccountFailure? failure;
  NodeLocTwoFactorEnrollment? enrollment;
  bool hasPendingEnrollment = false;
  List<String> backupCodes = const [];
  bool busy = false;
  bool readbackPending = false;
  bool securityRecoveryRequired = false;
  bool _disposed = false;
  int _secretEpoch = 0;
  CancelToken? _token;
  DateTime? _retryAt;
  Timer? _retryTimer;

  bool get invalidated =>
      service.scope.userId == null || !service.session.isCurrent(service.scope);
  bool get _active => !_disposed && !invalidated;
  bool get canRequest =>
      _active &&
      !busy &&
      (_retryAt == null || !DateTime.now().isBefore(_retryAt!));
  bool get canWrite => canRequest && data != null && !readbackPending;

  bool _begin() {
    if (!canRequest) return false;
    busy = true;
    failure = null;
    _token = CancelToken();
    notifyListeners();
    return true;
  }

  void _failed(Object error) {
    if (!_active) return;
    // 不保留原始异常体，避免安全端点的响应或请求凭据被错误页收集。
    failure = NodeLocAccountFailure.request;
    if (error is NodeLocApiException) {
      failure = switch (error.statusCode) {
        403 =>
          error.code == 'reauth_required'
              ? NodeLocAccountFailure.reauth
              : NodeLocAccountFailure.forbidden,
        422 => NodeLocAccountFailure.validation,
        429 => NodeLocAccountFailure.rateLimited,
        _ => NodeLocAccountFailure.request,
      };
      if (error.statusCode == 429) {
        final wait = error.retryAfter ?? const Duration(seconds: 30);
        _retryAt = DateTime.now().add(wait);
        _retryTimer?.cancel();
        _retryTimer = Timer(wait, () {
          if (_active) notifyListeners();
        });
      }
    }
  }

  void _finish() {
    if (_disposed) return;
    busy = false;
    _token = null;
    notifyListeners();
  }

  Future<void> _read() async {
    final result = await service.read(_token!);
    if (!_active) return;
    data = result;
    readbackPending = false;
    if (result.twoFactor.enabled) {
      enrollment = null;
      hasPendingEnrollment = false;
    }
  }

  Future<bool> load() async {
    if (!_begin()) return false;
    try {
      await _read();
      return _active;
    } catch (error) {
      _failed(error);
      return false;
    } finally {
      _finish();
    }
  }

  Future<bool> _write(
    Future<void> Function(CancelToken) operation,
    NodeLocRequestVerification verify, {
    bool sensitive = false,
  }) async {
    if (!canWrite || (sensitive && securityRecoveryRequired) || !_begin()) {
      return false;
    }
    final epoch = _secretEpoch;
    bool sent = false;
    bool accepted = false;
    try {
      if (!_active || (sensitive && epoch != _secretEpoch)) return false;
      try {
        sent = true;
        await operation(_token!);
      } on NodeLocApiException catch (error) {
        if (error.statusCode != 403 || error.code != 'reauth_required') rethrow;
        sent = false;
        final credential = await verify();
        if (!_active || credential == null || epoch != _secretEpoch) {
          return false;
        }
        await service.reauthenticate(
          credential.method,
          credential.value,
          _token!,
        );
        if (!_active || epoch != _secretEpoch) return false;
        // 只重试明确被拒绝的原操作一次；第二次 403 交给用户处理。
        sent = true;
        await operation(_token!);
      }
      accepted = true;
      if (!_active) return false;
      readbackPending = true;
      await _read();
      return _active;
    } catch (error) {
      _failed(error);
      final uncertain =
          sent &&
          !accepted &&
          (error is! NodeLocApiException || error.statusCode >= 500);
      if (_active && uncertain) {
        readbackPending = true;
        if (sensitive) securityRecoveryRequired = true;
        failure = sensitive
            ? NodeLocAccountFailure.secretLost
            : NodeLocAccountFailure.uncertain;
      }
      return false;
    } finally {
      _finish();
    }
  }

  Future<bool> setBoolean(
    NodeLocBooleanPreference field,
    bool value,
    NodeLocRequestVerification verify,
  ) {
    if (data?.settings.booleans.containsKey(field) != true) {
      return Future.value(false);
    }
    return _write((token) => service.setBoolean(field, value, token), verify);
  }

  Future<bool> setMessagePolicy(
    NodeLocMessagePolicy value,
    NodeLocRequestVerification verify,
  ) {
    if (data?.settings.messagePolicy == null) return Future.value(false);
    return _write((token) => service.setMessagePolicy(value, token), verify);
  }

  Future<bool> setNotification(
    NodeLocNotificationPreference field,
    bool value,
    NodeLocRequestVerification verify,
  ) {
    if (data?.settings.notifications.entries.any(
          (entry) => entry.key == field.key,
        ) !=
        true) {
      return Future.value(false);
    }
    return _write(
      (token) => service.setNotification(field, value, token),
      verify,
    );
  }

  Future<bool> setStatus(
    NodeLocActivityStatus value,
    NodeLocRequestVerification verify,
  ) => _write((token) => service.setStatus(value, token), verify);
  Future<bool> clearStatus(NodeLocRequestVerification verify) =>
      _write(service.clearStatus, verify);
  Future<bool> revoke(
    NodeLocAccountSession value,
    NodeLocRequestVerification verify,
  ) {
    if (value.current) return Future.value(false);
    return _write((token) => service.revokeSession(value, token), verify);
  }

  Future<bool> revokeOthers(NodeLocRequestVerification verify) =>
      _write(service.revokeOtherSessions, verify);

  Future<bool> startTwoFactor(NodeLocRequestVerification verify) {
    if (data?.twoFactor.enabled != false ||
        hasPendingEnrollment ||
        backupCodes.isNotEmpty) {
      return Future.value(false);
    }
    final epoch = _secretEpoch;
    return _write(
      (token) async {
        final value = await service.startTwoFactor(token);
        if (_active && epoch == _secretEpoch) {
          enrollment = value;
          hasPendingEnrollment = true;
        } else if (_active) {
          securityRecoveryRequired = true;
        }
      },
      verify,
      sensitive: true,
    );
  }

  Future<bool> enableTwoFactor(String code, NodeLocRequestVerification verify) {
    if (!hasPendingEnrollment || code.isEmpty) return Future.value(false);
    return _codes((token) => service.enableTwoFactor(code, token), verify);
  }

  Future<bool> regenerateCodes(String code, NodeLocRequestVerification verify) {
    if (data?.twoFactor.enabled != true ||
        code.isEmpty ||
        backupCodes.isNotEmpty) {
      return Future.value(false);
    }
    return _codes((token) => service.regenerateCodes(code, token), verify);
  }

  Future<bool> _codes(
    Future<List<String>> Function(CancelToken) operation,
    NodeLocRequestVerification verify,
  ) {
    final epoch = _secretEpoch;
    return _write(
      (token) async {
        final value = await operation(token);
        if (_active && epoch == _secretEpoch) {
          backupCodes = value;
          enrollment = null;
          hasPendingEnrollment = false;
        } else if (_active) {
          securityRecoveryRequired = true;
        }
      },
      verify,
      sensitive: true,
    );
  }

  Future<bool> disableTwoFactor(
    String code,
    NodeLocRequestVerification verify,
  ) {
    if (data?.twoFactor.enabled != true || code.isEmpty) {
      return Future.value(false);
    }
    return _write(
      (token) async {
        await service.disableTwoFactor(code, token);
        if (_active) {
          enrollment = null;
          hasPendingEnrollment = false;
          backupCodes = const [];
        }
      },
      verify,
      sensitive: true,
    );
  }

  void clearSecrets({bool background = false}) {
    _secretEpoch++;
    if (background && backupCodes.isNotEmpty) {
      securityRecoveryRequired = true;
    }
    enrollment = null;
    backupCodes = const [];
    if (!_disposed) notifyListeners();
  }

  void _sessionChanged() {
    if (!invalidated) return;
    _token?.cancel();
    _retryTimer?.cancel();
    data = null;
    failure = null;
    readbackPending = false;
    securityRecoveryRequired = false;
    hasPendingEnrollment = false;
    clearSecrets();
  }

  @override
  void dispose() {
    _disposed = true;
    service.session.removeListener(_sessionChanged);
    _token?.cancel();
    _retryTimer?.cancel();
    data = null;
    hasPendingEnrollment = false;
    clearSecrets();
    super.dispose();
  }
}
