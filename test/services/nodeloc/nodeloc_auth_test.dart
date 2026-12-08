import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_auth.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_auth_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_auth_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_app_login.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/storage/secret_store.dart';

class AuthAdapter implements HttpClientAdapter {
  AuthAdapter(this.respond);
  FutureOr<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    await requestStream?.drain<void>();
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

class _Store extends InMemorySecretStore {
  bool failWrite = false;
  bool failDelete = false;
  Completer<void>? writing;
  @override
  Future<void> write(SecretKey key, String value) async {
    await writing?.future;
    if (failWrite) {
      throw SecretStoreException(
        operation: 'write',
        key: key.storageKey,
        cause: StateError('不可用'),
      );
    }
    await super.write(key, value);
  }

  @override
  Future<void> delete(SecretKey key) async {
    if (failDelete) throw StateError('删除失败');
    await super.delete(key);
  }
}

ResponseBody authReply(Object? body, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(body), status);
const loginReply = {
  'user': {'id': 42, 'username': 'alice'},
  'token': 'test-token',
};
const captchaReply = {
  'enabled': true,
  'switch': true,
  'actions': {'login': true},
  'login_mode': 'always',
  'login_after_failures': 0,
  'provider': 'hcaptcha',
  'site_key': 'd2a8ddf6-4c2a-4054-ac7c-2e288c2477aa',
};

void main() {
  late NodeLocSession session;
  late _Store store;
  late AuthAdapter adapter;
  late NodeLocAuthController auth;
  late List<NodeLocSessionScope> cleared;
  var failClearCache = false;
  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production);
    store = _Store();
    adapter = AuthAdapter((_) => authReply(loginReply));
    cleared = [];
    failClearCache = false;
    auth = NodeLocAuthController(
      session: session,
      store: store,
      createTransport: (session, language) => NodeLocApiTransport(
        session: session,
        acceptLanguage: language,
        adapter: adapter,
      ),
      clearCache: (scope) async {
        if (failClearCache) throw StateError('缓存清理失败');
        cleared.add(scope);
      },
    );
  });
  tearDown(() {
    auth.dispose();
    session.dispose();
  });
  Future<void> login() =>
      auth.login(language: 'zh', login: 'alice', password: 'test-password');
  Future<void> save() => store.write(
    auth.credentialKey,
    jsonEncode({'id': 42, 'token': 'test-token'}),
  );

  test('窗口兑换使用绑定 verifier，不带 Cookie 或 Bearer，安全保存后发布身份', () async {
    late Uri authorization;
    await auth.loginWithEmbeddedBrowser(
      language: 'zh',
      openWindow: (attempt) async {
        authorization = attempt.authorizationUri;
        return Uri.parse('nodeloc://auth?code=test-code');
      },
    );
    expect(auth.error, isNull);
    final request = adapter.requests.single;
    expect(request.uri.path, '/api/v1/auth/app/exchange');
    final body = jsonDecode(request.data as String) as Map;
    expect(body['code'], 'test-code');
    expect(body['device'], startsWith('FluxLoc '));
    expect(
      NodeLocAppLoginAttempt.challengeFor(body['code_verifier'] as String),
      authorization.queryParameters['code_challenge'],
    );
    expect(
      request.headers.keys.map((key) => key.toLowerCase()),
      isNot(anyElement(isIn(['cookie', 'authorization', 'sec-fetch-mode']))),
    );
    expect(jsonDecode((await store.read(auth.credentialKey))!), {
      'id': 42,
      'token': 'test-token',
    });
    expect(session.scope.userId, 42);
  });

  test('窗口打开期间拒绝并发登录，取消后不请求且释放 verifier', () async {
    final window = Completer<Uri?>();
    late NodeLocAppLoginAttempt pending;
    final operation = auth.loginWithEmbeddedBrowser(
      language: 'zh',
      openWindow: (attempt) {
        pending = attempt;
        return window.future;
      },
    );
    await login();
    expect(auth.busy, isTrue);
    expect(adapter.requests, isEmpty);
    window.complete(null);
    await operation;
    expect(auth.busy, isFalse);
    expect(auth.error, isNull);
    expect(adapter.requests, isEmpty);
    expect(
      () => pending.consumeEmbeddedCallback(Uri.parse('nodeloc://auth?code=x')),
      throwsA(isA<NodeLocAppLoginException>()),
    );
  });

  test('兑换后安全存储失败不发布身份、不重放兑换', () async {
    store.failWrite = true;
    await auth.loginWithEmbeddedBrowser(
      language: 'zh',
      openWindow: (_) async => Uri.parse('nodeloc://auth?code=x'),
    );
    expect(auth.error, isA<SecretStoreException>());
    expect(session.scope.userId, isNull);
    expect(await store.read(auth.credentialKey), isNull);
    expect(adapter.requests, hasLength(1));
  });

  test('回调校验失败不请求，服务端 invalid_code 不自动重试', () async {
    await auth.loginWithEmbeddedBrowser(
      language: 'zh',
      openWindow: (_) async => Uri.parse('nodeloc://auth?code=x&state=wrong'),
    );
    expect(auth.error, isA<NodeLocAppLoginException>());
    expect(adapter.requests, isEmpty);
    adapter.respond = (_) => authReply({
      'error': {'code': 'invalid_code'},
    }, 400);
    await auth.loginWithEmbeddedBrowser(
      language: 'zh',
      openWindow: (_) async => Uri.parse('nodeloc://auth?code=x'),
    );
    expect(auth.error, isA<NodeLocApiException>());
    expect(session.scope.userId, isNull);
    expect(adapter.requests, hasLength(1));
  });

  test('真实验证码配置要求每次登录验证，禁用配置不要求验证', () {
    expect(
      NodeLocCaptchaConfig.fromJson(captchaReply).requiredForLogin(0),
      isTrue,
    );
    expect(
      NodeLocCaptchaConfig.fromJson({'enabled': false}).requiredForLogin(3),
      isFalse,
    );
  });

  test('原生 JSON 登录保留验证码和二步验证前导零，不发送 Cookie 或 Fetch 元数据', () async {
    await auth.login(
      language: 'zh',
      login: 'alice',
      password: 'test-password',
      code: '001234',
      captcha: 'captcha-response',
    );
    expect(auth.error, isNull);
    final request = adapter.requests.single;
    expect(request.uri.path, '/api/v1/auth/login');
    expect(jsonDecode(request.data as String), {
      'login': 'alice',
      'password': 'test-password',
      'code': '001234',
      'captcha': 'captcha-response',
    });
    expect(
      request.headers.keys.map((key) => key.toLowerCase()),
      isNot(anyElement(isIn(['cookie', 'authorization', 'sec-fetch-mode']))),
    );
    expect(jsonDecode((await store.read(auth.credentialKey))!), {
      'id': 42,
      'token': 'test-token',
    });
    expect(session.scope.userId, 42);
  });

  test('安全存储完成前不发布身份，存储失败保持匿名', () async {
    store.writing = Completer<void>();
    store.failWrite = true;
    final pending = login();
    while (adapter.requests.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(session.scope.userId, isNull);
    store.writing!.complete();
    await pending;
    expect(auth.error, isA<SecretStoreException>());
    expect(auth.user, isNull);
    expect(await store.read(auth.credentialKey), isNull);
  });

  test('恢复先验证 me，离线保留凭据并允许重试', () async {
    await save();
    adapter.respond = (_) => throw StateError('离线');
    await auth.restore('zh');
    expect(auth.recoveryPending, isTrue);
    expect(auth.error, isA<NodeLocTransportException>());
    expect(auth.hasInvalidCredential, isFalse);
    await auth.discardInvalidCredential();
    expect(auth.recoveryPending, isTrue);
    expect(await store.read(auth.credentialKey), isNotNull);
    expect(session.scope.userId, isNull);
    adapter.respond = (_) => authReply({'user': loginReply['user']});
    await auth.restore('zh');
    expect(auth.user?.username, 'alice');
    expect(auth.recoveryPending, isFalse);
    expect(
      adapter.requests.last.headers['authorization'],
      'Bearer ${loginReply['token']}',
    );
  });

  for (final status in [401, 403, 429, 503]) {
    test('恢复 HTTP $status 仅在 401 清除保存凭据', () async {
      await save();
      adapter.respond = (_) => authReply({
        'error': {'code': 'unauthorized'},
      }, status);
      await auth.restore('zh');
      expect(
        await store.read(auth.credentialKey),
        status == 401 ? isNull : isNotNull,
      );
      expect(auth.recoveryPending, status != 401);
      expect(auth.hasInvalidCredential, isFalse);
      expect(
        cleared.map((scope) => scope.userId),
        status == 401 ? [42] : isEmpty,
      );
    });
  }

  for (final status in [200, 401, 500]) {
    test('退出 HTTP $status 不视为成功，保留会话供重试', () async {
      await login();
      final old = session.scope;
      adapter.respond = (_) => authReply(null, status);
      await auth.logout('zh');
      expect(auth.error, isNotNull);
      expect(session.isCurrent(old), isTrue);
      expect(await store.read(auth.credentialKey), isNotNull);
      expect(cleared, isEmpty);
      adapter.respond = (_) => ResponseBody.fromString('', 204);
      await auth.logout('zh');
      expect(auth.error, isNull);
      expect(session.scope.userId, isNull);
      expect(await store.read(auth.credentialKey), isNull);
      expect(cleared, [old]);
    });
  }

  test('退出成功但本地删除失败时先撤销页面身份，下次操作重试清理', () async {
    await login();
    store.failDelete = true;
    adapter.respond = (_) => ResponseBody.fromString('', 204);
    await auth.logout('zh');
    expect(session.scope.userId, isNull);
    expect(auth.error, isNotNull);
    store.failDelete = false;
    adapter.respond = (_) => authReply(loginReply);
    await login();
    expect(auth.error, isNull);
    expect(cleared.single.userId, 42);
  });

  test('限流遵守 Retry-After，不自动重放登录', () async {
    adapter.respond = (_) => ResponseBody.fromString(
      '{}',
      429,
      headers: {
        'retry-after': ['120'],
      },
    );
    await login();
    expect(
      auth.retryAt!.difference(DateTime.now()).inSeconds,
      greaterThan(110),
    );
    await login();
    expect(adapter.requests, hasLength(1));
  });

  test('当前认证请求 401 触发失效，迟到的旧身份 401 不影响新账号', () async {
    await login();
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
      onUnauthorized: (scope) => unawaited(auth.expire(scope)),
    );
    addTearDown(transport.close);
    adapter.respond = (_) => authReply({}, 401);
    await expectLater(
      transport.requestJson('GET', '/me'),
      throwsA(isA<NodeLocApiException>()),
    );
    while (auth.busy) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(session.scope.userId, isNull);
    expect(await store.read(auth.credentialKey), isNull);
    session.setAccount(userId: 42, bearerToken: 'token-a');
    final pending = Completer<ResponseBody>();
    adapter.respond = (_) => pending.future;
    final result = expectLater(
      transport.requestJson('GET', '/me'),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    while (adapter.requests.length < 3) {
      await Future<void>.delayed(Duration.zero);
    }
    session.setAccount(userId: 43, bearerToken: 'token-b');
    pending.complete(authReply({}, 401));
    await result;
    expect(session.scope.userId, 43);
  });

  test('退出等待期间收到的业务 401 在操作结束后仍清除失效身份', () async {
    await login();
    final scope = session.scope;
    final pending = Completer<ResponseBody>();
    adapter.respond = (_) => pending.future;
    final logout = auth.logout('zh');
    await auth.expire(scope);
    pending.complete(authReply({}, 500));
    await logout;
    expect(session.scope.userId, isNull);
    expect(await store.read(auth.credentialKey), isNull);
    expect(cleared, [scope]);
  });

  test('安全存储按站点和 API origin 隔离，损坏记录不会被新登录覆盖', () async {
    final otherSession = NodeLocSession(
      NodeLocSiteConfig(
        siteOrigin: 'https://other.example',
        apiOrigin: 'https://api.other.example',
      ),
    );
    final other = NodeLocAuthController(
      session: otherSession,
      store: store,
      createTransport: auth.createTransport,
      clearCache: (_) async {},
    );
    addTearDown(other.dispose);
    addTearDown(otherSession.dispose);
    expect(
      other.credentialKey.storageKey,
      isNot(auth.credentialKey.storageKey),
    );
    await store.write(auth.credentialKey, 'invalid-json');
    await auth.restore('zh');
    expect(auth.recoveryPending, isTrue);
    await login();
    expect(adapter.requests, isEmpty);
    expect(await store.read(auth.credentialKey), 'invalid-json');
  });

  for (final raw in [
    'invalid-json',
    '[]',
    '{"id":"42","token":"token"}',
    '{"id":42,"token":123}',
    '{"id":42}',
    '{"id":0,"token":"token"}',
    '{"id":42,"token":"invalid token"}',
  ]) {
    test('损坏记录 $raw 可主动清除后重新登录', () async {
      await store.write(auth.credentialKey, raw);
      await auth.restore('zh');
      expect(auth.hasInvalidCredential, isTrue);
      expect(auth.recoveryPending, isTrue);
      expect(adapter.requests, isEmpty);
      expect(await store.read(auth.credentialKey), raw);
      await auth.discardInvalidCredential();
      expect(await store.read(auth.credentialKey), isNull);
      expect(auth.recoveryPending, isFalse);
      expect(auth.hasInvalidCredential, isFalse);
      await login();
      expect(auth.error, isNull);
      expect(auth.user?.id, 42);
    });
  }

  test('损坏记录删除失败保留清理入口，重试成功才开放登录', () async {
    await store.write(auth.credentialKey, 'invalid-json');
    await auth.restore('zh');
    store.failDelete = true;
    await auth.discardInvalidCredential();
    expect(auth.error, isNotNull);
    expect(auth.hasInvalidCredential, isTrue);
    expect(auth.recoveryPending, isTrue);
    await login();
    expect(adapter.requests, isEmpty);
    store.failDelete = false;
    await auth.discardInvalidCredential();
    await login();
    expect(auth.user?.id, 42);
  });

  test('服务端身份不匹配或响应损坏不自动清除本地凭据', () async {
    await save();
    for (final reply in [
      {
        'user': {'id': 43, 'username': 'other'},
      },
      {'user': null},
    ]) {
      adapter.respond = (_) => authReply(reply);
      await auth.restore('zh');
      expect(auth.error, isNotNull);
      expect(auth.hasInvalidCredential, isFalse);
      await auth.discardInvalidCredential();
      expect(auth.recoveryPending, isTrue);
      expect(await store.read(auth.credentialKey), isNotNull);
    }
  });

  test('主动放弃恢复清理保存账号的缓存，删除失败可重试且不请求服务端退出', () async {
    await save();
    adapter.respond = (_) => authReply({'user': null});
    await auth.restore('zh');
    store.failDelete = true;
    await auth.discardRecoveryCredential();
    expect(auth.recoveryPending, isTrue);
    expect(await store.read(auth.credentialKey), isNotNull);
    expect(cleared.single.userId, 42);
    store.failDelete = false;
    await auth.discardRecoveryCredential();
    expect(auth.recoveryPending, isFalse);
    expect(auth.error, isNull);
    expect(await store.read(auth.credentialKey), isNull);
    expect(adapter.requests, hasLength(1));
    adapter.respond = (_) => authReply(loginReply);
    await login();
    expect(auth.user?.id, 42);
    await auth.discardRecoveryCredential();
    expect(auth.user?.id, 42);
    expect(await store.read(auth.credentialKey), isNotNull);
  });

  test('放弃恢复时缓存清理失败保留凭据，重试完成后才开放登录', () async {
    await save();
    adapter.respond = (_) => authReply({'user': null});
    await auth.restore('zh');
    failClearCache = true;
    await auth.discardRecoveryCredential();
    expect(auth.error, isNotNull);
    expect(auth.recoveryPending, isTrue);
    expect(await store.read(auth.credentialKey), isNotNull);
    await login();
    expect(adapter.requests, hasLength(1));
    failClearCache = false;
    await auth.discardRecoveryCredential();
    expect(cleared.single.userId, 42);
    expect(auth.recoveryPending, isFalse);
    expect(auth.error, isNull);
    expect(await store.read(auth.credentialKey), isNull);
    adapter.respond = (_) => authReply(loginReply);
    await login();
    expect(auth.user?.id, 42);
  });

  test('登录错误码完整保留，认证端点 401 不触发全局退出', () async {
    var expired = false;
    session.setAccount(userId: 42, bearerToken: 'test-token');
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
      onUnauthorized: (_) => expired = true,
    );
    addTearDown(transport.close);
    adapter.respond = (_) => authReply({
      'error': {'code': 'second_factor_required'},
    }, 401);
    await expectLater(
      NodeLocAuthService(transport).login(login: 'alice', password: 'test'),
      throwsA(
        isA<NodeLocApiException>().having(
          (e) => e.code,
          'code',
          'second_factor_required',
        ),
      ),
    );
    expect(expired, isFalse);
  });
}
