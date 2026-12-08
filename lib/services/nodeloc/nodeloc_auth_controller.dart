import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/nodeloc_auth.dart';
import '../storage/secret_store.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_app_login.dart';
import 'nodeloc_auth_service.dart';
import 'nodeloc_session.dart';

typedef NodeLocAuthTransportFactory = NodeLocApiTransport Function(
  NodeLocSession session,
  String language,
);

/// 单个应用持有此控制器。存储与认证操作串行，不把未验证的恢复身份发布给页面。
final class NodeLocAuthController extends ChangeNotifier {
  NodeLocAuthController({
    required this.session,
    required this.store,
    required this.createTransport,
    required this.clearCache,
  });

  final NodeLocSession session;
  final SecretStore store;
  final NodeLocAuthTransportFactory createTransport;
  final Future<void> Function(NodeLocSessionScope) clearCache;
  NodeLocAuthUser? user;
  Object? error;
  bool busy = false;
  bool recoveryPending = false;
  bool _invalidCredential = false;
  bool get hasInvalidCredential => _invalidCredential;
  bool _disposed = false;
  NodeLocSessionScope? _cleanupScope;
  NodeLocSessionScope? _recoveryScope;
  bool _deletePending = false;
  NodeLocSessionScope? _pendingExpiry;
  DateTime? retryAt;

  void recordFailure(Object failure) {
    error = failure;
    if (failure is NodeLocApiException && failure.statusCode == 429) {
      retryAt = DateTime.now().add(
        failure.retryAfter ?? const Duration(seconds: 60),
      );
    }
  }

  void _checkRetry() {
    final retry = retryAt;
    if (retry != null && DateTime.now().isBefore(retry)) {
      throw StateError('尚在服务端限流等待时间内');
    }
  }

  SecretKey get credentialKey => SecretKey(
    namespace: 'nodeloc_session',
    accountId:
        '${session.site.siteOrigin.origin}|${session.site.apiOrigin.origin}',
    name: 'credential',
  );

