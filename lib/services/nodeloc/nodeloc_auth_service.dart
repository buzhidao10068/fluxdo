import '../../models/nodeloc_auth.dart';
import 'nodeloc_api_transport.dart';

final class NodeLocLoginResult {
  const NodeLocLoginResult(this.user, this.token);
  final NodeLocAuthUser user;
  final String token;
}

final class NodeLocAuthService {
  NodeLocAuthService(this.transport);
  final NodeLocApiTransport transport;

  Future<NodeLocCaptchaConfig> captcha() async => NodeLocCaptchaConfig.fromJson(
    await transport.requestJson('GET', '/auth/captcha'),
  );

  Future<NodeLocLoginResult> login({
    required String login,
    required String password,
    String? code,
    String? captcha,
  }) async {
    final data = await transport.requestJson(
      'POST',
      '/auth/login',
      body: {
        'login': login,
        'password': password,
        if (code != null && code.isNotEmpty) 'code': code,
        if (captcha != null && captcha.isNotEmpty) 'captcha': captcha,
      },
    );
    return _loginResult(data);
  }

  Future<NodeLocLoginResult> exchange({
    required String code,
    required String verifier,
    required String device,
  }) async => _loginResult(
    await transport.requestJson(
      'POST',
      '/auth/app/exchange',
      body: {'code': code, 'code_verifier': verifier, 'device': device},
    ),
  );

  NodeLocLoginResult _loginResult(Object? data) {
    if (data is! Map ||
        data['token'] is! String ||
        (data['token'] as String).isEmpty) {
      throw const FormatException('NodeLoc 登录响应缺少 token');
    }
    return NodeLocLoginResult(
      NodeLocAuthUser.fromJson(data['user']),
      data['token'] as String,
    );
  }

  Future<NodeLocAuthUser> me() async {
    final data = await transport.requestJson('GET', '/me');
    return NodeLocAuthUser.fromJson(data is Map ? data['user'] : null);
  }

  Future<void> logout() async {
    final data = await transport.requestJson(
      'POST',
      '/auth/logout',
      expectedStatus: 204,
    );
    if (data != null) throw const FormatException('NodeLoc 退出未返回 204');
  }
}
