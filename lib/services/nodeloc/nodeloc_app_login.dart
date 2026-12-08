import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'nodeloc_site_config.dart';

/// 仅供当前内嵌授权窗口使用，不接收操作系统转发的任意深链。
/// 协议约束见 buzhidao10068/docs/nodeloc-api-differences.md 的应用登录说明。
final class NodeLocAppLoginAttempt {
  NodeLocAppLoginAttempt(NodeLocSiteConfig site, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    final random = Random.secure();
    String secret() =>
        base64UrlEncode(List<int>.generate(32, (_) => random.nextInt(256)))
            .replaceAll('=', '');
    _verifier = secret();
    _state = secret();
    expiresAt = _now().add(lifetime);
    authorizationUri = site.siteOrigin
        .resolve('/login')
        .replace(
          queryParameters: {
            // 服务端现有应用授权入口使用此参数，桌面端也遵守相同契约。
            'app': 'android',
            'redirect_uri': 'nodeloc://auth',
            'code_challenge': challengeFor(_verifier!),
            'code_challenge_method': 'S256',
            'state': _state,
          },
        );
  }

  static const lifetime = Duration(minutes: 15);
  final DateTime Function() _now;
  String? _verifier;
  late final String _state;
  late final DateTime expiresAt;
  late final Uri authorizationUri;

  static String challengeFor(String verifier) =>
      base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes)
          .replaceAll('=', '');

  static bool isCallback(Uri uri) =>
      uri.scheme == 'nodeloc' &&
      uri.host == 'auth' &&
      uri.userInfo.isEmpty &&
      !uri.hasPort &&
      uri.path.isEmpty &&
      !uri.hasFragment;

  /// 先消耗本地尝试再校验或请求，失败也不能再次提交同一 code。
  /// 当前服务端不回传 state；若返回则必须匹配。不能据此启用系统深链登录。
  ({String code, String verifier}) consumeEmbeddedCallback(Uri uri) {
    final verifier = _verifier;
    cancel();
    if (verifier == null || !_now().isBefore(expiresAt)) {
      throw const NodeLocAppLoginException();
    }
    if (!isCallback(uri)) throw const NodeLocAppLoginException();
    final params = uri.queryParametersAll;
    final codes = params['code'];
    final states = params['state'];
    if (params.containsKey('error') ||
        codes == null ||
        codes.length != 1 ||
        codes.single.trim().isEmpty ||
        (states != null && (states.length != 1 || states.single != _state))) {
      throw const NodeLocAppLoginException();
    }
    return (code: codes.single, verifier: verifier);
  }

  void cancel() => _verifier = null;
}

/// 不携带回调 URL、code 或 verifier，避免错误展示和日志暴露凭据。
final class NodeLocAppLoginException implements Exception {
  const NodeLocAppLoginException();
}
