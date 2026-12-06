/// 原生认证只保留身份展示需要的字段，不向页面暴露会话令牌。
final class NodeLocAuthUser {
  const NodeLocAuthUser({required this.id, required this.username});
  final int id;
  final String username;

  factory NodeLocAuthUser.fromJson(Object? value) {
    if (value is! Map ||
        value['id'] is! int ||
        (value['id'] as int) <= 0 ||
        value['username'] is! String ||
        (value['username'] as String).isEmpty) {
      throw const FormatException('NodeLoc 认证用户格式无效');
    }
    return NodeLocAuthUser(
      id: value['id'] as int,
      username: value['username'] as String,
    );
  }
}

final class NodeLocCaptchaConfig {
  const NodeLocCaptchaConfig({
    required this.enabled,
    required this.login,
    required this.mode,
    required this.afterFailures,
    this.provider,
    this.siteKey,
  });
  final bool enabled;
  final bool login;
  final String mode;
  final int afterFailures;
  final String? provider;
  final String? siteKey;

  bool requiredForLogin(int failures) =>
      enabled && login && (mode == 'always' || failures >= afterFailures);

  factory NodeLocCaptchaConfig.fromJson(Object? value) {
    if (value is! Map || value['enabled'] is! bool) {
      throw const FormatException('NodeLoc 验证码配置无效');
    }
    final enabled = value['enabled'] == true && value['switch'] != false;
    final actions = value['actions'];
    final login = actions is Map && actions['login'] == true;
    final mode = value['login_mode'];
    final failures = value['login_after_failures'];
    if (enabled &&
        (actions is! Map ||
            mode is! String ||
            failures is! int ||
            failures < 0)) {
      throw const FormatException('NodeLoc 验证码登录策略无效');
    }
    return NodeLocCaptchaConfig(
      enabled: enabled,
      login: login,
      mode: mode is String ? mode : 'always',
      afterFailures: failures is int ? failures : 0,
      provider: value['provider'] as String?,
      siteKey: value['site_key'] as String?,
    );
  }
}
