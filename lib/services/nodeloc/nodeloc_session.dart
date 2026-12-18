import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'nodeloc_site_config.dart';
import 'nodeloc_read_cooldown.dart';

/// 每次切换都产生新的范围对象。即使切回同一账号，旧范围也不能再使用。
@immutable
final class NodeLocSessionScope {
  const NodeLocSessionScope._(this.userId, this.cacheNamespace);

  final int? userId;
  final String cacheNamespace;
}

/// 发起操作时的会话已失效，调用方应放弃此次结果。
final class NodeLocStaleSessionException implements Exception {
  const NodeLocStaleSessionException();

  @override
  String toString() => 'NodeLoc 会话已切换';
}

/// NodeLoc 当前的读者身份。调用方监听改变并释放此前展示的账号态数据。
final class NodeLocSession extends ChangeNotifier {
  NodeLocSession(this.site) {
    _scope = _newScope(null);
  }

  static final _bearerPattern = RegExp(r'^[A-Za-z0-9._~+/-]+=*$');

  final NodeLocSiteConfig site;
  final notificationReadCooldown = NodeLocReadCooldown();
  final historyCooldown = NodeLocReadCooldown();
  final _userBlockChanges = ChangeNotifier();
  late NodeLocSessionScope _scope;
  String? _bearerToken;
  bool _disposed = false;

  NodeLocSessionScope get scope => _scope;
  Listenable get userBlockChanges => _userBlockChanges;

  /// 屏蔽写入成功后让内容重新回读，不将关系变化当作身份切换。
  void notifyUserBlockChanged(NodeLocSessionScope scope) {
    if (isCurrent(scope)) _userBlockChanges.notifyListeners();
  }

  void setAccount({required int userId, required String bearerToken}) {
    if (site.apiOrigin.scheme != 'https') {
      throw StateError('NodeLoc 账号会话要求 HTTPS API');
    }
    if (userId <= 0) throw ArgumentError.value(userId, 'userId');
    final match = _bearerPattern.matchAsPrefix(bearerToken);
    if (match == null || match.end != bearerToken.length) {
      throw ArgumentError('bearerToken 格式无效');
    }
    _replaceScope(userId, bearerToken);
  }

  void setAnonymous() => _replaceScope(null, null);

  /// 操作链跨越多次 await 时，应传递最初捕获的范围，而不是重新取当前值。
  bool isCurrent(NodeLocSessionScope scope) =>
      !_disposed && identical(_scope, scope);

  void requireCurrent(NodeLocSessionScope scope) {
    if (!isCurrent(scope)) throw const NodeLocStaleSessionException();
  }

  /// 不让旧会话的成功结果或错误进入新会话。
  Future<T> runScoped<T>(
    NodeLocSessionScope scope,
    Future<T> Function() action,
  ) async {
    requireCurrent(scope);
    final T result;
    try {
      result = await action();
    } catch (_) {
      requireCurrent(scope);
      rethrow;
    }
    requireCurrent(scope);
    return result;
  }

  /// 仅供 API transport 在发出请求前调用。凭据不放进会话范围或持久缓存。
  String? apiAuthorization(Uri uri, NodeLocSessionScope scope) {
    requireCurrent(scope);
    if (!site.isApiUri(uri)) throw StateError('请求不在 NodeLoc API 基址下');
    final token = _bearerToken;
    if (token == null) return null;
    if (uri.scheme != 'https') throw StateError('NodeLoc 账号会话要求 HTTPS API');
    return 'Bearer $token';
  }

  NodeLocSessionScope _newScope(int? userId) {
    final identity = jsonEncode([
      site.siteOrigin.origin,
      site.apiOrigin.origin,
      userId,
    ]);
    final digest = sha256.convert(utf8.encode(identity));
    return NodeLocSessionScope._(userId, 'nodeloc_cache_$digest');
  }

  void _replaceScope(int? userId, String? token) {
    requireCurrent(_scope);
    _scope = _newScope(userId);
    _bearerToken = token;
    notifyListeners();
  }

  @override
  void dispose() {
    _userBlockChanges.dispose();
    notificationReadCooldown.dispose();
    historyCooldown.dispose();
    super.dispose();
    _disposed = true;
    _bearerToken = null;
  }
}