  Future<void> _operate(Future<void> Function() action) async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } catch (failure) {
      recordFailure(failure);
    } finally {
      busy = false;
      final expiry = _pendingExpiry;
      _pendingExpiry = null;
      if (expiry != null) await expire(expiry);
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _cleanup() async {
    if (_deletePending) {
      await store.delete(credentialKey);
      _deletePending = false;
    }
    final scope = _cleanupScope;
    if (scope != null) {
      await clearCache(scope);
      _cleanupScope = null;
    }
  }

  void _forget() {
    _cleanupScope = session.scope;
    _deletePending = true;
    user = null;
    recoveryPending = false;
    _invalidCredential = false;
    _recoveryScope = null;
    session.setAnonymous();
  }

  Future<void> restore(String language) => _operate(() async {
    if (session.scope.userId != null) return;
    _checkRetry();
    recoveryPending = true;
    _invalidCredential = false;
    _recoveryScope = null;
    await _cleanup();
    final raw = await store.read(credentialKey);
    if (_disposed) return;
    if (raw == null) {
      recoveryPending = false;
      return;
    }
    final candidate = NodeLocSession(session.site);
    final transport = createTransport(candidate, language);
    try {
      final String token;
      // 只将本地解析和凭据校验失败视为损坏，不把网络或服务端响应错误归入此类。
      try {
        final data = jsonDecode(raw);
        if (data case {'id': final int id, 'token': final String savedToken}) {
          candidate.setAccount(userId: id, bearerToken: savedToken);
          _recoveryScope = candidate.scope;
          token = savedToken;
        } else {
          throw const FormatException('NodeLoc 保存的登录记录格式无效');
        }
      } on FormatException {
        _invalidCredential = true;
        rethrow;
      } on ArgumentError {
        _invalidCredential = true;
        rethrow;
      }
      final restored = await NodeLocAuthService(transport).me();
      if (restored.id != candidate.scope.userId) {
        throw const FormatException('NodeLoc 恢复身份与保存身份不符');
      }
      if (_disposed) return;
      user = restored;
      recoveryPending = false;
      _recoveryScope = null;
      session.setAccount(userId: restored.id, bearerToken: token);
    } on NodeLocApiException catch (failure) {
      // 离线、限流和服务器错误都保留凭据；仅确认认证失效时删除。
      if (failure.statusCode == 401 && !_disposed) {
        _forget();
        _cleanupScope = candidate.scope;
        await _cleanup();
      }
      rethrow;
    } finally {
      transport.close(force: true);
      candidate.dispose();
    }
  });

  /// 仅允许用户主动清除已确认损坏的本地记录；删除失败时保留恢复入口。
  Future<void> discardInvalidCredential() async {
    if (_invalidCredential) await discardRecoveryCredential();
  }

  /// 用户确认放弃恢复后调用；清理失败仍保留恢复状态，不撤销服务端令牌。
  Future<void> discardRecoveryCredential() => _operate(() async {
    if (!recoveryPending || session.scope.userId != null) {
      return;
    }
    await _cleanup();
    final scope = _recoveryScope;
    if (scope != null) await clearCache(scope);
    await store.delete(credentialKey);
    if (_disposed) return;
    _recoveryScope = null;
    _invalidCredential = false;
    recoveryPending = false;
  });

  Future<void> login({
    required String language,
    required String login,
    required String password,
    String? code,
    String? captcha,
  }) => _operate(
    () => _authenticate(
      language,
      (service) => service.login(
        login: login,
        password: password,
        code: code,
        captcha: captcha,
      ),
    ),
  );

  /// 打开窗口的实现与授权协议分离；未来系统浏览器需独立的回调契约。
  /// 整个窗口生命周期串行，关闭窗口返回 null，不兑换也不改变当前身份。
  Future<void> loginWithEmbeddedBrowser({
    required String language,
    required Future<Uri?> Function(NodeLocAppLoginAttempt) openWindow,
  }) => _operate(() async {
    _checkCanLogin();
    final attempt = NodeLocAppLoginAttempt(session.site);
    try {
      final callback = await openWindow(attempt);
      if (_disposed || callback == null) return;
      final grant = attempt.consumeEmbeddedCallback(callback);
      await _authenticate(
        language,
        (service) => service.exchange(
          code: grant.code,
          verifier: grant.verifier,
          device: 'FluxLoc ${defaultTargetPlatform.name}',
        ),
      );
    } finally {
      attempt.cancel();
    }
  });

  void _checkCanLogin() {
    if (session.scope.userId != null || recoveryPending) {
      throw StateError('已有会话，需要先恢复或退出');
    }
    _checkRetry();
  }

  Future<void> _authenticate(
    String language,
    Future<NodeLocLoginResult> Function(NodeLocAuthService) authenticate,
  ) async {
    _checkCanLogin();
    await _cleanup();
    if (_disposed) return;
    final candidate = NodeLocSession(session.site);
    final transport = createTransport(candidate, language);
    try {
      final result = await authenticate(NodeLocAuthService(transport));
      candidate.setAccount(userId: result.user.id, bearerToken: result.token);
      if (_disposed) return;
      // 单个安全存储记录保证身份和令牌不会分开更新，密码与验证码不落盘。
      await store.write(
        credentialKey,
        jsonEncode({'id': result.user.id, 'token': result.token}),
      );
      if (_disposed) return;
      user = result.user;
      retryAt = null;
      session.setAccount(userId: result.user.id, bearerToken: result.token);
    } finally {
      transport.close(force: true);
      candidate.dispose();
    }
  }

  Future<void> logout(String language) => _operate(() async {
    _checkRetry();
    await _cleanup();
    if (session.scope.userId == null) return;
    final transport = createTransport(session, language);
    try {
      await NodeLocAuthService(transport).logout();
      if (_disposed) return;
      // 先使旧响应失效，再清存储；清理失败仍保持匿名，下一次操作重试清理。
      _forget();
      await _cleanup();
    } finally {
      transport.close(force: true);
    }
  });

  Future<void> expire(NodeLocSessionScope scope) async {
    if (_disposed || !session.isCurrent(scope) || scope.userId == null) {
      return;
    }
    if (busy) {
      _pendingExpiry = scope;
      return;
    }
    await _operate(() async {
      _forget();
      await _cleanup();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
