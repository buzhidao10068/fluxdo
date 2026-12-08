import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_app_login.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

void main() {
  final site = NodeLocSiteConfig.production;
  test('S256 符合 RFC 7636 测试向量', () {
    expect(
      NodeLocAppLoginAttempt.challengeFor(
        'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk',
      ),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );
  });

  test('授权地址绑定随机 verifier，不在 URL 暴露 verifier；无 state 回调可用一次', () {
    final attempt = NodeLocAppLoginAttempt(site);
    final uri = attempt.authorizationUri;
    expect(uri.origin, site.siteOrigin.origin);
    expect(uri.path, '/login');
    expect(uri.queryParameters['redirect_uri'], 'nodeloc://auth');
    final grant = attempt.consumeEmbeddedCallback(
      Uri.parse('nodeloc://auth?code=one'),
    );
    expect(grant.verifier, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(uri.toString(), isNot(contains(grant.verifier)));
    expect(
      uri.queryParameters['code_challenge'],
      NodeLocAppLoginAttempt.challengeFor(grant.verifier),
    );
    expect(NodeLocAppLoginAttempt(site).authorizationUri, isNot(uri));
    expect(
      () =>
          attempt.consumeEmbeddedCallback(Uri.parse('nodeloc://auth?code=two')),
      throwsA(isA<NodeLocAppLoginException>()),
    );
  });

  test('服务端返回 state 时必须与本次尝试匹配', () {
    final attempt = NodeLocAppLoginAttempt(site);
    final state = attempt.authorizationUri.queryParameters['state'];
    expect(
      attempt
          .consumeEmbeddedCallback(
            Uri.parse('nodeloc://auth?code=ok&state=$state'),
          )
          .code,
      'ok',
    );
  });

  for (final callback in [
    'nodeloc://auth.evil?code=x',
    'nodeloc://user@auth?code=x',
    'nodeloc://auth:123?code=x',
    'nodeloc://auth/path?code=x',
    'nodeloc://auth?code=x#fragment',
    'https://auth?code=x',
    'nodeloc://auth',
    'nodeloc://auth?code=',
    'nodeloc://auth?code=%20',
    'nodeloc://auth?code=x&code=y',
    'nodeloc://auth?code=x&state=wrong',
    'nodeloc://auth?code=x&state=a&state=b',
    'nodeloc://auth?code=x&error=denied',
  ]) {
    test('拒绝异常回调 $callback 并消耗尝试', () {
      final attempt = NodeLocAppLoginAttempt(site);
      expect(
        () => attempt.consumeEmbeddedCallback(Uri.parse(callback)),
        throwsA(isA<NodeLocAppLoginException>()),
      );
      expect(
        () => attempt.consumeEmbeddedCallback(
          Uri.parse('nodeloc://auth?code=ok'),
        ),
        throwsA(isA<NodeLocAppLoginException>()),
      );
    });
  }

  test('取消和到期后不能兑换', () {
    var now = DateTime.utc(2026);
    final expired = NodeLocAppLoginAttempt(site, now: () => now);
    now = now.add(NodeLocAppLoginAttempt.lifetime);
    final cancelled = NodeLocAppLoginAttempt(site)..cancel();
    for (final attempt in [expired, cancelled]) {
      expect(
        () =>
            attempt.consumeEmbeddedCallback(Uri.parse('nodeloc://auth?code=x')),
        throwsA(isA<NodeLocAppLoginException>()),
      );
    }
  });
}
